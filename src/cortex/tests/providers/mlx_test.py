"""
Tests for mlx.py provider module.

Removed with the API rewrite (features no longer exist on MLXProvider):
- chat() tests: chat moved to the CLI layer (subprocess-based), the provider
  has no chat method.
- validate_connection() and _parse_model_info() tests: methods were removed.
- download force flag test: download_model() no longer takes force.
"""

import asyncio
import contextlib
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

import aiohttp
from cortex.providers import ModelCapability, ModelInfo
from cortex.providers.mlx import MLXProvider, mlx_lm_command, mlx_model_source

from tests.fakes import make_cm, make_response, make_session_class, stand_in

# Records its arguments, one per line. Like mlx_lm it does not write to an existing path.
FAKE_MLX_LM = """
printf '%s\\n' "$@" > "$FAKE_DIR/args"
printf '%s' "$HF_HUB_DISABLE_PROGRESS_BARS" > "$FAKE_DIR/no_bars"
cat "$FAKE_DIR/stderr" >&2
while [ "$1" != --mlx-path ]; do shift; done
mkdir "$2" && printf '%s' "$FAKE_WEIGHTS" > "$2/weights" && exit "$FAKE_STATUS"
"""


@contextlib.contextmanager
def redirected_stderr(file):
    """Send what this process and its children write to stderr to a file."""
    saved = os.dup(2)
    os.dup2(file.fileno(), 2)
    try:
        yield
    finally:
        os.dup2(saved, 2)
        os.close(saved)


def _hub_model(model_id, tags=None, downloads=1000, likes=10, **fields):
    """Build a HuggingFace hub API list entry."""
    return {"id": model_id, "tags": tags or [], "downloads": downloads, "likes": likes, **fields}


