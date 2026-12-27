"""
MLX Provider for Apple Silicon Macs

Provides access to MLX models optimized for Apple Silicon.
"""

import asyncio
import json
import logging
import os
import re
import shutil
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional

import aiohttp

from . import BaseProvider, ModelCapability, ModelInfo

logger = logging.getLogger(__name__)

DEFAULT_MODELS_DIR = "~/.cache/mlx_models"

# Where older versions downloaded to, whatever the config said
LEGACY_MODELS_DIR = "~/.cache/mlx"

# What the hub calls the models that answer a prompt. Some have no tag at all.
PROMPT_TAGS = ("text-generation", "image-text-to-text", "any-to-any", None)

# Speech and music models, which mlx_lm cannot run. Not all of them have a tag.
AUDIO_MODEL = re.compile(r"whisper|parakeet|kokoro|roformer|-(tts|asr)")

# Runs mlx_lm like "python -m mlx_lm" would, except that modules in the current directory, which
# can be any project, are not importable. That includes runpy, so the path comes first. The
# variable does the same for the processes that mlx_lm starts; Python knows it from 3.11 on.
MLX_LM_LAUNCHER = (
    "import sys; sys.path = [path for path in sys.path if path]; sys.argv[0] = 'mlx_lm'; "
    "import os, runpy; os.environ['PYTHONSAFEPATH'] = '1'; "
    "runpy.run_module('mlx_lm', run_name='__main__')"
)


def mlx_models_dir(provider_config: Optional[Dict[str, Any]] = None) -> Path:
    """Return the directory that holds downloaded MLX models."""
    return Path((provider_config or {}).get("models_dir") or DEFAULT_MODELS_DIR).expanduser()


def hub_cache_dir() -> Path:
    """Return the cache of the HuggingFace tools, which mlx_lm loads models from by id."""
    if os.environ.get("HF_HUB_CACHE"):
        return Path(os.environ["HF_HUB_CACHE"]).expanduser()
    cache_home = os.environ.get("XDG_CACHE_HOME") or "~/.cache"
    hf_home = os.environ.get("HF_HOME") or f"{cache_home}/huggingface"
    return Path(hf_home).expanduser() / "hub"


def _is_complete(model_dir: Path) -> bool:
    """Whether a directory holds a model, and not the start or the remains of a download."""
    if not (model_dir / "config.json").is_file():
        return False
    # The files that mlx_lm loads. It ignores the index next to them, which in many repositories
    # is that of the original model and names other files.
    names = [path.name for path in model_dir.glob("model*.safetensors") if path.is_file()]
    # Weights in several files arrive one after the other; each name ends with their number.
    # Most models count them from 1, some from 0 up to that number.
    totals = [int(total) for total in re.findall(r"-of-(\d+)\.safetensors", " ".join(names))]
    from_zero = any("-00000-of-" in name for name in names)
    return len(names) >= max(totals, default=1) + from_zero


def _find_downloaded(provider_config: Optional[Dict[str, Any]], model_id: str) -> Optional[Path]:
    """Return the copy of a model that cortex downloaded, or None."""
    for root in (mlx_models_dir(provider_config), Path(LEGACY_MODELS_DIR).expanduser()):
        model_dir = root / model_id.replace("/", "_")
        if _is_complete(model_dir):
            return model_dir
    return None


def find_local_model(provider_config: Optional[Dict[str, Any]], model_id: str) -> Optional[Path]:
    """Return the directory of a complete local copy of a model, or None."""
    snapshots = hub_cache_dir() / f"models--{model_id.replace('/', '--')}" / "snapshots"
    return _find_downloaded(provider_config, model_id) or next(
        filter(_is_complete, snapshots.glob("*")), None
    )


def local_model_dirs(provider_config: Optional[Dict[str, Any]]) -> Dict[str, Path]:
    """Map the id of every complete local model that mlx_lm can run to its directory."""
    model_ids = []
    for root in (mlx_models_dir(provider_config), Path(LEGACY_MODELS_DIR).expanduser()):
        # A dot marks a download in progress
        model_ids += [d.name.replace("_", "/", 1) for d in sorted(root.glob("[!.]*"))]
    # The cache is shared with other tools; only this organization is known to be MLX
    for repo_dir in sorted(hub_cache_dir().glob("models--mlx-community--*")):
        model_ids.append(repo_dir.name[len("models--") :].replace("--", "/", 1))

    model_ids = [model_id for model_id in model_ids if not AUDIO_MODEL.search(model_id.lower())]
    found = {model_id: find_local_model(provider_config, model_id) for model_id in model_ids}
    return {model_id: model_dir for model_id, model_dir in found.items() if model_dir}


