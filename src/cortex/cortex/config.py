"""
Configuration management for Cortex.
"""

import copy
import logging
import os
import re
from dataclasses import asdict, dataclass
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional

import click
import yaml

from .providers import canonical_provider

logger = logging.getLogger(__name__)

# Variables each cloud provider reads its key from; a loaded key is exported as the first
API_KEY_VARS = {
    "claude": ("ANTHROPIC_API_KEY", "CLAUDE_API_KEY"),
    "openai": ("OPENAI_API_KEY",),
    "gemini": ("GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_AI_API_KEY"),
}


@dataclass
class ConfigDefaults:
    """Default configuration values."""

    version: str = "0.1.0"
    mode: str = "offline"

    # Provider defaults
    providers: Dict[str, Dict[str, Any]] = None

    # Preferences
    preferences: Dict[str, Any] = None

    # Current model
    current_model: Dict[str, Any] = None

    # Ensemble configuration
    ensemble: Dict[str, Any] = None

    def __post_init__(self):
        """Initialize default values."""
        if self.providers is None:
            self.providers = {
                "mlx": {"enabled": True, "models_dir": "~/.cache/mlx_models", "port": 8080},
                "ollama": {"enabled": True, "models_dir": "~/.ollama/models", "port": 11434},
                "claude": {"enabled": True, "api_key_env": "ANTHROPIC_API_KEY"},
                "openai": {"enabled": True, "api_key_env": "OPENAI_API_KEY"},
                "gemini": {"enabled": True, "api_key_env": "GEMINI_API_KEY"},
            }

        if self.preferences is None:
            self.preferences = {"auto_download": False, "verbose_default": False, "theme": "dark"}

        if self.current_model is None:
            self.current_model = {}

        if self.ensemble is None:
            self.ensemble = {"enabled": False, "models": []}


def shell_exports(model_info: Dict[str, Any], providers: Dict[str, Any]) -> List[str]:
    """Return the shell commands that export the settings for a model.

    They work in any POSIX shell. Keys of cloud providers are references, not values, and the
    user's own OPENAI_API_KEY is left alone: other tools need it.

    Args:
        model_info: The current model; empty to clear the settings.
        providers: The providers section of the configuration.
    """
    provider = canonical_provider(model_info.get("provider", ""))
    # Escaped for use between double quotes
    model_id = re.sub(r'([\\"$`])', r"\\\1", model_info.get("id", ""))

    exports = [("CORTEX_PROVIDER", provider), ("CORTEX_MODEL", model_id)]
    if not model_info:
        exports += [("CORTEX_ENDPOINT", "")]
    elif provider == "mlx":
        endpoint = f"http://localhost:{providers.get('mlx', {}).get('port', 8080)}/v1"
        exports += [
            ("CORTEX_ENDPOINT", endpoint),
            ("CORTEX_API_KEY", "mlx-local-no-key-needed"),
            ("AVANTE_PROVIDER", "openai"),
            ("AVANTE_OPENAI_MODEL", model_id),
            ("AVANTE_OPENAI_ENDPOINT", endpoint),
        ]
    elif provider == "ollama":
        endpoint = f"http://localhost:{providers.get('ollama', {}).get('port', 11434)}"
        exports += [
            ("CORTEX_ENDPOINT", endpoint),
            ("CORTEX_API_KEY", ""),
            ("AVANTE_PROVIDER", "ollama"),
            ("AVANTE_OLLAMA_MODEL", model_id),
            ("OLLAMA_HOST", endpoint),
        ]
    elif provider == "claude":
        exports += [
            ("CORTEX_ENDPOINT", "https://api.anthropic.com"),
            ("CORTEX_API_KEY", "${ANTHROPIC_API_KEY}"),
            ("AVANTE_PROVIDER", "claude"),
            ("AVANTE_CLAUDE_MODEL", model_id),
        ]
    elif provider == "openai":
        exports += [
            ("CORTEX_ENDPOINT", "https://api.openai.com"),
            ("CORTEX_API_KEY", "${OPENAI_API_KEY}"),
            ("AVANTE_PROVIDER", "openai"),
            ("AVANTE_OPENAI_MODEL", model_id),
        ]
    elif provider == "gemini":
        exports += [
            ("CORTEX_ENDPOINT", "https://generativelanguage.googleapis.com"),
            ("CORTEX_API_KEY", "${GEMINI_API_KEY}"),
            ("AVANTE_PROVIDER", "gemini"),
            ("AVANTE_GEMINI_MODEL", model_id),
        ]
    # The semicolon keeps them apart when an unquoted $(...) joins the lines
    return [f'export {name}="{value}";' for name, value in exports]


