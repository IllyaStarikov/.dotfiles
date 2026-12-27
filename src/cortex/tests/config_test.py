"""
Tests for config.py module.
"""

import logging
import os
import tempfile
import unittest
from dataclasses import asdict
from pathlib import Path
from unittest.mock import patch

import click
import yaml
from cortex.cli import _log_download_stats, _record_server
from cortex.config import Config, ConfigDefaults, StateDir

SHIPPED_CONFIG = Path(__file__).resolve().parents[3] / "config" / "cortex" / "config.yaml"


class TestConfigDefaults(unittest.TestCase):
    """Test ConfigDefaults dataclass."""

    def test_defaults_initialization(self):
        """Test that defaults are properly initialized."""
        defaults = ConfigDefaults()

        # Check providers
        self.assertIn("mlx", defaults.providers)
        self.assertIn("ollama", defaults.providers)
        self.assertIn("claude", defaults.providers)
        self.assertIn("openai", defaults.providers)
        self.assertIn("gemini", defaults.providers)

        # Check MLX is enabled by default
        self.assertTrue(defaults.providers["mlx"]["enabled"])
        self.assertEqual(defaults.providers["mlx"]["port"], 8080)

    def test_shipped_file_has_only_known_settings(self):
        """Test that config.yaml offers no setting that nothing reads."""
        read = {name: {"enabled"} for name in ("mlx", "ollama", "claude", "openai", "gemini")}
        read["mlx"] |= {"models_dir", "port"}
        read["ollama"] |= {"port"}

        for settings in (yaml.safe_load(SHIPPED_CONFIG.read_text()), asdict(ConfigDefaults())):
            self.assertEqual(set(settings), {"providers", "current_model"})
            named = {name: set(values) for name, values in settings["providers"].items()}
            self.assertEqual(named, read)


