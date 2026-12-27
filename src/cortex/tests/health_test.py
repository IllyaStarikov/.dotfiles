"""
Tests for health.py module.
"""

import asyncio
import os
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

import aiohttp
from cortex.config import API_KEY_VARS
from cortex.health import HealthMonitor

from tests.fakes import make_cm, make_response, make_session_class


class TestHealthMonitor(unittest.TestCase):
    """Test HealthMonitor class."""

    def setUp(self):
        """Set up test fixtures."""
        self.monitor = HealthMonitor()

    def test_initialization(self):
        """Test HealthMonitor initialization."""
        self.assertIsInstance(self.monitor.checks, dict)
        self.assertIn("system", self.monitor.checks)
        self.assertIn("mlx_server", self.monitor.checks)
        self.assertIn("ollama_server", self.monitor.checks)
        self.assertIn("api_keys", self.monitor.checks)
        self.assertIn("network", self.monitor.checks)
        self.assertIn("disk_space", self.monitor.checks)
        self.assertIn("model_cache", self.monitor.checks)

    @patch("psutil.cpu_percent")
    @patch("psutil.virtual_memory")
    @patch("psutil.disk_usage")
    def test_check_system_resources_healthy(self, mock_disk, mock_memory, mock_cpu):
        """Test system resource check when healthy."""
        mock_cpu.return_value = 25.0

        mock_mem = MagicMock()
        mock_mem.percent = 50.0
        mock_mem.available = 32 * (1024**3)  # 32 GB
        mock_memory.return_value = mock_mem

        mock_disk_usage = MagicMock()
        mock_disk_usage.percent = 60.0
        mock_disk_usage.free = 100 * (1024**3)  # 100 GB
        mock_disk.return_value = mock_disk_usage

        result = asyncio.run(self.monitor.check_system_resources())

        self.assertEqual(result["status"], "healthy")
        self.assertEqual(result["cpu_percent"], 25.0)
        self.assertEqual(result["memory_percent"], 50.0)
        self.assertEqual(len(result["issues"]), 0)

    @patch("psutil.cpu_percent")
    @patch("psutil.virtual_memory")
    @patch("psutil.disk_usage")
    def test_check_system_resources_warning(self, mock_disk, mock_memory, mock_cpu):
        """Test system resource check with warnings."""
        mock_cpu.return_value = 92.0  # High CPU

        mock_mem = MagicMock()
        mock_mem.percent = 91.0  # High memory
        mock_mem.available = 3 * (1024**3)
        mock_memory.return_value = mock_mem

        mock_disk_usage = MagicMock()
        mock_disk_usage.percent = 60.0
        mock_disk_usage.free = 100 * (1024**3)
        mock_disk.return_value = mock_disk_usage

        result = asyncio.run(self.monitor.check_system_resources())

        self.assertEqual(result["status"], "warning")
        self.assertGreater(len(result["issues"]), 0)
        self.assertIn("High CPU usage", result["issues"][0])
        self.assertIn("High memory usage", result["issues"][1])

    @patch("psutil.cpu_percent")
    @patch("psutil.virtual_memory")
    @patch("psutil.disk_usage")
    def test_check_system_resources_critical(self, mock_disk, mock_memory, mock_cpu):
        """Test system resource check with critical status."""
        mock_cpu.return_value = 50.0

        mock_mem = MagicMock()
        mock_mem.percent = 96.0  # Critical memory
        mock_mem.available = 1 * (1024**3)
        mock_memory.return_value = mock_mem

        mock_disk_usage = MagicMock()
        mock_disk_usage.percent = 96.0  # Critical disk
        mock_disk_usage.free = 5 * (1024**3)
        mock_disk.return_value = mock_disk_usage

        result = asyncio.run(self.monitor.check_system_resources())

        self.assertEqual(result["status"], "critical")
        self.assertGreater(len(result["issues"]), 0)

    def test_check_mlx_server_running(self):
        """Test MLX server check when running."""
        response = make_response(200, {"data": [{"id": "model1"}, {"id": "model2"}]})
        mock_session = MagicMock()
        mock_session.get = MagicMock(return_value=make_cm(response))

        with patch("aiohttp.ClientSession", make_session_class(mock_session)):
            result = asyncio.run(self.monitor.check_mlx_server())

        self.assertEqual(result["status"], "healthy")
        self.assertTrue(result["running"])
        self.assertEqual(result["models"], 2)

    def test_check_mlx_server_offline(self):
        """Test MLX server check when offline."""
        mock_session = MagicMock()
        mock_session.get = MagicMock(side_effect=ConnectionError("Connection refused"))

        with patch("aiohttp.ClientSession", make_session_class(mock_session)):
            result = asyncio.run(self.monitor.check_mlx_server())

        self.assertEqual(result["status"], "offline")
        self.assertFalse(result["running"])

    def _probe(self, check, **session_get):
        """Run a server check against a fake session; return (result, requested URL)."""
        session = MagicMock()
        session.get = MagicMock(**session_get)
        with patch("aiohttp.ClientSession", make_session_class(session)):
            result = asyncio.run(self.monitor.run_health_checks([check]))[check]
        return result, session.get.call_args[0][0]

    def test_server_checks_request_the_configured_port(self):
        """Test the URL of both checks, by default and with configured ports."""
        response = make_cm(make_response(200, {"models": [{}, {}, {}], "data": [{}, {}, {}]}))
        cases = (("mlx_server", 8080, "/v1/models"), ("ollama_server", 11434, "/api/tags"))
        for check, port, path in cases:
            result, url = self._probe(check, return_value=response)
            self.assertEqual(url, f"http://localhost:{port}{path}")
            self.assertEqual((result["status"], result["models"]), ("healthy", 3))

        self.monitor.configure({"providers": {"mlx": {"port": 9999}, "ollama": {"port": 9998}}})
        for (check, _, path), port in zip(cases, (9999, 9998)):
            result, url = self._probe(check, return_value=response)
            self.assertEqual(url, f"http://localhost:{port}{path}")
            self.assertEqual(result["port"], port)

    def test_mlx_server_without_a_huggingface_cache(self):
        """Test the answer without a body that mlx_lm sends then; aiohttp reads it as None."""
        result, _ = self._probe("mlx_server", return_value=make_cm(make_response(200)))
        self.assertEqual((result["status"], result["models"]), ("healthy", 0))
        self.assertTrue(result["running"])

    def test_server_checks_report_every_failure(self):
        """Test that each kind of failure has its status and never breaks the summary."""
        bad_json = make_response(200)
        bad_json.json.side_effect = aiohttp.ContentTypeError(MagicMock(), ())
        cases = (
            ({"return_value": make_cm(make_response(404))}, "error", "HTTP 404"),
            ({"return_value": make_cm(bad_json)}, "error", "ContentTypeError"),
            ({"return_value": make_cm(make_response(200, []))}, "error", "TypeError"),
            ({"return_value": make_cm(make_response(200, {"a": 1}))}, "error", "KeyError"),
            ({"side_effect": aiohttp.ServerDisconnectedError()}, "error", "ServerDisconnected"),
            ({"side_effect": asyncio.TimeoutError()}, "timeout", "not responding"),
            ({"side_effect": ConnectionError()}, "offline", None),
        )
        for check in ("mlx_server", "ollama_server"):
            for session_get, status, message in cases:
                with self.subTest(check=check, status=status, message=message):
                    result, _ = self._probe(check, **session_get)
                    self.assertEqual(result["status"], status)
                    self.assertFalse(result["running"])
                    summary = self.monitor.get_summary()
                    if message:
                        self.assertIn(message, result["message"])
                        self.assertEqual(summary["overall_status"], "degraded")
                        self.assertIn(message, summary["issues"][0])
                    else:
                        # Not running is normal
                        self.assertEqual(summary["overall_status"], "healthy")
                        self.assertEqual(summary["issues"], [])

    def test_check_that_raises_reaches_the_summary(self):
        """Test that a crashed check is not mistaken for a healthy system."""

        async def crash():
            raise RuntimeError("boom")

        self.monitor.checks["system"] = crash
        with self.assertLogs("cortex.health", "ERROR"):
            results = asyncio.run(self.monitor.run_health_checks(["system"]))

        self.assertEqual(results["system"]["status"], "error")
        summary = self.monitor.get_summary()
        self.assertEqual((summary["overall_status"], summary["checks_run"]), ("degraded", 1))
        self.assertEqual(summary["issues"], ["system: boom"])
        self.assertIsNotNone(summary["last_update"])

    @patch("psutil.cpu_percent", return_value=95.0)
    @patch("psutil.virtual_memory")
    @patch("psutil.disk_usage")
    def test_worst_resource_decides(self, mock_disk, mock_memory, _cpu):
        """Test that a later, milder problem does not lower the status."""
        mock_memory.return_value = MagicMock(percent=97.0, available=1024**3)
        mock_disk.return_value = MagicMock(percent=92.0, free=1024**3)

        result = asyncio.run(self.monitor.run_health_checks(["system"]))["system"]

        self.assertEqual(result["status"], "critical")
        (issue,) = self.monitor.get_summary()["issues"]
        for text in ("High CPU usage", "High memory usage: 97.0%", "Low disk space"):
            self.assertIn(text, issue)

    def _api_keys(self, *names):
        """Run the check in an environment where only these variables are set."""
        with patch.dict(os.environ, dict.fromkeys(names, "test-key"), clear=True):
            return asyncio.run(self.monitor.check_api_keys())

    def test_check_api_keys_configured(self):
        """Test that a key counts under every name that its provider reads."""
        for provider, names in API_KEY_VARS.items():
            for name in names:
                with self.subTest(name=name):
                    result = self._api_keys(name)
                    self.assertEqual((result["status"], result["configured"]), ("healthy", 1))
                    self.assertTrue(result["details"][provider])

        every_name = [name for names in API_KEY_VARS.values() for name in names]
        result = self._api_keys(*every_name)
        self.assertEqual((result["configured"], result["total"]), (3, 3))

    def test_check_api_keys_none_configured(self):
        """Test API keys check when none configured."""
        result = self._api_keys()

        self.assertEqual(result["status"], "warning")
        self.assertEqual(result["configured"], 0)

    def test_check_network_healthy(self):
        """Test network check when healthy."""
        mock_session = MagicMock()
        mock_session.head = MagicMock(return_value=make_cm(make_response(200)))

        with patch("aiohttp.ClientSession", make_session_class(mock_session)):
            result = asyncio.run(self.monitor.check_network())

        self.assertEqual(result["status"], "healthy")
        self.assertEqual(result["connectivity"], 100.0)

    def test_check_network_degraded(self):
        """Test that the network is healthy while most endpoints answer."""
        ok, failed = make_cm(make_response(200)), ConnectionError("refused")
        # Without a key the endpoints answer 404 or 421, which shows that they are reachable
        denied, down = make_cm(make_response(404)), make_cm(make_response(503))
        for answers, status, connectivity in (
            ([ok, failed, ok], "healthy", 200 / 3),
            ([failed, ok, failed], "degraded", 100 / 3),
            ([denied, denied, down], "healthy", 200 / 3),
            ([down, ok, down], "degraded", 100 / 3),
        ):
            with self.subTest(status=status):
                session = MagicMock()
                session.head = MagicMock(side_effect=answers)
                with patch("aiohttp.ClientSession", make_session_class(session)):
                    result = asyncio.run(self.monitor.check_network())

                self.assertEqual(result["status"], status)
                self.assertAlmostEqual(result["connectivity"], connectivity)

    def _home(self):
        """Use a new, empty home directory, and the caches in it, until the test ends."""
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        home = Path(directory.name).resolve()
        # Nothing else: HF_HOME, for example, moves the HuggingFace cache
        patcher = patch.dict(os.environ, {"HOME": str(home)}, clear=True)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.monitor.configure({})
        return home

    @staticmethod
    def _plant(model_dir, size=1000):
        """Create a complete model whose files have this size in all."""
        model_dir.mkdir(parents=True)
        (model_dir / "config.json").write_text("{}")
        (model_dir / "model.safetensors").write_bytes(b"x" * (size - 2))
        return model_dir

    def _plant_in_hub(self, name, size=1000):
        """Create a model as the HuggingFace tools do: links to files with a hash as name."""
        repo = Path.home() / ".cache" / "huggingface" / "hub" / f"models--mlx-community--{name}"
        blobs, snapshot = self._plant(repo / "blobs", size), repo / "snapshots" / "abc"
        snapshot.mkdir(parents=True)
        for number, blob in enumerate(sorted(blobs.iterdir())):
            (snapshot / blob.name).symlink_to(blob.rename(blobs / str(number)))

    @patch("psutil.disk_usage")
    def test_check_disk_space(self, mock_disk_usage):
        """Test that a disk on which a model of a useful size no longer fits is a warning."""
        self._home()
        for free, status in ((50, "healthy"), (5, "warning")):
            mock_disk_usage.return_value = MagicMock(free=free * 1024**3, total=500 * 1024**3)
            result = asyncio.run(self.monitor.check_disk_space())
            self.assertEqual(result["status"], status)
            self.assertEqual((result["free_space_gb"], result["total_space_gb"]), (free, 500))
            self.assertEqual(result["model_cache_gb"], 0)

    def test_model_checks_see_every_cache(self):
        """Test that the models that cortex finds are counted, and each file once."""
        home = self._home()
        self._plant(home / ".cache" / "mlx_models" / "mlx-community_a", 1000)
        self._plant(home / ".cache" / "mlx" / "mlx-community_b", 200)
        self._plant_in_hub("c", 30)
        # Takes space too, but cortex cannot run it and does not list it
        self._plant_in_hub("whisper-tiny", 7)
        self._plant(home / ".ollama" / "models" / "blobs", 4)
        # A second copy takes space, but is no other model
        self._plant_in_hub("a", 50000)

        def used():
            disk = asyncio.run(self.monitor.check_disk_space())
            return round(disk["model_cache_gb"] * 1024**3)

        self.assertEqual(self._model_cache({"running": False})["mlx_models"], 3)
        self.assertEqual(used(), 51241)

        # The configured directory can be one that is looked in anyway
        self.monitor.configure({"providers": {"mlx": {"models_dir": "~/.cache/mlx"}}})
        self.assertEqual(self._model_cache({"running": False})["mlx_models"], 3)
        self.assertEqual(used(), 50241)

    def test_check_model_cache(self):
        """Test that models are counted, and not the directories Ollama keeps them in."""
        home = self._home()
        ollama = home / ".ollama" / "models"
        library = "registry.ollama.ai/library/llama3"
        for name in (
            "blobs/sha256-1",
            "metadata/x",
            f"manifests/{library}/8b",
            f"manifests/{library}/70b",
            "manifests/hf.co/org/repo/Q4_K_M",
            # The same model in the other layout
            f"manifests-v2/{library}/8b",
        ):
            (ollama / name).parent.mkdir(parents=True, exist_ok=True)
            (ollama / name).touch()
        mlx = home / ".cache" / "mlx_models"
        self._plant(mlx / "org_model")
        self._plant(mlx / ".org_other.partial")
        (mlx / "org_empty").mkdir()

        offline = self._model_cache({"status": "offline", "running": False})
        online = self._model_cache({"status": "healthy", "running": True, "models": 7})

        self.assertEqual(
            (offline["mlx_models"], offline["ollama_models"], offline["total_models"]), (1, 3, 4)
        )
        self.assertEqual((online["ollama_models"], online["total_models"]), (7, 8))

    def _model_cache(self, server):
        """Run the check with this answer from the check of the Ollama server."""
        with patch.object(self.monitor, "check_ollama_server", AsyncMock(return_value=server)):
            return asyncio.run(self.monitor.check_model_cache())

    def test_model_checks_use_the_configured_directory(self):
        """Test that both cache checks look in the configured models_dir."""
        models_dir = self._home() / "elsewhere"
        self._plant(models_dir / "org_model", 1024)
        # A download in progress is not a model yet
        (models_dir / ".org_other.partial").mkdir()

        self.monitor.configure({"providers": {"mlx": {"models_dir": str(models_dir)}}})
        cache = self._model_cache({"running": False})
        disk = asyncio.run(self.monitor.check_disk_space())

        self.assertEqual(cache["mlx_models"], 1)
        self.assertAlmostEqual(disk["model_cache_gb"], 1024 / 1024**3)

    def test_run_health_checks_all(self):
        """Test running all health checks."""

        # Mock all check methods
        async def mock_check():
            return {"status": "healthy", "timestamp": time.time()}

        for check_name in self.monitor.checks:
            self.monitor.checks[check_name] = mock_check

        results = asyncio.run(self.monitor.run_health_checks())

        self.assertEqual(len(results), len(self.monitor.checks))
        for result in results.values():
            self.assertEqual(result["status"], "healthy")

    def test_run_health_checks_specific(self):
        """Test running specific health checks."""

        # Mock check methods
        async def mock_check():
            return {"status": "healthy", "timestamp": time.time()}

        for check_name in self.monitor.checks:
            self.monitor.checks[check_name] = mock_check

        results = asyncio.run(self.monitor.run_health_checks(["system", "api_keys"]))

        self.assertEqual(len(results), 2)
        self.assertIn("system", results)
        self.assertIn("api_keys", results)

    def test_get_summary_healthy(self):
        """Test getting summary when all healthy."""
        self.monitor.status = {
            "system": {"status": "healthy"},
            "api_keys": {"status": "healthy"},
            "network": {"status": "healthy"},
        }
        self.monitor.last_check = {
            "system": time.time(),
            "api_keys": time.time(),
            "network": time.time(),
        }

        summary = self.monitor.get_summary()

        self.assertEqual(summary["overall_status"], "healthy")
        self.assertEqual(summary["checks_run"], 3)
        self.assertEqual(len(summary["issues"]), 0)

    def test_get_summary_with_issues(self):
        """Test getting summary with issues."""
        self.monitor.status = {
            "system": {"status": "warning", "message": "High CPU"},
            "api_keys": {"status": "critical", "message": "No keys"},
            "network": {"status": "error", "message": "No connection"},
        }
        self.monitor.last_check = {
            "system": time.time(),
            "api_keys": time.time(),
            "network": time.time(),
        }

        summary = self.monitor.get_summary()

        self.assertEqual(summary["overall_status"], "critical")
        self.assertEqual(summary["checks_run"], 3)
        self.assertEqual(
            summary["issues"],
            ["system: High CPU", "api_keys: No keys", "network: No connection"],
        )

    def test_get_summary_takes_the_worst_status(self):
        """Test the overall level and the issues, whatever the order of the checks."""
        for statuses, overall, issues in (
            (("critical", "warning"), "critical", 2),
            (("warning", "critical"), "critical", 2),
            (("degraded", "warning"), "warning", 2),
            (("healthy", "degraded"), "degraded", 1),
            (("healthy", "timeout"), "degraded", 1),
            (("healthy", "offline"), "healthy", 0),
        ):
            with self.subTest(statuses=statuses):
                self.monitor.status = {
                    f"check{i}": {"status": status} for i, status in enumerate(statuses)
                }
                summary = self.monitor.get_summary()
                self.assertEqual(summary["overall_status"], overall)
                self.assertEqual(len(summary["issues"]), issues)

    def test_get_summary_empty(self):
        """Test getting summary with no checks run."""
        summary = self.monitor.get_summary()

        self.assertEqual(summary["overall_status"], "healthy")
        self.assertEqual(summary["checks_run"], 0)
        self.assertEqual(len(summary["issues"]), 0)
        self.assertIsNone(summary["last_update"])


if __name__ == "__main__":
    unittest.main()