def default_state_root() -> Path:
    """Return the per-user directory for everything cortex writes at run time."""
    xdg_state = os.environ.get("XDG_STATE_HOME", "")
    # The XDG spec says to ignore relative values.
    base = Path(xdg_state) if os.path.isabs(xdg_state) else Path.home() / ".local" / "state"
    return base / "cortex"


class StateDir:
    """Locations of the files cortex writes at run time.

    They live outside the dotfiles repo, so using cortex never changes a tracked file.
    Nothing here creates a directory; writers create the parent they need.
    """

    def __init__(self, root: Optional[Path] = None):
        """Use root, or the XDG state directory when it is not given."""
        self.root = Path(root) if root else default_state_root()

    @property
    def state_file(self) -> Path:
        """Selected model, last known server and download history."""
        return self.root / "state.yaml"

    @property
    def env_file(self) -> Path:
        """Shell exports for the selected model."""
        return self.root / "cortex.env"

    @property
    def logs_dir(self) -> Path:
        """Server logs."""
        return self.root / "logs"

    def server_log(self, provider: str) -> Path:
        """Log file of a provider's server."""
        return self.logs_dir / f"{provider}_server.log"

    def pid_file(self, provider: str) -> Path:
        """PID file of a provider's server."""
        return self.root / f"{provider}_server.pid"