class TestConfig(unittest.TestCase):
    """Test Config class."""

    KEYS = ("ANTHROPIC_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY")

    @classmethod
    def setUpClass(cls):
        """Remember the API keys of the environment, which loading a file can add to."""
        cls.keys_before = [os.environ.get(key) for key in cls.KEYS]

    @classmethod
    def tearDownClass(cls):
        """Check that the tests that follow get no other keys, without printing any."""
        if [os.environ.get(key) for key in cls.KEYS] != cls.keys_before:
            raise AssertionError("the API keys in the environment have changed")

    def setUp(self):
        """Set up test fixtures."""
        self.temp_dir = tempfile.mkdtemp()
        self.config_dir = Path(self.temp_dir) / "config"
        self.private_dir = Path(self.temp_dir) / "private"
        self.config_dir.mkdir(parents=True)
        self.private_dir.mkdir(parents=True)
        self.state_dir = Path(self.temp_dir) / "state" / "cortex"

        # Nothing else: loading keys adds to the environment, and must not see real ones
        env = {"XDG_STATE_HOME": str(self.state_dir.parent), "HOME": self.temp_dir}
        env_patcher = patch.dict(os.environ, env, clear=True)
        env_patcher.start()
        self.addCleanup(env_patcher.stop)

    def tearDown(self):
        """Clean up test fixtures."""
        import shutil

        shutil.rmtree(self.temp_dir)

    def test_config_initialization(self):
        """Test Config initialization."""
        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                config = Config()

                self.assertEqual(config.config_dir, self.config_dir)
                self.assertEqual(config.config_file, self.config_dir / "config.yaml")
                self.assertIsInstance(config.data, dict)
                # Defaults are merged in
                self.assertEqual(config.data["providers"], ConfigDefaults().providers)

    def test_load_config_from_file(self):
        """Test loading configuration from existing file."""
        # Create a config file
        config_data = {
            "version": "0.2.0",
            "mode": "online",
            "current_model": {"id": "test-model", "provider": "test"},
        }

        config_file = self.config_dir / "config.yaml"
        with open(config_file, "w") as f:
            yaml.dump(config_data, f)

        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                config = Config()

                self.assertEqual(config.data["version"], "0.2.0")
                self.assertEqual(config.data["mode"], "online")
                self.assertEqual(config.data["current_model"]["id"], "test-model")

    def test_load_api_keys_from_yaml(self):
        """Test loading API keys from YAML file."""
        # Create API keys file
        api_keys = {
            "anthropic": "test-anthropic-key",
            "openai": "test-openai-key",
            "gemini": "test-gemini-key",
        }

        api_keys_file = self.private_dir / "api_keys.yaml"
        with open(api_keys_file, "w") as f:
            yaml.dump(api_keys, f)

        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                Config()  # Config initialization sets environment variables

                # Check environment variables were set
                self.assertEqual(os.environ.get("ANTHROPIC_API_KEY"), "test-anthropic-key")
                self.assertEqual(os.environ.get("OPENAI_API_KEY"), "test-openai-key")
                self.assertEqual(os.environ.get("GEMINI_API_KEY"), "test-gemini-key")

    def test_load_api_keys_from_env_file(self):
        """Test loading API keys from .env file."""
        # Create .env file
        env_content = """
ANTHROPIC_API_KEY=env-anthropic-key
OPENAI_API_KEY=env-openai-key
GEMINI_API_KEY=env-gemini-key
# Comment line
INVALID_LINE
KEY_WITHOUT_VALUE=
"""

        env_file = self.private_dir / ".env"
        with open(env_file, "w") as f:
            f.write(env_content)

        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                Config()  # Config initialization sets environment variables

                # Check environment variables were set
                self.assertEqual(os.environ.get("ANTHROPIC_API_KEY"), "env-anthropic-key")
                self.assertEqual(os.environ.get("OPENAI_API_KEY"), "env-openai-key")
                self.assertEqual(os.environ.get("GEMINI_API_KEY"), "env-gemini-key")

    def _write_private(self, name, text):
        """Write a file into the private directory."""
        path = self.private_dir / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def test_api_key_formats(self):
        """Test the spellings of names and values that key files use."""
        openai = {"OPENAI_API_KEY": "abc"}
        cases = (
            (".env", "export OPENAI_API_KEY=abc", openai),
            (".env", "OPENAI_API_KEY = abc ", openai),
            (".env", "OPENAI_API_KEY=abc # note", openai),
            (".env", "OPENAI_API_KEY='abc' # note", openai),
            (".env", 'OPENAI_API_KEY="a # b"', {"OPENAI_API_KEY": "a # b"}),
            (".env", "OPENAI_API_KEY=a#b", {"OPENAI_API_KEY": "a#b"}),
            (".env", "GOOGLE_API_KEY=abc", {"GEMINI_API_KEY": "abc"}),
            (".env", "UNRELATED=abc", {}),
            ("api_keys.yaml", "OPENAI_API_KEY: abc", openai),
            (
                "api_keys.yaml",
                "claude: abc\ngoogle: def\ngithub: ghi",
                {"ANTHROPIC_API_KEY": "abc", "GEMINI_API_KEY": "def"},
            ),
            ("config/api-keys.local.yaml", "api_keys:\n  openai: abc", openai),
            ("config/api_keys.local.yaml", "api_keys:\n  openai: abc", openai),
            # What the template holds: a reference to the variable, not a key
            ("config/api_keys.local.yaml", "api_keys:\n  openai: ${OPENAI_API_KEY}", {}),
            # The template itself is never read
            ("config/api-keys.yaml", "api_keys:\n  openai: abc", {}),
        )
        for name, text, expected in cases:
            with self.subTest(name=name, text=text), patch.dict(os.environ):
                before = set(os.environ)
                self._write_private(name, text)
                self._config()
                loaded = {key: os.environ[key] for key in set(os.environ) - before}
                self.assertEqual(loaded, expected)
                (self.private_dir / name).unlink()

    def test_exported_api_key_wins(self):
        """Test that a key in the shell is used, under any name the provider reads."""
        self._write_private("api_keys.yaml", "openai: old\ngemini: old\nclaude: from-file")
        os.environ.update(OPENAI_API_KEY="fresh", GOOGLE_API_KEY="fresh")

        self._config()

        self.assertEqual(os.environ["OPENAI_API_KEY"], "fresh")
        self.assertNotIn("GEMINI_API_KEY", os.environ)
        self.assertEqual(os.environ["ANTHROPIC_API_KEY"], "from-file")

    def test_missing_keys_are_only_a_debug_message(self):
        """Test that a machine without the private clone, or without keys in it, sees nothing."""
        self.private_dir.rmdir()
        for clone in ("missing", "without keys"):
            with self.subTest(clone=clone):
                if clone == "without keys":
                    self.private_dir.mkdir()
                with self.assertLogs("cortex", "DEBUG") as logs:
                    self._config()
                about_keys = [r for r in logs.records if str(self.private_dir) in r.getMessage()]
                self.assertEqual([r.levelname for r in about_keys], ["DEBUG"])
                self.assertEqual([r for r in logs.records if r.levelno >= logging.WARNING], [])

    def test_unreadable_key_file_is_a_warning(self):
        """Test that the file is named, its text is not shown and the next one is read."""
        self._write_private("config/api_keys.local.yaml", "openai: [SECRET")
        self._write_private("api_keys.yaml", "openai: abc")

        with self.assertLogs("cortex", "WARNING") as logs:
            self._config()

        self.assertEqual(len(logs.output), 1)
        self.assertIn("api_keys.local.yaml", logs.output[0])
        self.assertNotIn("SECRET", logs.output[0])
        self.assertEqual(os.environ["OPENAI_API_KEY"], "abc")

    def test_broken_config_file_is_an_error(self):
        """Test that settings in a file with a mistake are neither ignored nor lost."""
        config_file = self.config_dir / "config.yaml"
        for text, reason in (
            ("mode: online\nproviders: {mlx: [}", "config.yaml:2:"),
            ("mode: \x00", "config.yaml"),
            ("- a\n- b", "expected a mapping"),
            ("[]", "expected a mapping"),
        ):
            with self.subTest(text=text):
                config_file.write_text(text)
                with self.assertRaises(click.ClickException) as caught:
                    self._config()
                self.assertIn(reason, caught.exception.message)
                self.assertNotIn("\n", caught.exception.message)
                self.assertEqual(config_file.read_text(), text)

    def test_empty_values_keep_the_defaults(self):
        """Test a file, a section and a setting without a value."""
        config_file = self.config_dir / "config.yaml"
        for text in ("", "providers:\n", "providers:\n  mlx:\n"):
            with self.subTest(text=text):
                config_file.write_text(text)
                config = self._config()
                self.assertEqual(config.data["providers"], ConfigDefaults().providers)
                config.update_current_model({"id": "m", "provider": "mlx"})

        config_file.write_text("mode:\n")
        self.assertIsNone(self._config().data["mode"])

    def test_update_current_model(self):
        """Test updating current model configuration."""
        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                config = Config()

                model_info = {"id": "gpt-4", "name": "GPT-4", "provider": "openai", "online": True}

                config.update_current_model(model_info)

                self.assertEqual(config.data["current_model"]["id"], "gpt-4")
                self.assertEqual(config.data["current_model"]["provider"], "openai")

                # Check that env file was created, outside the config directory
                self.assertEqual(config.env_file, self.state_dir / "cortex.env")
                self.assertTrue(config.env_file.exists())
                self.assertEqual(list(self.config_dir.iterdir()), [])

    def _config(self, *args):
        """Build a Config on the temporary directories."""
        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                return Config(*args)

    def test_save_writes_only_runtime_keys(self):
        """Test that save() stores runtime keys in the state file and nothing else."""
        config = self._config()
        config.data["mode"] = "online"
        config.data["server_status"] = {"mlx": {"port": 1}}
        config.save("server_status")

        saved = yaml.safe_load((self.state_dir / "state.yaml").read_text())
        self.assertEqual(saved, {"server_status": {"mlx": {"port": 1}}})
        self.assertEqual(self._config().data["server_status"], {"mlx": {"port": 1}})
        self.assertFalse((self.config_dir / "config.yaml").exists())

    def test_saved_model_replaces_the_configured_one(self):
        """Test that no field of the configured model leaks into the selected one."""
        config_file = self.config_dir / "config.yaml"
        config_file.write_text("current_model: {id: old, provider: mlx, capability: chat}")

        self._config().update_current_model({"id": "new", "provider": "ollama"})

        self.assertEqual(self._config().data["current_model"], {"id": "new", "provider": "ollama"})

    def test_unselected_model_follows_the_config_file(self):
        """Test that saving other state does not pin the configured model."""
        config_file = self.config_dir / "config.yaml"
        config_file.write_text("current_model: {id: first}")
        config = self._config()
        config.data["download_stats"] = [{"model_id": "x"}]
        config.save("download_stats")

        config_file.write_text("current_model: {id: second}")

        self.assertEqual(self._config().data["current_model"]["id"], "second")

    def test_download_keeps_what_was_saved_while_it_ran(self):
        """Test that a download, which can take hours, does not write back old values."""
        first, second = self._config(), self._config()
        for selected in ("one", "two"):
            with self.subTest(selected=selected):
                # The second time, both downloads have read an earlier selection
                self._config().update_current_model({"id": selected, "provider": "ollama"})
                for download in (first, second):
                    _log_download_stats(download, f"during-{selected}", "mlx", 1.0, True)

                saved = self._config().data
                self.assertEqual(saved["current_model"]["id"], selected)
                self.assertEqual(
                    [record["model_id"] for record in saved["download_stats"]][-2:],
                    [f"during-{selected}"] * 2,
                )
                first, second = self._config(), self._config()
        self.assertEqual(len(saved["download_stats"]), 4)

    def test_servers_started_at_the_same_time_are_both_recorded(self):
        """Test that a start and a stop keep what another cortex saved about its server."""
        first, second = self._config(), self._config()

        _record_server(second, "ollama", {"port": 1})
        _record_server(first, "mlx", {"port": 2})
        saved = self._config().data["server_status"]
        self.assertEqual(saved, {"ollama": {"port": 1}, "mlx": {"port": 2}})

        _record_server(second, "ollama", None)
        self.assertEqual(self._config().data["server_status"], {"mlx": {"port": 2}})

    def test_broken_state_file_is_ignored(self):
        """Test that an unreadable state file does not stop cortex."""
        self.state_dir.mkdir(parents=True)
        (self.state_dir / "state.yaml").write_text("current_model: [")

        with self.assertLogs("cortex.config", "ERROR"):
            self.assertEqual(self._config().data["current_model"], {})

    def test_config_path_can_be_a_file(self):
        """Test that a file is read as the config and state is kept beside it."""
        custom = Path(self.temp_dir) / "custom"
        custom.mkdir()
        (custom / "c.yaml").write_text("mode: online")

        config = self._config(custom / "c.yaml")

        self.assertEqual(config.data["mode"], "online")
        self.assertEqual(config.state.root, custom)

    def test_config_path_can_be_a_directory(self):
        """Test that a directory is searched for config.yaml."""
        custom = Path(self.temp_dir) / "custom"
        custom.mkdir()
        (custom / "config.yaml").write_text("mode: online")

        self.assertEqual(self._config(custom).data["mode"], "online")

    def test_missing_config_file_is_an_error(self):
        """Test that a missing file is not turned into a directory."""
        missing = Path(self.temp_dir) / "missing.yaml"

        with self.assertRaises(FileNotFoundError):
            self._config(missing)
        self.assertFalse(missing.exists())

    def test_repo_config_given_explicitly_keeps_state_outside(self):
        """Test that naming the default config does not put state beside it."""
        (self.config_dir / "config.yaml").write_text("mode: online")

        config = self._config(self.config_dir / "config.yaml")

        self.assertEqual(config.state.root, self.state_dir)

    def test_state_root_without_xdg(self):
        """Test the fallback for an unset or relative XDG_STATE_HOME."""
        with patch.dict(os.environ, {"HOME": self.temp_dir}):
            for value in ("", "relative"):
                os.environ["XDG_STATE_HOME"] = value
                self.assertEqual(
                    StateDir().root, Path(self.temp_dir) / ".local" / "state" / "cortex"
                )

    def test_merge_configs(self):
        """Test configuration merging."""
        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                config = Config()

                base = {"a": 1, "b": {"c": 2, "d": 3}}
                override = {"b": {"c": 4, "e": 5}, "f": 6}

                result = config._merge_configs(base, override)

                self.assertEqual(result["a"], 1)
                self.assertEqual(result["b"]["c"], 4)  # Overridden
                self.assertEqual(result["b"]["d"], 3)  # Preserved
                self.assertEqual(result["b"]["e"], 5)  # Added
                self.assertEqual(result["f"], 6)  # Added

    def test_env_file_generation_for_mlx(self):
        """Test environment file generation for MLX provider."""
        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                config = Config()

                model_info = {"id": "mlx-community/test-model", "provider": "mlx"}

                config.update_current_model(model_info)

                # Read the env file
                with open(config.env_file, "r") as f:
                    env_content = f.read()

                self.assertIn('CORTEX_PROVIDER="mlx"', env_content)
                self.assertIn('CORTEX_MODEL="mlx-community/test-model"', env_content)
                self.assertIn('AVANTE_PROVIDER="openai"', env_content)
                self.assertIn("AVANTE_OPENAI_ENDPOINT=", env_content)

    def test_env_file_generation_for_claude(self):
        """Test environment file generation for Claude provider."""
        with patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir):
            with patch.object(Config, "DEFAULT_PRIVATE_DIR", self.private_dir):
                config = Config()

                model_info = {"id": "claude-3-opus", "provider": "claude"}

                config.update_current_model(model_info)

                # Read the env file
                with open(config.env_file, "r") as f:
                    env_content = f.read()

                self.assertIn('CORTEX_PROVIDER="claude"', env_content)
                self.assertIn('CORTEX_MODEL="claude-3-opus"', env_content)
                self.assertIn('AVANTE_PROVIDER="claude"', env_content)


if __name__ == "__main__":
    unittest.main()