class TestMLXProvider(unittest.TestCase):
    """Test MLX Provider."""

    def setUp(self):
        """Set up test fixtures with an isolated local model cache."""
        self.temp_dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.temp_dir)
        # Models are also looked for in caches under the home directory
        env = {"HOME": self.temp_dir, "PATH": os.environ["PATH"]}
        env_patcher = patch.dict(os.environ, env, clear=True)
        env_patcher.start()
        self.addCleanup(env_patcher.stop)
        self.provider = MLXProvider({"models_dir": f"{self.temp_dir}/mlx"})

    def _plant(self, path, config="{}"):
        """Create a downloaded model."""
        path.mkdir(parents=True)
        (path / "config.json").write_text(config)
        (path / "model.safetensors").write_text("weights")
        return path

    def _hub_snapshot(self, model_id):
        """Return the directory of a model in the HuggingFace cache."""
        hub = Path(self.temp_dir) / ".cache" / "huggingface" / "hub"
        return hub / f"models--{model_id.replace('/', '--')}" / "snapshots" / "abc"

    def _mock_hub_session(self, list_payload, status=200):
        """Build a fake aiohttp session serving the hub list."""
        session = MagicMock()
        session.get = MagicMock(
            side_effect=lambda url, **kwargs: make_cm(make_response(status, list_payload))
        )
        return session

    def _fetch(self, *entries):
        """Fetch models from a hub that lists the given entries."""
        session = self._mock_hub_session(list(entries))
        with patch("aiohttp.ClientSession", make_session_class(session)):
            return asyncio.run(self.provider.fetch_models())

    def test_initialization(self):
        """Test MLX provider initialization."""
        self.assertEqual(self.provider.name, "mlx")
        self.assertEqual(self.provider.mlx_path, Path(self.temp_dir) / "mlx")

    def test_fetch_models_success(self):
        """Test fetching MLX models from the hub API."""
        session = self._mock_hub_session(
            [
                _hub_model("mlx-community/test-model-7b", tags=["text-generation"]),
                _hub_model("mlx-community/code-model-13b"),
            ]
        )

        with patch("aiohttp.ClientSession", make_session_class(session)):
            models = asyncio.run(self.provider.fetch_models())

        self.assertEqual(len(models), 2)
        self.assertIsInstance(models[0], ModelInfo)
        self.assertEqual(models[0].id, "mlx-community/test-model-7b")
        self.assertEqual(models[0].provider, "mlx")
        self.assertFalse(models[0].online)
        self.assertTrue(models[0].open_source)

        # One request serves the whole list
        session.get.assert_called_once()
        self.assertEqual(session.get.call_args[0][0], "https://huggingface.co/api/models")
        params = session.get.call_args[1]["params"]
        self.assertIn(("expand[]", "safetensors"), params)
        self.assertIsNotNone(session.get.call_args[1]["timeout"].total)

    def test_models_dir_defaults_to_the_documented_one(self):
        """Test the directory used when the config names none."""
        with patch.dict(os.environ, {"HOME": self.temp_dir}):
            expected = Path(self.temp_dir) / ".cache" / "mlx_models"
            self.assertEqual(MLXProvider().mlx_path, expected)
            self.assertEqual(MLXProvider({"models_dir": "~/m"}).mlx_path, Path(self.temp_dir) / "m")

    def test_fetch_models_logs_an_http_error(self):
        """Test that a refused list request is reported."""
        session = self._mock_hub_session([], status=429)

        with patch("aiohttp.ClientSession", make_session_class(session)):
            with self.assertLogs("cortex.providers.mlx", "WARNING") as logs:
                self.assertEqual(asyncio.run(self.provider.fetch_models()), [])

        self.assertIn("429", logs.output[0])

    def test_published_size_wins_over_the_name(self):
        """Test the size from safetensors, and that null fields are accepted."""
        (model,) = self._fetch(
            _hub_model(
                "mlx-community/model-7b-4bit",
                safetensors={"totalFileSize": 20 * 1024**3},
                library_name=None,
                pipeline_tag=None,
            )
        )

        self.assertAlmostEqual(model.size_gb, 20.0)
        self.assertAlmostEqual(model.ram_gb, 24.0)
        self.assertFalse(model.size_unknown)

    def test_size_unknown_without_a_parameter_count(self):
        """Test that no size is made up; "4bit" is not four billion parameters."""
        for model in self._fetch(
            _hub_model("mlx-community/KAT-Coder-V2.5-Dev-OptiQ-4bit", safetensors=None),
            _hub_model("mlx-community/Kimi-K2.5"),
        ):
            self.assertTrue(model.size_unknown, model.id)
            self.assertEqual((model.size_gb, model.ram_gb), (0, 0))
            self.assertFalse(model.fits_in(1000))

    def test_local_copy_replaces_hub_estimates(self):
        """Test that a downloaded model shows what is on disk."""
        model_dir = self.provider.mlx_path / "mlx-community_Kimi-K2.5"
        self._plant(model_dir, '{"max_position_embeddings": 4096}')

        (model,) = self._fetch(_hub_model("mlx-community/Kimi-K2.5"))

        self.assertFalse(model.size_unknown)
        self.assertGreater(model.size_gb, 0)
        self.assertEqual(model.context_window, 4096)

    def test_fetch_models_skips_non_mlx_entries(self):
        """Test that non-mlx-community results are filtered out."""
        session = self._mock_hub_session(
            [
                _hub_model("mlx-community/good-model-7b"),
                _hub_model("someone-else/other-model-7b"),
            ]
        )

        with patch("aiohttp.ClientSession", make_session_class(session)):
            models = asyncio.run(self.provider.fetch_models())

        self.assertEqual([m.id for m in models], ["mlx-community/good-model-7b"])

    def test_fetch_models_lists_only_models_that_answer_a_prompt(self):
        """Test that speech and image models are left out, tagged or not."""
        models = self._fetch(
            _hub_model("mlx-community/chat", pipeline_tag="text-generation"),
            _hub_model("mlx-community/vision", pipeline_tag="image-text-to-text"),
            _hub_model("mlx-community/omni", pipeline_tag="any-to-any"),
            _hub_model("mlx-community/untagged", pipeline_tag=None),
            _hub_model("mlx-community/parrot", pipeline_tag="automatic-speech-recognition"),
            _hub_model("mlx-community/speaker", pipeline_tag="text-to-speech"),
            _hub_model("mlx-community/painter", pipeline_tag="text-to-image"),
            _hub_model("mlx-community/S3TokenizerV2", library_name="mlx-audio-plus"),
            _hub_model("mlx-community/whisper-small.en-mlx", library_name="mlx"),
            _hub_model("mlx-community/mel-roformer-mlx"),
        )

        expected = ["chat", "vision", "omni", "untagged"]
        self.assertEqual([m.name for m in models], expected)

    def test_downloaded_model_of_another_kind_is_not_listed(self):
        """Test a local copy, whose files do not tell what kind of model it is."""
        for name in ("speaker", "whisper-tiny", "Qwen3-TTS-12Hz", "chat"):
            self._plant(self._hub_snapshot(f"mlx-community/{name}"))
        speaker = _hub_model("mlx-community/speaker", pipeline_tag="text-to-speech")

        self.assertEqual([m.name for m in self._fetch(speaker)], ["chat"])

    def test_embedding_models_cannot_chat(self):
        """Test that the name decides, because the hub tags some of them text-generation."""
        name = "mlx-community/Qwen3-Embedding-0.6B-4bit-DWQ"
        tag = "text-generation"
        (model,) = self._fetch(_hub_model(name, [tag], pipeline_tag=tag))
        self.assertEqual(model.capabilities, [ModelCapability.EMBEDDING])

        self._plant(self._hub_snapshot(name))
        (model,) = asyncio.run(self.provider._scan_local_models())
        self.assertEqual(model.capabilities, [ModelCapability.EMBEDDING])

    def test_downloaded_coding_model_is_listed_as_one(self):
        """Test the capabilities of a local copy when the hub cannot be asked."""
        self._plant(self._hub_snapshot("mlx-community/Qwen2.5-Coder-7B-Instruct-4bit"))

        (model,) = self._fetch()

        self.assertEqual(set(model.capabilities), {ModelCapability.CHAT, ModelCapability.CODE})

    def test_fetch_models_hub_offline(self):
        """Test fetching models when the hub API is unreachable."""
        session = MagicMock()
        session.get = MagicMock(side_effect=aiohttp.ClientConnectionError("Connection refused"))

        with patch("aiohttp.ClientSession", make_session_class(session)):
            models = asyncio.run(self.provider.fetch_models())

        self.assertEqual(models, [])

    def test_fetch_models_size_parse(self):
        """Test model size estimation from parameter counts in the id."""
        session = self._mock_hub_session(
            [
                _hub_model("mlx-community/model-1b"),
                _hub_model("mlx-community/model-7b-4bit"),
                _hub_model("mlx-community/model-13b"),
                _hub_model("mlx-community/model-70b"),
                _hub_model("mlx-community/model-8B-8bit"),
                _hub_model("mlx-community/model-35B-A3B-6-bit"),
            ]
        )

        with patch("aiohttp.ClientSession", make_session_class(session)):
            models = asyncio.run(self.provider.fetch_models())

        # 0.5 GB per billion params at 4-bit quantization
        self.assertAlmostEqual(models[0].size_gb, 0.5, places=1)
        self.assertAlmostEqual(models[1].size_gb, 3.5, places=1)
        self.assertAlmostEqual(models[2].size_gb, 6.5, places=1)
        self.assertAlmostEqual(models[3].size_gb, 35.0, places=1)
        # Twice that at 8-bit
        self.assertAlmostEqual(models[4].size_gb, 8.0, places=1)
        self.assertAlmostEqual(models[5].size_gb, 26.25, places=1)

        # RAM estimate is 1.2x the model size
        for model in models:
            self.assertAlmostEqual(model.ram_gb, model.size_gb * 1.2, places=2)

    def test_extract_capabilities(self):
        """Test capability detection from model names."""
        code_caps = self.provider._extract_capabilities("CodeLlama-7b", [], {})
        self.assertIn(ModelCapability.CODE, code_caps)
        self.assertIn(ModelCapability.CHAT, code_caps)

        vision_caps = self.provider._extract_capabilities("phi-3-vision", [], {})
        self.assertIn(ModelCapability.VISION, vision_caps)
        self.assertIn(ModelCapability.MULTIMODAL, vision_caps)

        default_caps = self.provider._extract_capabilities("random-model", [], {})
        self.assertEqual(default_caps, [ModelCapability.CHAT])

    def test_extract_context(self):
        """Test context window extraction from names and configs."""
        self.assertEqual(self.provider._extract_context("model-32k", {}), 32 * 1024)
        self.assertEqual(self.provider._extract_context("Llama-3.1-Instruct", {}), 131072)
        self.assertEqual(
            self.provider._extract_context("plain", {"config": {"max_position_embeddings": 4096}}),
            4096,
        )
        self.assertEqual(self.provider._extract_context("plain", {}), 0)
        # 82 million parameters, not tokens
        self.assertEqual(self.provider._extract_context("Kokoro-82M", {}), 0)

    def _download(
        self, model_id, status=0, weights="new", stderr="", callback=None, config=None, hub=None
    ):
        """Run download_model with a stand-in for mlx_lm; return (result, arguments, stderr).

        The hub serves config as the config.json of the model, unless hub says what
        ClientSession.get() does instead.
        """
        bin_dir = Path(self.temp_dir) / "bin"
        stand_in(bin_dir / "python", FAKE_MLX_LM)
        self.hub_session = MagicMock()
        response = make_response(200, text=json.dumps(config or {}))
        self.hub_session.get = MagicMock(**(hub or {"return_value": make_cm(response)}))
        (bin_dir / "stderr").write_text(stderr)
        env = {
            "PATH": f"{bin_dir}:/usr/bin:/bin",
            "FAKE_DIR": str(bin_dir),
            "FAKE_STATUS": str(status),
            "FAKE_WEIGHTS": weights,
        }
        download = self.provider.download_model(model_id, callback)
        with (
            patch.dict(os.environ, env),
            patch("sys.executable", str(bin_dir / "python")),
            patch("aiohttp.ClientSession", make_session_class(self.hub_session)),
        ):
            with tempfile.TemporaryFile() as captured, redirected_stderr(captured):
                result = asyncio.run(asyncio.wait_for(download, 60))
                captured.seek(0)
                output = captured.read().decode()
        return result, (bin_dir / "args").read_text().splitlines(), output

    def _files(self):
        """Map the files under the models directory to their contents."""
        root = self.provider.mlx_path
        return {str(p.relative_to(root)): p.read_text() for p in root.rglob("*") if p.is_file()}

    def test_download_model_success(self):
        """Test downloading an MLX model successfully."""
        result, command, _ = self._download("mlx-community/test-model")

        self.assertTrue(result)
        self.assertEqual(command[:3], mlx_lm_command("convert")[1:])
        self.assertEqual(command[command.index("--hf-path") + 1], "mlx-community/test-model")
        # Full-precision models get quantized on download
        self.assertIn("-q", command)
        self.assertEqual(self._files(), {"mlx-community_test-model/weights": "new"})

    def test_download_model_prequantized_skips_quantization(self):
        """Test that the model's own config decides, which mlx_lm looks at too."""
        for config, quantize in (
            ({"quantization": {"group_size": 32, "bits": 4, "mode": "mxfp4"}}, False),
            ({"quantization_config": {"quant_method": "mxfp4"}}, False),
            ({"quantization_config": None}, True),
            ({"model_type": "llama"}, True),
        ):
            for model_id in ("mlx-community/Kimi-K2.5", "org/trained-with-4bit"):
                with self.subTest(config=config, model_id=model_id):
                    result, command, _ = self._download(model_id, config=config)

                    self.assertTrue(result)
                    self.assertEqual("-q" in command, quantize)
                    self.hub_session.get.assert_called_once()
                    self.assertEqual(
                        self.hub_session.get.call_args[0][0],
                        f"https://huggingface.co/{model_id}/resolve/main/config.json",
                    )
                    self.assertIsNotNone(self.hub_session.get.call_args[1]["timeout"].total)

    def test_download_model_without_the_config_judges_by_the_name(self):
        """Test a hub that cannot be reached, or wants a login, or answers nonsense."""
        for hub in (
            {"side_effect": aiohttp.ClientConnectionError("refused")},
            {"side_effect": asyncio.TimeoutError()},
            {"return_value": make_cm(make_response(401, text="Access denied"))},
            {"return_value": make_cm(make_response(200, text="<html>"))},
            {"return_value": make_cm(make_response(200, text="[]"))},
        ):
            for model_id, quantize in (
                ("mlx-community/m-4bit", False),
                ("mlx-community/m-5bit", False),
                ("mlx-community/m-6-bit", False),
                ("mlx-community/gpt-oss-20b-MXFP4-Q8", False),
                ("mlx-community/m-oQ4e-mtp", False),
                ("org/Qwen3-8B", True),
            ):
                with self.subTest(hub=hub, model_id=model_id):
                    result, command, _ = self._download(model_id, hub=hub)
                    self.assertTrue(result)
                    self.assertEqual("-q" in command, quantize)

    def test_download_model_replaces_the_old_copy_only_on_success(self):
        """Test that a failed re-download keeps the model that is there."""
        self._download("org/model", weights="old")
        # A download that was killed leaves its directory behind
        (self.provider.mlx_path / ".org_model.partial").mkdir()

        with self.assertLogs("cortex.providers.mlx", "ERROR"):
            result, _, _ = self._download("org/model", status=1)
        self.assertFalse(result)
        self.assertEqual(self._files(), {"org_model/weights": "old"})

        result, _, _ = self._download("org/model")
        self.assertTrue(result)
        self.assertEqual(self._files(), {"org_model/weights": "new"})
        self.assertEqual([p.name for p in self.provider.mlx_path.iterdir()], ["org_model"])

    def test_download_model_that_cannot_be_moved_keeps_the_old_copy(self):
        """Test that the old model comes back when the new one cannot take its place."""
        self._download("org/model", weights="old")
        rename = Path.rename

        def fail(path, target):
            if path.name.endswith(".partial"):
                raise OSError("no space left")
            return rename(path, target)

        with patch.object(Path, "rename", fail):
            with self.assertLogs("cortex.providers.mlx", "ERROR") as logs:
                result, _, _ = self._download("org/model")

        self.assertFalse(result)
        self.assertIn("no space left", logs.output[0])
        self.assertEqual(self._files(), {"org_model/weights": "old"})
        self.assertEqual([p.name for p in self.provider.mlx_path.iterdir()], ["org_model"])

    def test_download_model_shows_the_output_of_the_tool(self):
        """Test that any amount of stderr reaches the terminal, and does not block the tool."""
        text = "Fetching 5 files: 40%\n" * 50000

        result, _, output = self._download("org/model", stderr=text)

        self.assertTrue(result)
        self.assertEqual(output, text)

    def test_download_model_without_progress(self):
        """Test that no callback turns the progress bars of the HuggingFace tools off."""
        for callback, expected in ((None, "1"), (print, "")):
            self._download("org/model", callback=callback)
            disabled = (Path(self.temp_dir) / "bin" / "no_bars").read_text()
            self.assertEqual(disabled, expected)

    def test_download_model_ignores_the_mlx_lm_command(self):
        """Test that another Python's command, such as a pyenv shim, is not used."""
        stand_in(Path(self.temp_dir) / "bin" / "mlx_lm", "exit 127\n")

        result, command, _ = self._download("org/model")

        self.assertTrue(result)
        self.assertEqual(command[:3], mlx_lm_command("convert")[1:])

    def test_mlx_lm_imports_nothing_from_the_current_directory(self):
        """Test the command with a real interpreter, in a project that has such files."""
        library, project = Path(self.temp_dir) / "library", Path(self.temp_dir) / "project"
        (library / "mlx_lm").mkdir(parents=True)
        # Without this file, an mlx_lm that is installed would come first
        (library / "mlx_lm" / "__init__.py").touch()
        (library / "mlx_lm" / "__main__.py").write_text("from . import cli\n")
        (library / "mlx_lm" / "cli.py").write_text(
            "import os, queue, sys\nprint(os.environ.get('PYTHONSAFEPATH'), sys.argv)\n"
        )
        (project / "mlx_lm").mkdir(parents=True)
        # Python has not loaded any of these yet when it starts the command
        for name in ("mlx_lm/__init__", "mlx_lm/__main__", "queue", "runpy", "types"):
            (project / f"{name}.py").write_text(f"raise SystemExit('{name} of the project')\n")

        result = subprocess.run(
            mlx_lm_command("convert", "--help"),
            cwd=project,
            env={**os.environ, "PYTHONPATH": str(library), "PYTHONDONTWRITEBYTECODE": "1"},
            capture_output=True,
            text=True,
            timeout=60,
        )

        self.assertEqual((result.returncode, result.stderr), (0, ""))
        # The variable is for the processes that mlx_lm starts
        self.assertEqual(result.stdout, "1 ['mlx_lm', 'convert', '--help']\n")

    def test_is_model_available(self):
        """Test local model availability check."""
        for path in (
            self.provider.mlx_path / "mlx-community_m",
            Path(self.temp_dir) / ".cache" / "mlx" / "mlx-community_m",
            self._hub_snapshot("mlx-community/m"),
        ):
            with self.subTest(path=path):
                self.assertFalse(asyncio.run(self.provider.is_model_available("mlx-community/m")))
                self._plant(path)
                self.assertTrue(asyncio.run(self.provider.is_model_available("mlx-community/m")))
                (model,) = self._fetch(_hub_model("mlx-community/m"))
                self.assertTrue(model.metadata["downloaded"])
                self.assertEqual(model.metadata["local_path"], str(path))
                # Without its weights it is only the start of a download
                (path / "model.safetensors").unlink()
                self.assertFalse(asyncio.run(self.provider.is_model_available("mlx-community/m")))
                self.assertEqual(asyncio.run(self.provider._scan_local_models()), [])

    def test_part_of_a_sharded_model_is_not_a_model(self):
        """Test an interrupted download, which leaves the files that were finished."""

        def found():
            listed = asyncio.run(self.provider._scan_local_models())
            available = asyncio.run(self.provider.is_model_available("mlx-community/m"))
            self.assertEqual([m.id for m in listed], ["mlx-community/m"] * available)
            return available

        model_dir = self._hub_snapshot("mlx-community/m")
        shard = "model-0000{}-of-0000{}.safetensors"
        for case, names in (
            ("one file", ["model.safetensors"]),
            ("two files", [shard.format(n, 2) for n in (1, 2)]),
            ("counted from 0 to 2", [shard.format(n, 2) for n in (0, 1, 2)]),
        ):
            # Many repositories have the index of the original model, which had other files
            for indexed in (names, [shard.format(n, 9) for n in range(1, 10)], None):
                with self.subTest(case=case, indexed=indexed):
                    shutil.rmtree(model_dir, ignore_errors=True)
                    model_dir.mkdir(parents=True)
                    (model_dir / "config.json").write_text("{}")
                    # The original format of some models, which mlx_lm does not load
                    (model_dir / "consolidated.safetensors").touch()
                    if indexed:
                        weight_map = {f"layer{n}": name for n, name in enumerate(indexed)}
                        index = model_dir / "model.safetensors.index.json"
                        index.write_text(json.dumps({"weight_map": weight_map}))
                    for name in names:
                        self.assertFalse(found(), f"before {name}")
                        (model_dir / name).touch()
                    self.assertTrue(found())

    def test_hub_cache_can_be_moved(self):
        """Test the variables that HuggingFace tools read."""
        root = Path(self.temp_dir) / "moved"
        self._plant(root / "hub" / "models--mlx-community--m" / "snapshots" / "abc")
        for env in ({"HF_HOME": str(root)}, {"HF_HUB_CACHE": str(root / "hub")}):
            with patch.dict(os.environ, env):
                self.assertTrue(asyncio.run(self.provider.is_model_available("mlx-community/m")))

    def test_model_source(self):
        """Test what mlx_lm is given: it finds a model in the HuggingFace cache by its id."""
        config = self.provider.config
        self._plant(self._hub_snapshot("mlx-community/m"))
        self.assertEqual(mlx_model_source(config, "mlx-community/m"), "mlx-community/m")

        legacy = self._plant(Path(self.temp_dir) / ".cache" / "mlx" / "mlx-community_m")
        self.assertEqual(mlx_model_source(config, "mlx-community/m"), str(legacy))
        current = self._plant(self.provider.mlx_path / "mlx-community_m")
        self.assertEqual(mlx_model_source(config, "mlx-community/m"), str(current))

    def test_scan_local_models(self):
        """Test scanning locally downloaded models."""
        model_dir = self.provider.mlx_path / "mlx-community_local_model"
        config = '{"architectures": ["LlamaForCausalLM"], "max_position_embeddings": 4096}'
        self._plant(model_dir, config)
        self._plant(self.provider.mlx_path / ".mlx-community_other.partial", config)
        self._plant(self._hub_snapshot("mlx-community/hub--model"), config)
        # Not made for MLX, and a second copy of the first model
        self._plant(self._hub_snapshot("someone/other"), config)
        self._plant(self._hub_snapshot("mlx-community/local_model"), config)

        models = asyncio.run(self.provider._scan_local_models())

        # Only the first underscore stands for the slash
        self.assertEqual(
            [m.id for m in models], ["mlx-community/local_model", "mlx-community/hub--model"]
        )
        self.assertEqual(models[0].metadata["local_path"], str(model_dir))
        self.assertEqual(models[0].context_window, 4096)
        self.assertTrue(models[0].metadata["downloaded"])
        self.assertEqual(models[0].capabilities, [ModelCapability.CHAT])

    def test_scan_skips_only_the_unreadable_model(self):
        """Test that a broken config.json does not hide the other models."""
        self._plant(self.provider.mlx_path / "mlx-community_a", "{broken")
        self._plant(self.provider.mlx_path / "mlx-community_b", "{}")

        models = asyncio.run(self.provider._scan_local_models())

        self.assertEqual([m.id for m in models], ["mlx-community/b"])


if __name__ == "__main__":
    unittest.main()