class Config:
    """Configuration manager for Cortex.

    config.yaml holds settings and is only ever read. The keys in RUNTIME_KEYS change while
    cortex is used; they are saved to the state directory and win over config.yaml.
    """

    # Use DOTFILES environment variable if set, otherwise fall back to default
    DOTFILES = Path(os.environ.get("DOTFILES", str(Path.home() / ".dotfiles")))
    DEFAULT_CONFIG_DIR = DOTFILES / "config" / "cortex"
    DEFAULT_PRIVATE_DIR = DOTFILES / ".dotfiles.private"

    RUNTIME_KEYS = ("current_model", "server_status", "download_stats")

    def __init__(self, config_path: Optional[Path] = None):
        """Initialize configuration.

        Args:
            config_path: A config file, or a directory that holds config.yaml. State is then
                kept beside it. Without it, the config in the dotfiles repo is used.

        Raises:
            FileNotFoundError: config_path names a YAML file that does not exist.
            click.ClickException: The config file cannot be read or is not valid.
        """
        if config_path is None:
            self.config_dir = self.DEFAULT_CONFIG_DIR
            self.config_file = self.config_dir / "config.yaml"
        elif config_path.is_file():
            self.config_dir, self.config_file = config_path.parent, config_path
        elif config_path.suffix in (".yaml", ".yml") and not config_path.is_dir():
            raise FileNotFoundError(f"config file {config_path} does not exist")
        else:
            self.config_dir, self.config_file = config_path, config_path / "config.yaml"

        # State beside the repo's own config would put runtime files among tracked ones.
        in_repo = self.config_dir.resolve() == self.DEFAULT_CONFIG_DIR.resolve()
        self.state = StateDir(None if in_repo else self.config_dir)
        self.env_file = self.state.env_file
        self.private_dir = self.DEFAULT_PRIVATE_DIR

        # Only create private dir if it doesn't exist - it's managed by the dotfiles repo
        if not self.private_dir.exists():
            logger.warning(
                f"Private directory {self.private_dir} does not exist. API keys will not be loaded."
            )

        # Load configuration, then what earlier runs saved on top of it
        self._configured = self._load_config()
        saved_state = self._load_state()
        self._saved_keys = set(saved_state)
        self.data = {**copy.deepcopy(self._configured), **saved_state}

        # Load API keys from private directory
        self._load_api_keys()

    def _load_config(self) -> Dict[str, Any]:
        """Load configuration from file or create default."""
        config = None
        if self.config_file.exists():
            try:
                # As bytes, so that a wrong encoding is a YAMLError too
                with open(self.config_file, "rb") as f:
                    config = yaml.safe_load(f)
            except yaml.MarkedYAMLError as e:
                mark = e.problem_mark or e.context_mark
                place = f":{mark.line + 1}:{mark.column + 1}" if mark else ""
                raise click.ClickException(
                    f"{self.config_file}{place}: {e.problem or e.context}"
                ) from e
            except (OSError, yaml.YAMLError) as e:
                reason = " ".join(str(e).split())
                raise click.ClickException(f"{self.config_file}: {reason}") from e
            logger.info(f"Loaded configuration from {self.config_file}")
        if config is None:
            config = {}
        elif not isinstance(config, dict):
            raise click.ClickException(
                f"{self.config_file}: expected a mapping, found a {type(config).__name__}"
            )

        # Merge with defaults
        defaults = asdict(ConfigDefaults())
        return self._merge_configs(defaults, config)

    def _load_state(self) -> Dict[str, Any]:
        """Load the runtime keys saved by earlier runs."""
        if not self.state.state_file.exists():
            return {}
        try:
            with open(self.state.state_file, "r") as f:
                state = yaml.safe_load(f) or {}
            return {key: state[key] for key in self.RUNTIME_KEYS if key in state}
        except Exception as e:
            logger.error(f"Failed to load state from {self.state.state_file}: {e}")
            return {}

    def _merge_configs(self, base: Dict, override: Dict) -> Dict:
        """Recursively merge two configuration dictionaries.

        A section without a value, which YAML reads as None, keeps its defaults.
        """
        result = base.copy()

        for key, value in override.items():
            if isinstance(result.get(key), dict) and isinstance(value, dict):
                result[key] = self._merge_configs(result[key], value)
            elif not (isinstance(result.get(key), dict) and value is None):
                result[key] = value

        return result

    def _load_api_keys(self):
        """Export the API keys from the first key file in the private directory.

        A key that the shell already exports is left alone.
        """
        # Not config/api-keys.yaml: that is a tracked template
        for name in (
            "config/api_keys.local.yaml",
            "config/api-keys.local.yaml",
            "api_keys.yaml",
            ".env",
        ):
            api_keys_file = self.private_dir / name
            if not api_keys_file.exists():
                continue
            try:
                text = api_keys_file.read_text()
                if api_keys_file.name == ".env":
                    api_keys = self._parse_env_file(text)
                else:
                    api_keys = yaml.safe_load(text) or {}
                    api_keys = api_keys.get("api_keys", api_keys) or {}
                for key, value in api_keys.items():
                    self._export_api_key(str(key), value)
                logger.info(f"Loaded API keys from {api_keys_file}")
                return
            except Exception as e:
                # The text of a parse error can quote the file
                logger.warning(f"Failed to load API keys from {api_keys_file}: {type(e).__name__}")

    @staticmethod
    def _parse_env_file(text: str) -> Dict[str, str]:
        """Return the *_API_KEY variables that a .env file sets."""
        variables = {}
        for line in text.splitlines():
            match = re.match(r"\s*(?:export\s+)?(\w+_API_KEY)\s*=\s*(.*)", line)
            if match:
                name, value = match.groups()
                quoted = re.match(r"""(["'])(.*?)\1""", value)
                # Unquoted, a # starts a comment only after a space
                value = quoted.group(2) if quoted else re.split(r"(?:^|\s)#", value)[0].strip()
                variables[name] = value
        return variables

    @staticmethod
    def _export_api_key(name: str, value: Any) -> None:
        """Export a key, given the name of its provider or of its variable."""
        name = re.sub(r"_api_key$", "", name.lower())
        variables = API_KEY_VARS.get(canonical_provider("google" if name == "google_ai" else name))
        # ${NAME} is how the template refers to a variable of the shell
        if not variables or not isinstance(value, str) or not value or value.startswith("$"):
            return
        if not any(variable in os.environ for variable in variables):
            os.environ[variables[0]] = value

    def save(self):
        """Save the runtime keys to the state file; config.yaml is never written.

        A key that still has its configured value is left out, so that a later edit of
        config.yaml takes effect.
        """
        state = {
            key: self.data[key]
            for key in self.RUNTIME_KEYS
            if key in self.data
            and (key in self._saved_keys or self.data[key] != self._configured.get(key))
        }
        state_file = self.state.state_file
        partial_file = state_file.with_name(f"{state_file.name}.{os.getpid()}.tmp")
        try:
            state_file.parent.mkdir(parents=True, exist_ok=True)
            with open(partial_file, "w") as f:
                yaml.safe_dump(state, f, default_flow_style=False, sort_keys=False)
            os.replace(partial_file, state_file)
            self._saved_keys = set(state)
            logger.info(f"Saved state to {state_file}")
        except Exception as e:
            partial_file.unlink(missing_ok=True)
            logger.error(f"Failed to save state: {e}")
            raise

    def update_current_model(self, model_info: Dict[str, Any]):
        """Update the current model configuration."""
        self.data["current_model"] = model_info
        self._saved_keys.add("current_model")
        self.save()
        self._update_env_file(model_info)

    def _update_env_file(self, model_info: Dict[str, Any]):
        """Update the environment file for shell integration."""
        exports = "\n".join(shell_exports(model_info, self.data.get("providers", {})))
        env_content = f"""# Cortex environment variables for shell integration
# Generated at {datetime.now().isoformat()}
# Source this file or use: eval "$(cortex model --env)"

{exports}
"""

        try:
            self.env_file.parent.mkdir(parents=True, exist_ok=True)
            with open(self.env_file, "w") as f:
                f.write(env_content)
            logger.info(f"Updated environment file: {self.env_file}")
        except Exception as e:
            logger.error(f"Failed to update env file: {e}")
