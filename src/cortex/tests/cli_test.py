"""
Tests for cli.py module.
"""

import csv
import glob
import json
import os
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

from click.testing import CliRunner
from cortex.cli import cli
from cortex.providers import ModelCapability, ProviderRegistry, infer_provider

import cortex
from cortex import cli as cli_module
from tests.fakes import FakeProvider, make_model, make_system_info, temporary_cwd


class CLITestBase(unittest.TestCase):
    """Shared fixture: patched config, fake registry, fake system detection."""

    def setUp(self):
        """Set up test fixtures."""
        self.runner = CliRunner()

        self.mock_config = MagicMock()
        self.mock_config.data = {
            "providers": {
                "mlx": {"enabled": True, "port": 8080},
                "ollama": {"enabled": True, "port": 11434},
            },
            "current_model": {},
        }
        self.mock_config.reload.side_effect = self.mock_config.data.get
        # Empty, so that no server is found
        self.mock_config.state.pid_file.return_value = Path(os.devnull)

        config_patcher = patch("cortex.cli.Config", return_value=self.mock_config)
        config_patcher.start()
        self.addCleanup(config_patcher.stop)

        # Registry backed by offline fake providers
        self.mlx_provider = FakeProvider(
            "mlx",
            [
                make_model("mlx-chat", "mlx"),
                make_model(
                    "mlx-coder",
                    "mlx",
                    capabilities=[ModelCapability.CHAT, ModelCapability.CODE],
                    ram_gb=8.0,
                ),
            ],
        )
        self.ollama_provider = FakeProvider(
            "ollama", [make_model("tiny-llama:latest", "ollama", ram_gb=3.0)]
        )
        self.registry = ProviderRegistry()
        self.registry.register(self.mlx_provider)
        self.registry.register(self.ollama_provider)
        # The CLI group callback initializes providers; keep it a no-op here so no
        # real provider classes (and their network clients) are ever constructed.
        self.registry.initialize_providers = AsyncMock()

        registry_patcher = patch("cortex.cli.registry", self.registry)
        registry_patcher.start()
        self.addCleanup(registry_patcher.stop)

        # System detection must not shell out during tests
        detector_patcher = patch(
            "cortex.system_utils.SystemDetector.detect_system", return_value=make_system_info()
        )
        detector_patcher.start()
        self.addCleanup(detector_patcher.stop)


