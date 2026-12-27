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
import os
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

import aiohttp
from cortex.providers import ModelCapability, ModelInfo, ProviderType
from cortex.providers.mlx import MLXProvider, mlx_model_source

from tests.fakes import make_cm, make_response, make_session_class

# Records its arguments, one per line. Like mlx_lm it does not write to an existing path.
FAKE_MLX_LM = """#!/bin/sh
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
        self.provider = MLXProvider({"models_dir": f"{self.temp_dir}/mlx", "port": 9999})
        self.fake_name = "mlx_lm"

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
        self.assertEqual(self.provider.provider_type, ProviderType.OFFLINE)
        self.assertFalse(self.provider.requires_api_key)
        self.assertEqual(self.provider.port, 9999)
        self.assertEqual(MLXProvider().port, 8080)
        self.assertIsNone(self.provider.server_process)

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

    def _download(self, model_id, status=0, weights="new", stderr="", callback=None):
        """Run download_model with a stand-in for mlx_lm; return (result, arguments, stderr)."""
        bin_dir = Path(self.temp_dir) / "bin"
        bin_dir.mkdir(exist_ok=True)
        fake = bin_dir / self.fake_name
        fake.write_text(FAKE_MLX_LM)
        fake.chmod(0o755)
        (bin_dir / "stderr").write_text(stderr)
        env = {
            "PATH": f"{bin_dir}:/usr/bin:/bin",
            "FAKE_DIR": str(bin_dir),
            "FAKE_STATUS": str(status),
            "FAKE_WEIGHTS": weights,
        }
        download = self.provider.download_model(model_id, callback)
        with patch.dict(os.environ, env), patch("sys.executable", str(bin_dir / "python")):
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
        self.assertEqual(command[0], "convert")
        self.assertEqual(command[command.index("--hf-path") + 1], "mlx-community/test-model")
        # Full-precision models get quantized on download
        self.assertIn("-q", command)
        self.assertEqual(self._files(), {"mlx-community_test-model/weights": "new"})

    def test_download_model_prequantized_skips_quantization(self):
        """Test that pre-quantized models are not re-quantized."""
        result, command, _ = self._download("mlx-community/test-model-4bit")

        self.assertTrue(result)
        self.assertNotIn("-q", command)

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

    def test_download_model_without_the_mlx_lm_command(self):
        """Test that the module of the running interpreter is used instead."""
        self.fake_name = "python"

        result, command, _ = self._download("org/model")

        self.assertTrue(result)
        self.assertEqual(command[:3], ["-m", "mlx_lm", "convert"])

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

    def test_scan_skips_only_the_unreadable_model(self):
        """Test that a broken config.json does not hide the other models."""
        self._plant(self.provider.mlx_path / "mlx-community_a", "{broken")
        self._plant(self.provider.mlx_path / "mlx-community_b", "{}")

        models = asyncio.run(self.provider._scan_local_models())

        self.assertEqual([m.id for m in models], ["mlx-community/b"])

    def test_get_server_status_stopped(self):
        """Test server status when no server is running."""
        status = asyncio.run(self.provider.get_server_status())

        self.assertFalse(status["running"])
        self.assertEqual(status["port"], 9999)
        self.assertEqual(status["type"], "mlx")

    def test_start_server(self):
        """Test the command, and that a server which exits at once was not started."""
        for returncode, started in ((None, True), (1, False)):
            with self.subTest(returncode=returncode):
                self.provider.server_process = None
                spawn = AsyncMock(return_value=MagicMock(returncode=returncode))
                with (
                    patch("asyncio.create_subprocess_exec", spawn),
                    patch("asyncio.sleep", AsyncMock()),
                ):
                    self.assertEqual(asyncio.run(self.provider.start_server("org/m")), started)

                command = ("mlx_lm.server", "--port", "9999", "--model", "org/m")
                self.assertEqual(spawn.call_args[0], command)
                status = asyncio.run(self.provider.get_server_status())
                self.assertEqual(status["running"], started)

    def test_stop_server_terminates_the_process(self):
        """Test that the server is asked to end, waited for and forgotten."""
        process = MagicMock(returncode=None, wait=AsyncMock())
        self.provider.server_process = process

        self.assertTrue(asyncio.run(self.provider.stop_server()))

        process.terminate.assert_called_once_with()
        process.wait.assert_awaited_once_with()
        self.assertFalse(asyncio.run(self.provider.get_server_status())["running"])

    def test_stop_server_without_process(self):
        """Test stopping when no server process exists."""
        self.assertTrue(asyncio.run(self.provider.stop_server()))


if __name__ == "__main__":
    unittest.main()