def mlx_model_source(provider_config: Optional[Dict[str, Any]], model_id: str) -> str:
    """Return what to pass to mlx_lm as the model: the downloaded copy if any, else the id.

    Given an id, mlx_lm looks only in the HuggingFace cache and downloads what is not there.
    """
    return str(_find_downloaded(provider_config, model_id) or model_id)


def mlx_lm_command(*args: str) -> List[str]:
    """Return the command that runs mlx_lm with these arguments.

    Not the mlx_lm command, which may belong to another Python than the one that runs cortex:
    the shim of pyenv exists as soon as any version has the package.
    """
    return [sys.executable, "-c", MLX_LM_LAUNCHER, *args]


class MLXProvider(BaseProvider):
    """Provider for MLX models on Apple Silicon."""

    MLX_HUB_API = "https://huggingface.co/api/models"
    CONFIG_URL = "https://huggingface.co/{model_id}/resolve/main/config.json"
    HUB_TIMEOUT = aiohttp.ClientTimeout(total=30)
    HUB_FIELDS = ("safetensors", "pipeline_tag", "tags", "downloads", "likes", "library_name")

    def __init__(self, config: Optional[Dict[str, Any]] = None):
        """Initialize MLX provider."""
        super().__init__(config)
        self.mlx_path = mlx_models_dir(self.config)

    def _local_path(self, model_id: str) -> Path:
        """Return where a model is downloaded to."""
        return self.mlx_path / model_id.replace("/", "_")

    async def fetch_models(self) -> List[ModelInfo]:
        """Fetch the MLX models that answer a prompt from HuggingFace Hub."""
        models = []
        other_ids = set()

        # Everything needed comes from the one list request. Asking for fields by name
        # replaces the hub's default set, so each field used below has to be listed.
        params = [
            ("author", "mlx-community"),
            ("sort", "downloads"),
            ("direction", "-1"),
            ("limit", "100"),
        ] + [("expand[]", field) for field in self.HUB_FIELDS]

        try:
            async with aiohttp.ClientSession() as session:
                async with session.get(
                    self.MLX_HUB_API, params=params, timeout=self.HUB_TIMEOUT
                ) as response:
                    if response.status == 200:
                        data = await response.json()

                        for model_data in data:
                            model_id = model_data.get("id", "")

                            # All results should be from mlx-community with author filter
                            # But double-check just in case
                            if not (
                                model_id.startswith("mlx-community/")
                                or "mlx" in (model_data.get("library_name") or "")
                            ):
                                continue

                            if not self._answers_prompts(model_data):
                                other_ids.add(model_id)
                                continue

                            # Extract model info from the data
                            model_info = self._parse_huggingface_model(model_data)
                            if model_info:
                                models.append(model_info)

                        logger.info(f"Fetched {len(models)} MLX models from HuggingFace")
                    else:
                        logger.warning(
                            f"HuggingFace returned HTTP {response.status} for the MLX model list"
                        )
        except Exception as e:
            # repr, because a timeout has an empty message
            logger.error(f"Failed to fetch MLX models: {e!r}")

        # Also check local models
        local_models = await self._scan_local_models()

        # Merge local models with fetched ones
        fetched = {m.id: m for m in models}
        for local_model in local_models:
            hub_model = fetched.get(local_model.id)
            if hub_model is None:
                if local_model.id not in other_ids:
                    models.append(local_model)
            else:
                # What is on disk is exact; the hub entry may be an estimate.
                hub_model.size_gb = local_model.size_gb
                hub_model.ram_gb = local_model.ram_gb
                hub_model.recommended_ram = local_model.recommended_ram
                hub_model.context_window = local_model.context_window or hub_model.context_window
                hub_model.metadata["size_unknown"] = False

        return models

    def _answers_prompts(self, model_data: Dict[str, Any]) -> bool:
        """Whether an entry of the HuggingFace model list is no speech or image model."""
        return (
            model_data.get("pipeline_tag") in PROMPT_TAGS
            and not (model_data.get("library_name") or "").startswith("mlx-audio")
            and not AUDIO_MODEL.search(model_data.get("id", "").lower())
        )

    def _parse_huggingface_model(self, model_data: Dict[str, Any]) -> Optional[ModelInfo]:
        """Parse an entry of the HuggingFace model list into ModelInfo."""
        try:
            model_id = model_data.get("id", "")
            model_name = model_id.split("/")[-1] if "/" in model_id else model_id

            tags = model_data.get("tags") or []
            downloads = model_data.get("downloads") or 0
            likes = model_data.get("likes") or 0

            # Published file size, or an estimate from the name for repos without it
            size_bytes = (model_data.get("safetensors") or {}).get("totalFileSize") or 0
            size_gb = size_bytes / 1024**3 or self._extract_size_from_name(model_name) or 0

            capabilities = self._extract_capabilities(model_name, tags, model_data)
            context = self._extract_context(model_name, model_data)

            # Check if model is downloaded locally
            local_path = find_local_model(self.config, model_id)

            return ModelInfo(
                id=model_id,
                name=model_name,
                provider="mlx",
                size_gb=size_gb,
                ram_gb=size_gb * 1.2,
                context_window=context,
                capabilities=capabilities,
                online=False,
                open_source=True,
                recommended_ram=size_gb * 1.2,
                description="MLX model optimized for Apple Silicon",
                downloads=downloads,
                likes=likes,
                metadata={
                    "downloaded": local_path is not None,
                    "local_path": str(local_path) if local_path else None,
                    "size_unknown": size_gb == 0,
                    "tags": tags,
                    "library": model_data.get("library_name"),
                    "pipeline_tag": model_data.get("pipeline_tag"),
                },
            )
        except Exception as e:
            logger.debug(f"Failed to parse model {model_data.get('id')}: {e}")
            return None

    def _extract_size_from_name(self, model_name: str) -> Optional[float]:
        """Estimate the size in GB from the parameter count and bit width in the name.

        Returns None when the name has no parameter count.
        """
        model_lower = model_name.lower()

        bits_match = re.search(r"(\d+)-?bit", model_lower)
        bits = int(bits_match.group(1)) if bits_match else 4

        size_patterns = [
            (r"(\d+(?:\.\d+)?)b(?!it)", 1.0),  # billions of parameters, but not "4bit"
            (r"(\d+)m", 0.001),  # millions of parameters
        ]

        for pattern, billions in size_patterns:
            match = re.search(pattern, model_lower)
            if match:
                return float(match.group(1)) * billions * bits / 8

        return None

    def _extract_context(self, model_name: str, model_details: Dict[str, Any]) -> int:
        """Extract context window from model details or name; 0 when it is unknown."""
        model_lower = model_name.lower()

        # Check model config if available
        config = model_details.get("config") or {}
        if "max_position_embeddings" in config:
            return config["max_position_embeddings"]

        # Extract from name with regex
        context_patterns = [
            # No pattern for "1m": in a model name, "82M" is a parameter count.
            (r"(\d+)k", 1024),  # e.g., 32k, 128k
        ]

        for pattern, multiplier in context_patterns:
            match = re.search(pattern, model_lower)
            if match:
                return int(match.group(1)) * multiplier

        # Model-specific defaults
        if "llama-3.1" in model_lower or "llama-3-1" in model_lower:
            return 131072
        elif "deepseek" in model_lower:
            return 163840
        elif "mistral" in model_lower:
            return 32768
        elif "codellama" in model_lower:
            return 16384

        return 0

    def _extract_capabilities(
        self, model_name: str, tags: List[str], model_details: Dict[str, Any]
    ) -> List[ModelCapability]:
        """Extract capabilities from model metadata."""
        capabilities = []
        model_lower = model_name.lower()
        pipeline_tag = model_details.get("pipeline_tag") or ""

        # Before the tags: the hub has some of these as text-generation
        if "embed" in model_lower:
            return [ModelCapability.EMBEDDING]

        # Check tags first
        if "code" in tags or "text-generation" in tags:
            capabilities.append(ModelCapability.CHAT)

        # Check pipeline tag
        if pipeline_tag == "text-generation":
            if ModelCapability.CHAT not in capabilities:
                capabilities.append(ModelCapability.CHAT)
        elif pipeline_tag == "image-text-to-text":
            capabilities.extend([ModelCapability.VISION, ModelCapability.MULTIMODAL])

        # Check model name patterns
        if any(
            x in model_lower
            for x in ["code", "coder", "codellama", "deepseek-coder", "qwen2.5-coder"]
        ):
            if ModelCapability.CODE not in capabilities:
                capabilities.append(ModelCapability.CODE)
            if ModelCapability.CHAT not in capabilities:
                capabilities.append(ModelCapability.CHAT)
        elif any(x in model_lower for x in ["vision", "llava", "multimodal"]):
            if ModelCapability.VISION not in capabilities:
                capabilities.append(ModelCapability.VISION)
            if ModelCapability.MULTIMODAL not in capabilities:
                capabilities.append(ModelCapability.MULTIMODAL)
            if ModelCapability.CHAT not in capabilities:
                capabilities.append(ModelCapability.CHAT)
        elif any(x in model_lower for x in ["instruct", "chat", "assistant"]):
            if ModelCapability.CHAT not in capabilities:
                capabilities.append(ModelCapability.CHAT)

        # Default to chat if no capabilities found
        if not capabilities:
            capabilities.append(ModelCapability.CHAT)

        return capabilities

    async def _scan_local_models(self) -> List[ModelInfo]:
        """Scan for locally downloaded MLX models."""
        models = []

        for model_id, model_dir in local_model_dirs(self.config).items():
            try:
                config = json.loads((model_dir / "config.json").read_text())

                # Get actual size on disk
                size_gb = sum(f.stat().st_size for f in model_dir.rglob("*") if f.is_file()) / (
                    1024**3
                )

                name = model_id.split("/")[-1]
                models.append(
                    ModelInfo(
                        id=model_id,
                        name=name,
                        provider="mlx",
                        size_gb=size_gb,
                        ram_gb=size_gb * 1.2,
                        context_window=config.get("max_position_embeddings", 0),
                        capabilities=self._extract_capabilities(name, [], {}),
                        online=False,
                        open_source=True,
                        recommended_ram=size_gb * 1.2,
                        description="Local MLX model",
                        metadata={
                            "downloaded": True,
                            "local_path": str(model_dir),
                            "model_type": config.get("model_type"),
                            "architectures": config.get("architectures", []),
                        },
                    )
                )
            except Exception as e:
                logger.debug(f"Error reading local model {model_id}: {e}")

        return models

    async def _is_quantized(self, model_id: str) -> bool:
        """Whether a model on HuggingFace is quantized, which mlx_lm refuses to do again.

        It says so only after it has downloaded the model.
        """
        try:
            async with aiohttp.ClientSession() as session:
                async with session.get(
                    self.CONFIG_URL.format(model_id=model_id), timeout=self.HUB_TIMEOUT
                ) as response:
                    if response.status == 200:
                        # Not response.json(), because the hub serves the file as text/plain
                        config = json.loads(await response.text())
                        return "quantization" in config or bool(config.get("quantization_config"))
                    reason = f"HTTP {response.status}"
        except Exception as e:
            reason = repr(e)
        # Offline, for example, or a model that asks for a login
        logger.debug(f"No config.json for {model_id}, judging by its name: {reason}")
        return bool(re.search(r"\d-?bit|mxfp\d|-q\d|oq\d", model_id.lower()))

    async def download_model(self, model_id: str, progress_callback=None) -> bool:
        """Download an MLX model from HuggingFace.

        An existing copy stays in place until the new one is complete.

        mlx_lm shows its progress on the terminal itself, so progress_callback is never
        called. None hides the progress bars.
        """
        final_path = self._local_path(model_id)
        output_path = final_path.with_name(f".{final_path.name}.partial")
        old_path = final_path.with_name(f".{final_path.name}.old")

        try:
            is_quantized = await self._is_quantized(model_id)

            # Ensure MLX models directory exists
            self.mlx_path.mkdir(parents=True, exist_ok=True)

            # Left over from a killed download; mlx_lm refuses to write to an existing path
            if output_path.exists():
                shutil.rmtree(output_path)

            cmd = mlx_lm_command("convert", "--hf-path", model_id, "--mlx-path", str(output_path))
            if not is_quantized:
                cmd.append("-q")

            env = dict(os.environ)
            if not progress_callback:
                env["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"

            # The output is not captured: the progress bars need a terminal, and a pipe that
            # nobody reads would block the child once it is full.
            process = await asyncio.create_subprocess_exec(*cmd, env=env)
            await process.wait()

            if process.returncode == 0:
                if final_path.exists():
                    shutil.rmtree(old_path, ignore_errors=True)
                    final_path.rename(old_path)
                try:
                    output_path.rename(final_path)
                except OSError:
                    if old_path.exists():
                        old_path.rename(final_path)
                    raise
                shutil.rmtree(old_path, ignore_errors=True)
                logger.info(f"Successfully downloaded {model_id}")
                return True
            else:
                logger.error(
                    f"Failed to download {model_id}: mlx_lm exited with status {process.returncode}"
                )
                return False

        except Exception as e:
            logger.error(f"Error downloading model {model_id}: {e}")
            return False
        finally:
            shutil.rmtree(output_path, ignore_errors=True)

    async def is_model_available(self, model_id: str) -> bool:
        """Check if a model is available locally."""
        return find_local_model(self.config, model_id) is not None