class TestCLIGroup(CLITestBase):
    """Test the top-level CLI group."""

    def test_cli_help(self):
        """Test main CLI group help output."""
        result = self.runner.invoke(cli, ["--help"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("Cortex - Unified AI Model Management", result.output)

    def test_every_command_has_help(self):
        """Test that each command describes itself."""
        for name, command in cli.commands.items():
            with self.subTest(command=name):
                result = self.runner.invoke(cli, [name, "--help"])
                self.assertEqual(result.exit_code, 0)
                self.assertIn(f"{name} [OPTIONS]", result.output)
                self.assertTrue(command.get_short_help_str())

    def test_cli_version(self):
        """Test CLI version display."""
        result = self.runner.invoke(cli, ["--version"])

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertEqual(result.output, f"cortex, version {cortex.__version__}\n")


class TestListCommand(CLITestBase):
    """Test the list command."""

    def test_list_default(self):
        """Test list command with default parameters."""
        result = self.runner.invoke(cli, ["list"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("mlx-chat", result.output)
        self.assertIn("mlx-coder", result.output)
        self.assertIn("tiny-llama:latest", result.output)
        # Providers are rendered as grouped section headers
        self.assertIn("MLX", result.output)
        self.assertIn("OLLAMA", result.output)

    def test_list_provider_filter(self):
        """Test list command with provider filter."""
        result = self.runner.invoke(cli, ["list", "--provider", "ollama"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("tiny-llama:latest", result.output)
        self.assertNotIn("mlx-chat", result.output)
        self.assertNotIn("mlx-coder", result.output)
        # Only the provider asked for is queried
        self.assertEqual((self.ollama_provider.fetch_calls, self.mlx_provider.fetch_calls), (1, 0))

    def test_list_provider_filter_accepts_alias(self):
        """Test that an alias selects the provider it stands for."""
        self.registry.register(FakeProvider("claude", [make_model("claude-x", "claude")]))

        result = self.runner.invoke(cli, ["list", "--provider", "anthropic"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("claude-x", result.output)

    def test_list_says_which_key_is_missing(self):
        """Test the hint for a provider that lists nothing without a key."""
        provider = FakeProvider("openai", [])
        provider.missing_key_hint = lambda: "Set SOME_KEY"
        self.registry.register(provider)

        self.assertIn("Set SOME_KEY", self.runner.invoke(cli, ["list"]).output)
        self.assertNotIn("Set SOME_KEY", self.runner.invoke(cli, ["list", "-p", "mlx"]).output)

    def test_list_capability_filter(self):
        """Test list command with capability filter."""
        result = self.runner.invoke(cli, ["list", "--capability", "code"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("mlx-coder", result.output)
        self.assertNotIn("mlx-chat", result.output)
        self.assertNotIn("tiny-llama:latest", result.output)

    def test_list_max_ram_filter(self):
        """Test list command with a RAM budget filter."""
        result = self.runner.invoke(cli, ["list", "--max-ram", "4.0"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("mlx-chat", result.output)  # 2.0 GB
        self.assertIn("tiny-llama:latest", result.output)  # 3.0 GB
        self.assertNotIn("mlx-coder", result.output)  # 8.0 GB

    def test_list_summary(self):
        """Test list command summary mode."""
        result = self.runner.invoke(cli, ["list", "--summary"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("AI Models by Provider", result.output)
        self.assertIn("TOTAL", result.output)

    def test_list_detailed(self):
        """Test list command detailed mode."""
        result = self.runner.invoke(cli, ["list", "--detailed"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("mlx-chat", result.output)
        self.assertIn("Open Source", result.output)

    def test_list_export_json(self):
        """Test list command JSON export writes a parseable file."""
        with temporary_cwd():
            result = self.runner.invoke(cli, ["list", "--export", "json"])

            self.assertEqual(result.exit_code, 0)
            exported = glob.glob("cortex_models_*.json")
            self.assertEqual(len(exported), 1)

            with open(exported[0]) as f:
                data = json.load(f)

            self.assertEqual(len(data), 3)
            ids = {entry["id"] for entry in data}
            self.assertIn("mlx-chat", ids)
            self.assertIn("tiny-llama:latest", ids)

    def test_list_export_csv(self):
        """Test that the CSV export has a header and one row for each model."""
        with temporary_cwd():
            result = self.runner.invoke(cli, ["list", "--export", "csv"])

            self.assertEqual(result.exit_code, 0, result.output)
            (exported,) = glob.glob("cortex_models_*.csv")
            with open(exported, newline="") as f:
                rows = {row["Model ID"]: row for row in csv.DictReader(f)}

        self.assertEqual(set(rows), {"mlx-chat", "mlx-coder", "tiny-llama:latest"})
        self.assertEqual(rows["mlx-coder"]["Provider"], "mlx")
        self.assertEqual(rows["mlx-coder"]["RAM (GB)"], "8.0")
        self.assertEqual(rows["mlx-coder"]["Capabilities"], "chat, code")

    def test_list_category_filter(self):
        """Test that -c separates cloud models from local ones."""
        cloud = FakeProvider("claude", [make_model("claude-x", "claude", ram_gb=0, online=True)])
        self.registry.register(cloud)

        for category, shown, hidden in (
            ("online", "claude-x", "mlx-chat"),
            ("offline", "mlx-chat", "claude-x"),
            ("open_source", "mlx-chat", "claude-x"),
        ):
            with self.subTest(category=category):
                result = self.runner.invoke(cli, ["list", "-c", category])
                self.assertEqual(result.exit_code, 0, result.output)
                self.assertIn(shown, result.output)
                self.assertNotIn(hidden, result.output)

    def test_list_recommended(self):
        """Test that -r leaves out a model that does not fit in the free memory."""
        self.mlx_provider._models.append(make_model("mlx-huge", "mlx", ram_gb=60.0))
        self.assertIn("mlx-huge", self.runner.invoke(cli, ["list"]).output)

        result = self.runner.invoke(cli, ["list", "-r"])

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("mlx-chat", result.output)
        self.assertNotIn("mlx-huge", result.output)


class TestModelCommand(CLITestBase):
    """Test the model command."""

    def test_model_show_no_current(self):
        """Test model command when no model is configured."""
        result = self.runner.invoke(cli, ["model"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("No model currently configured", result.output)

    def test_model_show_current(self):
        """Test model command showing the current model."""
        self.mock_config.data["current_model"] = {
            "id": "tiny-llama:latest",
            "name": "Tiny Llama",
            "provider": "ollama",
        }

        result = self.runner.invoke(cli, ["model"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("Current Model Configuration", result.output)
        self.assertIn("tiny-llama:latest", result.output)
        self.assertIn("ollama", result.output)

    def test_model_env_output(self):
        """Test model --env emits shell export lines."""
        self.mock_config.data["current_model"] = {"id": "mlx-chat", "provider": "mlx"}

        result = self.runner.invoke(cli, ["model", "--env"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn('export CORTEX_PROVIDER="mlx"', result.output)
        self.assertIn('export CORTEX_MODEL="mlx-chat"', result.output)
        self.assertIn('export CORTEX_ENDPOINT="http://localhost:8080/v1"', result.output)
        self.assertIn('export AVANTE_PROVIDER="openai"', result.output)

    def test_model_set_infers_provider(self):
        """Test setting a model infers the provider from the id."""
        result = self.runner.invoke(cli, ["model", "mlx-community/new-model"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("Model set to", result.output)
        self.mock_config.update_current_model.assert_called_once()
        model_info = self.mock_config.update_current_model.call_args[0][0]
        self.assertEqual(model_info["id"], "mlx-community/new-model")
        self.assertEqual(model_info["provider"], "mlx")

    def test_model_set_says_how_to_download_a_local_model(self):
        """Test the note about the next step, which a cloud model does not need."""
        for model_id, noted in (("org/new-model", True), ("claude-x", False)):
            with self.subTest(model_id=model_id):
                result = self.runner.invoke(cli, ["model", model_id])
                self.assertEqual(result.exit_code, 0, result.output)
                self.assertEqual("cortex download" in result.output, noted, result.output)

    def test_model_set_unknown_provider_fails(self):
        """Test setting a model with an unrecognizable id fails and sets nothing."""
        result = self.runner.invoke(cli, ["model", "somemodel"])

        self.assertEqual(result.exit_code, 1)
        self.assertIn("Could not infer provider", result.output)
        self.mock_config.update_current_model.assert_not_called()

    def test_model_set_with_validation_found(self):
        """Test setting a model with --validate when the model exists."""
        result = self.runner.invoke(cli, ["model", "mlx-chat", "--validate"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("Model set to", result.output)
        self.mock_config.update_current_model.assert_called_once()
        model_info = self.mock_config.update_current_model.call_args[0][0]
        self.assertEqual(model_info["id"], "mlx-chat")
        self.assertEqual(model_info["provider"], "mlx")
        self.assertIn("chat", model_info["capabilities"])

    def test_model_validation_queries_only_the_hinted_provider(self):
        """Test --validate with a provider hint."""
        result = self.runner.invoke(cli, ["model", "mlx-chat", "--validate", "-p", "ollama"])

        self.assertIn("not found", result.output)
        self.assertEqual((self.ollama_provider.fetch_calls, self.mlx_provider.fetch_calls), (1, 0))

    def test_model_set_with_validation_not_found(self):
        """Test setting a model with --validate when the model is missing."""
        result = self.runner.invoke(cli, ["model", "no-such-model", "--validate"])

        self.assertEqual(result.exit_code, 1)
        self.assertIn("not found", result.output)
        self.mock_config.update_current_model.assert_not_called()

    def test_model_set_local_model_named_like_a_cloud_one(self):
        """Test that gpt in the id of an Ollama model does not make it an OpenAI one."""
        self.runner.invoke(cli, ["model", "gpt-oss:20b"])

        model_info = self.mock_config.update_current_model.call_args[0][0]
        self.assertEqual((model_info["provider"], model_info["online"]), ("ollama", False))

    def test_model_set_provider_alias(self):
        """Test that an alias given with -p is saved under the registry name."""
        self.runner.invoke(cli, ["model", "claude-x", "-p", "anthropic"])

        model_info = self.mock_config.update_current_model.call_args[0][0]
        self.assertEqual((model_info["provider"], model_info["online"]), ("claude", True))

    def test_recommend_shows_the_score_without_a_scale(self):
        """Test that a score, which bonuses can take above 100, is not printed as a share."""
        self.mlx_provider._models[0].downloads = 20000
        with patch("cortex.providers.BaseProvider.calculate_model_score", return_value=90):
            result = self.runner.invoke(cli, ["model", "--recommend"])

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertRegex(result.output, r"Fitness Score: 1\d\d\.\d\s")
        self.assertNotIn("/100", result.output)


class TestInferProvider(unittest.TestCase):
    """Test guessing the provider from a model id."""

    def test_infer_provider(self):
        """Test the ids each provider uses."""
        for model_id, expected in {
            "mlx-community/gpt-oss-20b": "mlx",
            "mlx-community/claude-distill": "mlx",
            "org/name": "mlx",
            "mlx_model": "mlx",
            "gpt-oss:20b": "ollama",
            "hf.co/org/repo:Q4_K_M": "ollama",
            "user/model:tag": "ollama",
            "claude-opus": "claude",
            "Claude-Opus": "claude",
            "gpt-4o": "openai",
            "chatgpt-4o-latest": "openai",
            "o3-mini": "openai",
            "ft:gpt-4o:org::id": "openai",
            "gemini-pro": "gemini",
            "gpt-oss": None,
            "llama3.2": None,
            "my-gpt-4": None,
            "olmo2": None,
        }.items():
            with self.subTest(model_id=model_id):
                self.assertEqual(infer_provider(model_id), expected)


class TestDownloadCommand(CLITestBase):
    """Test the download command."""

    def test_download_infers_provider(self):
        """Test that the id alone decides, whatever the current model is, as in start and chat."""
        for current in ("mlx", "ollama", "claude"):
            with self.subTest(current=current):
                self.mock_config.data["current_model"] = {"id": "x", "provider": current}
                self.mlx_provider.download_calls = []
                self.ollama_provider.download_calls = []

                for model_id in ("org/repo", "hf.co/org/repo:Q4", "llama3.2"):
                    self.runner.invoke(cli, ["download", "--model", model_id])

                self.assertEqual(self.mlx_provider.download_calls, ["org/repo"])
                self.assertEqual(
                    self.ollama_provider.download_calls, ["hf.co/org/repo:Q4", "llama3.2"]
                )

    def test_download_names_the_command_that_selects_the_model(self):
        """Test that the command shown after a download works for every id."""
        for model_id, provider in (("org/repo", "mlx"), ("x:1", "ollama"), ("llama3.2", "ollama")):
            with self.subTest(model_id=model_id):
                output = self.runner.invoke(cli, ["download", "-m", model_id]).output
                (command,) = (x for x in output.splitlines() if x.startswith("cortex model "))

                result = self.runner.invoke(cli, command.split()[1:])

                self.assertEqual(result.exit_code, 0, result.output)
                model_info = self.mock_config.update_current_model.call_args[0][0]
                self.assertEqual((model_info["id"], model_info["provider"]), (model_id, provider))

    def test_download_no_model_configured(self):
        """Test download with neither --model nor a configured model."""
        result = self.runner.invoke(cli, ["download"])

        self.assertEqual(result.exit_code, 1)
        self.assertIn("No model configured", result.output)

    def test_download_cloud_provider_skipped(self):
        """Test download is skipped for cloud providers."""
        self.mock_config.data["current_model"] = {"id": "claude-3-opus", "provider": "claude"}

        result = self.runner.invoke(cli, ["download"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("doesn't require downloading", result.output)

    def test_download_success(self):
        """Test downloading a model that is not yet available."""
        result = self.runner.invoke(cli, ["download", "--model", "new-model:latest"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("Successfully downloaded", result.output)
        self.assertEqual(self.ollama_provider.download_calls, ["new-model:latest"])
        # Download statistics are recorded and persisted
        self.assertEqual(len(self.mock_config.data["download_stats"]), 1)
        self.assertTrue(self.mock_config.data["download_stats"][0]["success"])
        self.mock_config.save.assert_called()

    def test_download_force_skips_availability_check(self):
        """Test --force downloads even when the model is already available."""
        result = self.runner.invoke(cli, ["download", "--model", "tiny-llama:latest", "--force"])

        self.assertEqual(result.exit_code, 0)
        self.assertIn("Successfully downloaded", result.output)
        self.assertEqual(self.ollama_provider.download_calls, ["tiny-llama:latest"])

    def test_download_failure(self):
        """Test download failure is reported."""
        self.ollama_provider.download_result = False

        result = self.runner.invoke(cli, ["download", "--model", "new-model:latest"])

        self.assertEqual(result.exit_code, 1)
        self.assertIn("Failed to download", result.output)
        self.assertEqual(len(self.mock_config.data["download_stats"]), 1)
        self.assertFalse(self.mock_config.data["download_stats"][0]["success"])

    def test_download_failed_validation(self):
        """Test that a download that --validate does not find is recorded, and is a failure."""
        result = self.runner.invoke(cli, ["download", "--model", "new-model:latest", "-v"])

        self.assertEqual(result.exit_code, 1)
        self.assertIn("validation failed", result.output)
        self.assertEqual(len(self.mock_config.data["download_stats"]), 1)
        self.mock_config.save.assert_called()

    def test_download_with_an_unusable_configuration(self):
        """Test a model without an id, and a provider that is not enabled."""
        for current, message in (
            ({"provider": "mlx"}, "Invalid model configuration"),
            ({"provider": "ollama", "id": "x:1"}, "Provider 'ollama' not found"),
        ):
            self.registry._providers.pop("ollama", None)
            self.mock_config.data["current_model"] = current
            result = self.runner.invoke(cli, ["download"])
            self.assertEqual(result.exit_code, 1)
            self.assertIn(message, result.output)

    def test_download_leaves_the_display_to_mlx_lm(self):
        """Test that cortex draws a progress bar only for Ollama; mlx_lm draws its own."""
        with patch("cortex.cli.Progress") as progress:
            self.runner.invoke(cli, ["download", "-m", "org/repo"])
            progress.assert_not_called()
            self.assertIsNotNone(self.mlx_provider.progress_callback)

            self.runner.invoke(cli, ["download", "-m", "org/repo", "--no-progress"])
            self.assertIsNone(self.mlx_provider.progress_callback)

            self.runner.invoke(cli, ["download", "-m", "x:1"])
            progress.assert_called_once()

    def test_download_progress_is_in_bytes(self):
        """Test that the size of the download is shown, and not its percentage as a size."""

        async def download(model_id, progress_callback):
            progress_callback(1_000_000_000, 4_000_000_000)
            return True

        self.ollama_provider.download_model = download
        with patch.object(cli_module.console, "_width", 200):
            result = self.runner.invoke(cli, ["download", "-m", "x:1"])

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("1.0/4.0 GB", result.output)
        self.assertIn(" 25%", result.output)

    def test_download_no_progress(self):
        """Test download with the progress bar disabled."""
        result = self.runner.invoke(
            cli, ["download", "--model", "new-model:latest", "--no-progress"]
        )

        self.assertEqual(result.exit_code, 0)
        self.assertIn("Successfully downloaded", result.output)


if __name__ == "__main__":
    unittest.main()
