"""
Tests for CLI commands that run child processes or write state.

They use a real Config on a temporary dotfiles tree, and a stand-in for the Python
interpreter that records how mlx_lm was called. No model is loaded or downloaded.
"""

import json
import os
import re
import shutil
import site
import socket
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

import psutil
import yaml
from click.testing import CliRunner
from cortex.cli import cli
from cortex.config import API_KEY_VARS, Config
from cortex.providers import ProviderRegistry
from cortex.providers.mlx import mlx_lm_command

from cortex import cli as cli_module, servers
from tests.fakes import (
    FakeProvider,
    make_cm,
    make_model,
    make_response,
    make_session_class,
    make_system_info,
    stand_in,
    temporary_cwd,
)

MODEL = "mlx-community/test_model-4bit"

# Records its arguments (NUL separated) and, for a one-shot prompt, its stdin. As a server
# it runs for as long as the file "linger" exists.
FAKE_PYTHON = """
printf '%s\\0' "$@" > "$FAKE_DIR/args"
case " $* " in *generate*) cat > "$FAKE_DIR/stdin" ;; esac
cat "$FAKE_DIR/out"
cat "$FAKE_DIR/err" >&2
while [ -e "$FAKE_DIR/linger" ]; do sleep 0.02; done
exit "$(cat "$FAKE_DIR/status")"
"""

# Shares the files of the stand-in interpreter. "ollama list" fails while no server runs.
FAKE_OLLAMA = """
echo "$1 $OLLAMA_HOST" >> "$FAKE_DIR/hosts"
[ "$1" = list ] && exit "$(cat "$FAKE_DIR/list_status")"
printf '%s\\0' "$@" > "$FAKE_DIR/args"
[ "$1" = run ] && cat > "$FAKE_DIR/stdin"
cat "$FAKE_DIR/out"
cat "$FAKE_DIR/err" >&2
while [ -e "$FAKE_DIR/linger" ]; do sleep 0.02; done
exit "$(cat "$FAKE_DIR/status")"
"""

FAKE_PKILL = """
echo "$@" >> "$FAKE_DIR/pkill.log"
exit 1
"""


def free_port():
    """Return a local port that nothing listens on."""
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def tree_contents(root):
    """Map every file under root to its bytes."""
    return {str(p.relative_to(root)): p.read_bytes() for p in root.rglob("*") if p.is_file()}


class RuntimeTestBase(unittest.TestCase):
    """A temporary dotfiles tree, home and state directory around the real Config."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.dotfiles = self.tmp / "dotfiles"
        self.config_dir = self.dotfiles / "config" / "cortex"
        self.config_dir.mkdir(parents=True)
        (self.dotfiles / ".dotfiles.private").mkdir()
        self.models_dir = self.tmp / "models"
        self.config_file = self.config_dir / "config.yaml"
        self.config_file.write_text(
            yaml.safe_dump(
                {
                    "providers": {
                        "mlx": {"models_dir": str(self.models_dir), "port": free_port()},
                        "ollama": {"port": free_port()},
                    },
                    "current_model": {"id": MODEL, "name": MODEL, "provider": "mlx"},
                }
            )
        )
        self.state_dir = self.tmp / "state" / "cortex"

        self.fake_dir = self.tmp / "fake"
        fake_python = stand_in(self.fake_dir / "python", FAKE_PYTHON)
        stand_in(self.fake_dir / "ollama", FAKE_OLLAMA)
        stand_in(self.fake_dir / "pkill", FAKE_PKILL)
        (self.fake_dir / "list_status").write_text("1")
        self.set_child(out="answer\n")

        self.mlx_provider = FakeProvider("mlx", [make_model("mlx-chat", "mlx")])
        registry = ProviderRegistry()
        registry.register(self.mlx_provider)
        registry.initialize_providers = AsyncMock()

        env = {
            "HOME": str(self.tmp / "home"),
            "DOTFILES": str(self.dotfiles),
            "XDG_STATE_HOME": str(self.tmp / "state"),
            "FAKE_DIR": str(self.fake_dir),
            # Nothing else, so that no real server is ever started or stopped
            "PATH": f"{self.fake_dir}:/usr/bin:/bin",
        }
        for patcher in (
            patch.dict(os.environ, env),
            patch.object(Config, "DEFAULT_CONFIG_DIR", self.config_dir),
            patch.object(Config, "DEFAULT_PRIVATE_DIR", self.dotfiles / ".dotfiles.private"),
            patch.object(cli_module, "registry", registry),
            # How long start waits for a child that stays alive without opening its port
            patch.object(cli_module, "START_GRACE_SECONDS", 0.3),
            patch("sys.executable", str(fake_python)),
            patch(
                "cortex.system_utils.SystemDetector.detect_system",
                return_value=make_system_info(),
            ),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)
        # patch.dict puts it back
        os.environ.pop("OLLAMA_HOST", None)

    def set_child(self, out="", err="", status=0):
        """Set what the stand-in interpreter prints and returns."""
        (self.fake_dir / "out").write_text(out)
        (self.fake_dir / "err").write_text(err)
        (self.fake_dir / "status").write_text(str(status))

    def child_args(self):
        """Return the arguments of the last child process."""
        return (self.fake_dir / "args").read_text().split("\0")[:-1]

    def linger(self):
        """Keep child processes running until the test ends."""
        flag = self.fake_dir / "linger"
        flag.touch()
        self.addCleanup(flag.unlink, missing_ok=True)

    def select_model(self, model_id, provider):
        """Make a model the current one."""
        config = yaml.safe_load(self.config_file.read_text())
        config["current_model"] = {"id": model_id, "name": model_id, "provider": provider}
        self.config_file.write_text(yaml.safe_dump(config))

    def saved_state(self):
        """Return the saved state, empty when nothing was saved."""
        path = self.state_dir / "state.yaml"
        return yaml.safe_load(path.read_text()) if path.exists() else {}

    def pid_file(self, provider):
        path = self.state_dir / f"{provider}_server.pid"
        path.parent.mkdir(parents=True, exist_ok=True)
        return path

    def invoke(self, *args, **kwargs):
        return CliRunner().invoke(cli, args, **kwargs)


class TestChat(RuntimeTestBase):
    """Test the chat command."""

    def test_one_shot_prints_the_answer_verbatim(self):
        """Square brackets and long lines survive."""
        line = "def f(x: list[int], y: dict[str, int]) -> None: pass  # [/a-z] " + "x" * 120
        self.set_child(out=line + "\n")

        result = self.invoke("chat", "hi")

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn(line, result.output.splitlines())
        self.assertIn("Chat duration", result.output)
        self.assertFalse(self.state_dir.exists())

    def test_one_shot_sends_the_whole_message_as_one_prompt(self):
        """Several lines, a leading dash and a literal backslash-n reach the model."""
        message = "-foo\nsecond line\nprint('\\n')"

        result = self.invoke("chat", "--", message)

        self.assertEqual(result.exit_code, 0, result.output)
        args = self.child_args()
        self.assertEqual(args[:3], mlx_lm_command("generate")[1:])
        self.assertEqual(args[args.index("--prompt") + 1], "-")
        self.assertEqual((self.fake_dir / "stdin").read_text(), message)
        self.assertEqual(args[args.index("--max-tokens") + 1], "256")

    def test_one_shot_failure_is_reported(self):
        """A failing child gives its status and its stderr, and no summary."""
        self.set_child(err="Repository Not Found", status=3)

        result = self.invoke("chat", "hi")

        self.assertEqual(result.exit_code, 3)
        self.assertIn("Repository Not Found", result.output)
        self.assertNotIn("Chat duration", result.output)

    def test_child_killed_by_a_signal_is_a_failure(self):
        """A negative return code becomes exit code 1."""
        done = subprocess.CompletedProcess([], -9, stdout="", stderr="")
        with patch.object(cli_module.subprocess, "run", return_value=done):
            result = self.invoke("chat", "hi")

        self.assertEqual(result.exit_code, 1)

    def test_interactive_names_the_key_that_quits(self):
        """Interactive mode runs mlx_lm chat, which quits on q."""
        result = self.invoke("chat")

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("Type 'q' to quit", result.output)
        self.assertEqual(self.child_args()[:3], mlx_lm_command("chat")[1:])

    def test_local_copy_is_used_when_there_is_one(self):
        """mlx_lm gets the directory of a downloaded model, else the hub id."""
        self.invoke("chat", "hi")
        args = self.child_args()
        self.assertEqual(args[args.index("--model") + 1], MODEL)

        local = self.models_dir / MODEL.replace("/", "_")
        local.mkdir(parents=True)
        (local / "config.json").write_text("{}")
        (local / "model.safetensors").touch()

        for command in (["chat", "hi"], ["chat"], ["start"]):
            self.invoke(*command)
            args = self.child_args()
            self.assertEqual(args[args.index("--model") + 1], str(local), command)

    def test_ensemble_runs_mlx_and_ollama_models(self):
        """Every local model answers the same prompt."""
        self.set_child(out="use list[int]\n")

        result = self.invoke("chat", "-e", MODEL, "-e", "gpt-oss:20b", "--", "-hi there")

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertEqual(result.output.count("use list[int]"), 2)
        self.assertIn("gpt-oss:20b", result.output)
        self.assertEqual((self.fake_dir / "stdin").read_text(), "-hi there")

    def test_ensemble_with_a_cloud_model_does_not_start(self):
        """A cloud model is an error before any local model is loaded."""
        result = self.invoke("chat", "-e", MODEL, "-e", "claude-b", "hi")

        self.assertEqual(result.exit_code, 1)
        self.assertIn("claude-b: cortex chat supports only local models", result.output)
        self.assertNotIn("API call would go here", result.output)
        self.assertFalse((self.fake_dir / "args").exists())

    def test_system_prompt_reaches_mlx(self):
        """-s is passed on in both modes, also when it starts with a dash."""
        for command in (["chat", "hi"], ["chat"]):
            result = self.invoke(*command, "--system=-Be brief")
            self.assertEqual(result.exit_code, 0, result.output)
            self.assertIn("--system-prompt=-Be brief", self.child_args())

    def test_generation_options_reach_mlx(self):
        """-t and --max-tokens are passed on in both modes."""
        for command in (["chat", "hi"], ["chat"]):
            result = self.invoke(*command, "-t", "0.25", "--max-tokens", "7")
            self.assertEqual(result.exit_code, 0, result.output)
            args = self.child_args()
            self.assertEqual(args[args.index("--temp") + 1], "0.25", command)
            self.assertEqual(args[args.index("--max-tokens") + 1], "7", command)

    def test_system_prompt_is_refused_for_ollama(self):
        """ollama run has no such option, so it is not ignored silently."""
        result = self.invoke("chat", "-m", "llama3.2", "-s", "Be brief", "hi")

        self.assertEqual(result.exit_code, 1)
        self.assertIn("--system", result.output)
        self.assertFalse((self.fake_dir / "args").exists())

    def test_provider_of_the_model(self):
        """The id decides, except for the current model, whose provider is known."""
        for model_id in ("gpt-oss:20b", "hf.co/org/repo:Q4_K_M", "llama3.2"):
            result = self.invoke("chat", "-m", model_id, "hi")
            self.assertEqual(result.exit_code, 0, result.output)
            self.assertEqual(self.child_args(), ["run", model_id, "hi"])

        self.select_model("org/repo", "ollama")
        self.invoke("chat", "hi")
        self.assertEqual(self.child_args(), ["run", "org/repo", "hi"])

    def test_missing_ollama(self):
        """Without ollama the error says what to install."""
        (self.fake_dir / "ollama").unlink()

        for args in (["-m", "llama3.2"], ["-e", MODEL, "-e", "llama3.2"]):
            result = self.invoke("chat", *args, "hi")
            self.assertEqual(result.exit_code, 1)
            self.assertIn("ollama is not installed", result.output)

    def test_ensemble_reports_a_failing_child(self):
        """stderr of a failed model is shown instead of an empty answer."""
        self.set_child(err="out of memory", status=1)

        result = self.invoke("chat", "-e", MODEL, "-e", "mlx-community/other", "hi")

        self.assertEqual(result.exit_code, 1)
        self.assertEqual(result.output.count("out of memory"), 2)

    def test_single_cloud_model_is_an_error(self):
        """A cloud model exits non-zero with a reason."""
        result = self.invoke("chat", "-m", "gpt-4o", "hi")

        self.assertEqual(result.exit_code, 1)
        self.assertIn("supports only local models", result.output)


class TestNoModel(RuntimeTestBase):
    """Test commands that need a model when none is configured."""

    def test_no_model_is_an_error(self):
        """start and chat fail and start nothing."""
        self.config_file.write_text("current_model: {}\n")

        for command in (["start"], ["chat"], ["chat", "hi"]):
            result = self.invoke(*command)
            self.assertEqual(result.exit_code, 1, command)
            self.assertIn("No model configured", result.output)
        self.assertFalse((self.fake_dir / "args").exists())


class TestServer(RuntimeTestBase):
    """Test start, stop and status."""

    def setUp(self):
        super().setUp()
        self.port = str(free_port())

    def configured_port(self, provider):
        """Return the port that config.yaml gives a provider."""
        return yaml.safe_load(self.config_file.read_text())["providers"][provider]["port"]

    def exported(self, name):
        """Return the value of a variable that model --env exports."""
        output = self.invoke("model", "--env").output
        return re.search(rf'^export {name}="(.*)";$', output, re.M).group(1)

    def exported_port(self):
        """Return the port of the endpoint that model --env exports."""
        endpoint = self.exported("CORTEX_ENDPOINT")
        return re.fullmatch(r"http://localhost:(\d+)/v1", endpoint).group(1)

    def answering(self, *expected):
        """Let only the servers given as (provider, port) answer."""

        def answers(provider, port):
            return (provider, port) in expected

        return patch.object(servers, "is_responding", side_effect=answers)

    def test_port_comes_from_the_config(self):
        """The configured port is used unless --port names another."""
        config = yaml.safe_load(self.config_file.read_text())
        config["providers"]["mlx"]["port"] = 9999
        self.config_file.write_text(yaml.safe_dump(config))

        for options, port in (([], "9999"), (["-p", "7777"], "7777")):
            self.invoke("start", *options)
            args = self.child_args()
            self.assertEqual(args[args.index("--port") + 1], port)

    def test_exports_follow_the_running_server(self):
        """model --env names the port given to start for as long as that server runs."""
        configured = str(self.configured_port("mlx"))
        self.linger()
        self.invoke("start", "-b", "-p", self.port)
        self.assertEqual(self.exported_port(), self.port)

        self.invoke("stop")
        self.assertEqual(self.exported_port(), configured)

        # The server died: what was recorded is out of date
        self.invoke("start", "-b", "-p", self.port)
        self.pid_file("mlx").write_text("999999999")
        self.assertEqual(self.exported_port(), configured)

    def test_health_asks_the_running_server(self):
        """It looks on the port given to start for as long as that server runs."""
        from cortex.health import health_monitor

        configured = self.configured_port("mlx")
        self.linger()
        with patch.dict(health_monitor.status, clear=True):
            self.invoke("start", "-b", "-p", self.port)
            result = self.invoke("health", "-c", "mlx_server")
            self.assertEqual(result.exit_code, 0, result.output)
            self.assertEqual(health_monitor.status["mlx_server"]["port"], int(self.port))

            self.invoke("stop")
            self.invoke("health", "-c", "mlx_server")
            self.assertEqual(health_monitor.status["mlx_server"]["port"], configured)

    def test_exported_name_is_one_that_the_server_knows(self):
        """mlx_lm loads the model again, or downloads it, for any name but default_model."""
        self.linger()
        self.assertEqual(self.exported("AVANTE_OPENAI_MODEL"), MODEL)

        self.invoke("start", "-b", "-p", self.port)
        self.assertEqual(self.exported("AVANTE_OPENAI_MODEL"), "default_model")
        self.assertEqual(self.exported("CORTEX_MODEL"), MODEL)

        # The server runs another model than the one selected now
        self.invoke("model", "mlx-community/other")
        self.assertEqual(self.exported("AVANTE_OPENAI_MODEL"), "mlx-community/other")

        self.invoke("model", MODEL)
        self.invoke("stop")
        self.assertEqual(self.exported("AVANTE_OPENAI_MODEL"), MODEL)

    def test_trust_remote_code_is_opt_in(self):
        """A downloaded model may not run its own code unless asked to."""
        self.invoke("start")
        self.assertEqual(self.child_args()[:3], mlx_lm_command("server")[1:])
        self.assertNotIn("--trust-remote-code", self.child_args())

        self.invoke("start", "--trust-remote-code")
        self.assertIn("--trust-remote-code", self.child_args())

    def test_foreground_returns_the_status_of_the_server(self):
        """Once it has returned, no server is running."""
        for status in (0, 7):
            self.set_child(status=status)
            result = self.invoke("start")
            self.assertEqual(result.exit_code, status)
            self.assertNotIn("server_status", self.saved_state())

    def test_ctrl_c_is_a_normal_stop(self):
        """Interrupting the foreground server is how it is meant to be stopped."""
        with patch.object(cli_module.subprocess, "run", side_effect=KeyboardInterrupt):
            result = self.invoke("start")

        self.assertEqual(result.exit_code, 0, result.output)

    def test_cloud_model_has_no_server(self):
        """Nothing is started or recorded for a cloud model."""
        for model_id, provider in (("claude-x", "claude"), ("gemini-x", "google")):
            self.select_model(model_id, provider)
            result = self.invoke("start")
            self.assertEqual(result.exit_code, 1)
            self.assertIn("has no local server", result.output)
            self.assertNotIn("server_status", self.saved_state())

    def test_background_server_that_exits_is_a_failure(self):
        """The end of the log is shown and nothing is recorded."""
        self.set_child(err="no such model", status=1)
        patcher = patch.object(cli_module, "START_GRACE_SECONDS", 30)
        patcher.start()
        self.addCleanup(patcher.stop)

        for args, provider in ((["-b", "-p", self.port], "mlx"), (["-m", "llama3.2"], "ollama")):
            result = self.invoke("start", *args)
            self.assertEqual(result.exit_code, 1, result.output)
            self.assertIn("no such model", result.output)
            self.assertFalse(self.pid_file(provider).exists())
            self.assertFalse(self.saved_state().get("server_status"))

    def test_failed_start_shows_only_its_own_log_lines(self):
        """Not what an earlier run wrote to the same log."""
        log_file = self.state_dir / "logs" / "mlx_server.log"
        log_file.parent.mkdir(parents=True)
        log_file.write_text("error of yesterday\n")
        self.set_child(err="no such model\n", status=1)

        with patch.object(cli_module, "START_GRACE_SECONDS", 30):
            result = self.invoke("start", "-b", "-p", self.port)

        self.assertEqual(result.exit_code, 1, result.output)
        self.assertIn("no such model", result.output)
        self.assertNotIn("yesterday", result.output)
        self.assertEqual(log_file.read_text(), "error of yesterday\nno such model\n")

    def test_background_server_outlives_the_terminal(self):
        """It has a session of its own, so closing the terminal does not end it."""
        self.linger()
        self.invoke("start", "-b", "-p", self.port)

        pid = int(self.pid_file("mlx").read_text())
        self.assertNotEqual(os.getsid(pid), os.getsid(0))

        self.invoke("stop")

    def test_second_background_server_is_refused(self):
        """The first may still be loading, with its port closed, and must stay under control."""
        self.linger()
        self.invoke("start", "-b", "-p", self.port)
        pid = self.pid_file("mlx").read_text()

        for port in (self.port, str(free_port())):
            result = self.invoke("start", "-b", "-p", port)
            self.assertEqual(result.exit_code, 1, result.output)
            self.assertIn(f"PID {pid}", result.output)
            self.assertIn("cortex stop -p mlx", result.output)
            self.assertEqual(self.pid_file("mlx").read_text(), pid)

        self.assertEqual(self.exported_port(), self.port)
        self.assertIn("MLX server stopped", self.invoke("stop").output)
        self.assertFalse(psutil.pid_exists(int(pid)))

    def test_background_server_that_is_still_loading(self):
        """A live process with a closed port is no failure: loading can take minutes."""
        self.linger()

        result = self.invoke("start", "-b", "-p", self.port)

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("still be loading", result.output)
        self.assertEqual(self.saved_state()["server_status"]["mlx"]["model"], MODEL)
        self.assertIn("not responding", self.invoke("status").output)

        self.assertIn("MLX server stopped", self.invoke("stop").output)
        self.assertEqual(self.saved_state()["server_status"], {})
        self.assertIn("No server running", self.invoke("status").output)
        self.assertIn("No server appears to be running", self.invoke("stop").output)

    def test_ctrl_c_ends_only_the_wait_for_a_background_server(self):
        """The server runs on, and what is known of it is not that of an earlier one."""
        old = {"model": "mlx-community/old", "port": 1, "started_at": "2020-01-01T00:00:00"}
        self.state_dir.mkdir(parents=True)
        state = {"server_status": {"mlx": old}}
        (self.state_dir / "state.yaml").write_text(yaml.safe_dump(state))
        self.linger()

        with patch.object(servers, "port_open", side_effect=[False, KeyboardInterrupt]):
            result = self.invoke("start", "-b", "-p", self.port)

        self.assertEqual(result.exit_code, 1, result.output)
        self.assertIn("keeps running", result.output)
        self.assertIn("cortex stop -p mlx", result.output)
        self.assertEqual(self.exported_port(), self.port)
        self.assertEqual(self.exported("AVANTE_OPENAI_MODEL"), "default_model")
        server = self.invoke("status").output.split("Server Status (Starting")[1]
        self.assertRegex(server, rf"Model +{MODEL}")
        self.assertRegex(server, rf"Port +{self.port}")
        self.assertNotIn("2020-01-01", server)
        self.assertIn("MLX server stopped", self.invoke("stop").output)

    def test_background_server_that_is_up(self):
        """An open port ends the wait."""
        self.linger()
        with (
            patch.object(cli_module, "START_GRACE_SECONDS", 30),
            patch.object(servers, "port_open", side_effect=[False, False, True]),
        ):
            result = self.invoke("start", "-b", "-p", self.port)

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("MLX server started", result.output)
        self.invoke("stop")

    def test_background_refuses_a_port_in_use(self):
        """What answers there would be mistaken for the new server."""
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            sock.listen()
            result = self.invoke("start", "-b", "-p", str(sock.getsockname()[1]))

        self.assertEqual(result.exit_code, 1)
        self.assertIn("already in use", result.output)
        self.assertFalse((self.fake_dir / "args").exists())

    def test_ollama_starts_and_stops(self):
        """ollama serve is started unless a server answers already."""
        self.linger()
        result = self.invoke("start", "-m", "gpt-oss:20b")
        self.assertEqual(result.exit_code, 0, result.output)
        self.assertEqual(self.child_args(), ["serve"])
        self.assertIn("Ollama server stopped", self.invoke("stop").output)

        (self.fake_dir / "args").unlink()
        (self.fake_dir / "list_status").write_text("0")
        result = self.invoke("start", "-m", "gpt-oss:20b")
        self.assertIn("already running", result.output)
        self.assertFalse((self.fake_dir / "args").exists())

    def test_ollama_gets_the_configured_port(self):
        """Every ollama command is told where the server is, unless the user has said so."""
        configured = f"127.0.0.1:{self.configured_port('ollama')}"
        hosts = self.fake_dir / "hosts"
        patcher = patch.object(cli_module, "START_GRACE_SECONDS", 30)
        patcher.start()
        self.addCleanup(patcher.stop)

        for given, expected in ((None, configured), ("", configured), ("0.0.0.0:1", "0.0.0.0:1")):
            if given is not None:
                os.environ["OLLAMA_HOST"] = given
            for command, children in (
                (["start", "-m", "llama3.2"], ["list", "serve"]),
                (["chat", "-m", "llama3.2", "hi"], ["run"]),
                (["chat", "-e", MODEL, "-e", "llama3.2", "hi"], ["run"]),
            ):
                with self.subTest(given=given, command=command):
                    self.invoke(*command)
                    lines = hosts.read_text().splitlines()
                    self.assertEqual(lines, [f"{child} {expected}" for child in children])
                    hosts.unlink()

    def test_missing_ollama(self):
        """Without ollama the error says what to install."""
        (self.fake_dir / "ollama").unlink()

        result = self.invoke("start", "-m", "llama3.2")

        self.assertEqual(result.exit_code, 1)
        self.assertIn("ollama is not installed", result.output)

    def test_status_asks_the_server(self):
        """Running means that the server answers, whoever started it."""
        port = self.configured_port("mlx")

        with self.answering(("mlx", port)):
            output = self.invoke("status").output

        self.assertIn("Server Status (Running)", output)
        self.assertRegex(output, rf"Port +{port}")
        self.assertNotIn("No server running", output)
        # Not known: a foreground server or one of another program is not recorded
        self.assertNotIn("Started", output)

    def test_servers_of_both_providers(self):
        """Starting one does not hide the other, and one stop ends both."""
        self.linger()
        self.invoke("start", "-b", "-p", self.port)
        self.invoke("start", "-m", "gpt-oss:20b")

        with self.answering(("mlx", int(self.port))):
            output = self.invoke("status").output
        mlx, ollama = output.split("Server Status (Running)")[1].split("Server Status (Starting")
        for text in (MODEL, self.port, "Started"):
            self.assertIn(text, mlx)
        for text in ("gpt-oss:20b", str(self.configured_port("ollama")), "Started"):
            self.assertIn(text, ollama)
        self.assertEqual(self.exported_port(), self.port)

        output = self.invoke("stop").output
        self.assertIn("MLX server stopped", output)
        self.assertIn("Ollama server stopped", output)
        self.assertIn("No server running", self.invoke("status").output)

    def test_stop_of_a_provider_changes_nothing_else(self):
        """The MLX server stays known when Ollama, or something unknown, is to be stopped."""
        self.linger()
        self.invoke("start", "-b", "-p", self.port)

        for provider, status in (("ollama", 0), ("bogus", 2)):
            result = self.invoke("stop", "-p", provider)
            self.assertEqual(result.exit_code, status, result.output)
            self.assertIn(provider, result.output.lower())
            self.assertEqual(self.exported_port(), self.port)

        self.assertIn("MLX server stopped", self.invoke("stop", "-p", "mlx").output)

    def test_record_of_an_older_version(self):
        """It described one server, the one started last."""
        self.linger()
        self.invoke("start", "-b", "-p", self.port)
        record = self.saved_state()["server_status"]["mlx"]
        record.update(provider="mlx", running=True)
        (self.state_dir / "state.yaml").write_text(yaml.safe_dump({"server_status": record}))

        self.assertEqual(self.exported_port(), self.port)
        self.invoke("start", "-m", "gpt-oss:20b")
        self.assertEqual(self.exported_port(), self.port)
        self.assertEqual(set(self.saved_state()["server_status"]), {"mlx", "ollama"})

        self.invoke("stop")

    def test_stop_with_a_stale_pid_file(self):
        """The file goes, the process that now has the PID stays, and nothing else is killed."""
        bystander = subprocess.Popen(["/bin/sleep", "60"])
        self.addCleanup(bystander.wait)
        self.addCleanup(bystander.kill)

        for provider in ("mlx", "ollama"):
            for text in (str(bystander.pid), "999999999", ""):
                with self.subTest(provider=provider, text=text):
                    self.pid_file(provider).write_text(text)

                    result = self.invoke("stop", "-p", provider)

                    self.assertEqual(result.exit_code, 0, result.output)
                    self.assertFalse(self.pid_file(provider).exists())
                    self.assertIsNone(bystander.poll())
                    self.assertIn("server found running", result.output)
                    self.assertFalse((self.fake_dir / "pkill.log").exists())

    def test_stop_leaves_a_server_of_another_program_alone(self):
        """A server that answers but has no PID file keeps running, and status still shows it."""
        (self.fake_dir / "list_status").write_text("0")
        self.invoke("start", "-m", "gpt-oss:20b")

        for provider, name in (("ollama", "Ollama"), ("mlx", "MLX")):
            with self.answering((provider, self.configured_port(provider))):
                for options in ([], ["-p", provider]):
                    result = self.invoke("stop", *options)
                    self.assertEqual(result.exit_code, 0, result.output)
                    self.assertIn(f"The {name} server on port", result.output)
                    self.assertIn("not started by cortex", result.output)
                    self.assertEqual(result.output.count("server"), 1, result.output)
                self.assertIn("Server Status (Running)", self.invoke("status").output)
        self.assertFalse((self.fake_dir / "pkill.log").exists())

    def test_failed_stop_is_reported(self):
        """The PID file is kept for another try."""
        self.linger()
        self.invoke("start", "-b", "-p", self.port)
        self.invoke("start", "-m", "gpt-oss:20b")

        with patch.object(psutil.Process, "terminate", side_effect=psutil.AccessDenied(1)):
            result = self.invoke("stop")

        self.assertEqual(result.exit_code, 1)
        for provider, name in (("mlx", "MLX"), ("ollama", "Ollama")):
            self.assertIn(f"Failed to stop {name} server", result.output)
            self.assertTrue(self.pid_file(provider).exists())
            self.assertIn(provider, self.saved_state()["server_status"])


class TestShellExports(RuntimeTestBase):
    """Test the exports for the current model in a real shell."""

    SHELLS = [shell for shell in ("zsh", "bash") if shutil.which(shell)]

    # Provider spelling, model id, last variable exported
    CASES = (
        ("mlx", "mlx-community/m", "AVANTE_OPENAI_ENDPOINT"),
        ("ollama", "llama3.2:3b", "OLLAMA_HOST"),
        ("claude", "claude-x", "AVANTE_CLAUDE_MODEL"),
        ("anthropic", "claude-x", "AVANTE_CLAUDE_MODEL"),
        ("openai", "gpt-x", "AVANTE_OPENAI_MODEL"),
        ("gemini", "gemini-x", "AVANTE_GEMINI_MODEL"),
        ("google", "gemini-x", "AVANTE_GEMINI_MODEL"),
    )

    # The keys of a user who has one for every provider
    KEYS = {
        "OPENAI_API_KEY": "real-openai",
        "ANTHROPIC_API_KEY": "real-anthropic",
        "GEMINI_API_KEY": "real-gemini",
    }

    def shell(self, name, code, text, keys=KEYS):
        """Run code in a shell where TEXT holds text; return the exported variables."""
        env = {"PATH": os.environ["PATH"], "TEXT": text, **keys}
        flags = {"zsh": ["-f"], "bash": ["--norc", "--noprofile"]}.get(name, [])
        result = subprocess.run(
            [name, *flags, "-c", f"{code}\nenv"], env=env, capture_output=True, text=True
        )
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        return dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)

    def test_every_variable_arrives(self):
        """Quoted, unquoted and from the env file; the user's own keys stay as they are."""
        self.assertTrue(self.SHELLS)
        for provider, model_id, last in self.CASES:
            self.select_model(model_id, provider)
            output = self.invoke("model", "--env").output
            self.invoke("model", model_id, "-p", provider)
            env_file = (self.state_dir / "cortex.env").read_text()
            shutil.rmtree(self.state_dir)
            names = re.findall(r"^export (\w+)=", output, re.M)
            self.assertEqual(names[-1], last)
            self.assertEqual(names, re.findall(r"^export (\w+)=", env_file, re.M))

            for shell in self.SHELLS:
                for code, text in (
                    ('eval "$(printf %s "$TEXT")"', output),
                    ('eval $(printf %s "$TEXT")', output),
                    ('eval "$TEXT"', env_file),
                ):
                    with self.subTest(provider=provider, shell=shell, code=code):
                        env = self.shell(shell, code, text)
                        self.assertEqual(env["CORTEX_MODEL"], model_id)
                        self.assertTrue(env[last])
                        self.assertEqual(env["OPENAI_API_KEY"], "real-openai")
                        key = {"claude": "real-anthropic", "anthropic": "real-anthropic"}
                        key.update(openai="real-openai", gemini="real-gemini", google="real-gemini")
                        if provider in key:
                            self.assertEqual(env["CORTEX_API_KEY"], key[provider])

    def test_key_under_any_of_its_names(self):
        """The shell that applies the exports picks the variable which is set there."""
        for provider, variables in API_KEY_VARS.items():
            self.select_model("some-model", provider)
            output = self.invoke("model", "--env").output
            cases = [({name: "the key", "UNRELATED": "x"}, "the key") for name in variables]
            cases += [({name: name for name in variables}, variables[0]), ({}, "")]
            for shell in (*self.SHELLS, "sh"):
                for keys, expected in cases:
                    with self.subTest(shell=shell, keys=keys):
                        env = self.shell(shell, 'set -u; eval "$TEXT"', output, keys)
                        self.assertEqual(env["CORTEX_API_KEY"], expected)

    def test_model_id_is_data(self):
        """Shell syntax in a model id is not executed."""
        model_id = 'a"; touch pwned; "$(touch pwned)`touch pwned`\\$HOME'
        self.select_model(model_id, "mlx")
        output = self.invoke("model", "--env").output

        for shell in self.SHELLS:
            env = self.shell(shell, f'cd "{self.tmp}"; eval "$TEXT"', output)
            self.assertEqual(env["CORTEX_MODEL"], model_id)
        self.assertFalse((self.tmp / "pwned").exists())

    def test_hint_is_the_quoted_form(self):
        """The command shown to the user."""
        for command in (["model"], ["model", MODEL]):
            self.assertIn('eval "$(cortex model --env)"', self.invoke(*command).output)


class TestLogs(RuntimeTestBase):
    """Test the logs command."""

    def write_log(self, name, text, mtime):
        path = self.state_dir / "logs" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        os.utime(path, (mtime, mtime))

    def test_no_logs(self):
        """No log directory is not an error."""
        result = self.invoke("logs")

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("No log files found", result.output)

    def test_shows_the_most_recent_log(self):
        """Without a provider the newest log is shown."""
        self.write_log("mlx_server.log", "from mlx\n", 1000)
        self.write_log("ollama_server.log", "from ollama\n", 2000)

        result = self.invoke("logs")

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("from ollama", result.output)
        self.assertNotIn("from mlx", result.output)

    def test_provider_selects_its_log(self):
        """-p shows that provider's log and never another one."""
        self.write_log("ollama_server.log", "from ollama\n", 2000)

        result = self.invoke("logs", "-p", "ollama")
        self.assertIn("from ollama", result.output)

        result = self.invoke("logs", "-p", "mlx")
        self.assertIn("No log for provider mlx", result.output)
        self.assertNotIn("from ollama", result.output)

    def test_tail_limits_the_lines(self):
        """--tail counts from the end of the log."""
        self.write_log("mlx_server.log", "line 1\nline 2\nline 3\n", 1000)

        result = self.invoke("logs", "--tail", "2")

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertNotIn("line 1", result.output)
        self.assertIn("line 2", result.output)
        self.assertIn("line 3", result.output)

    def test_follow_keeps_reading_the_log(self):
        """--follow leaves the log to tail -f."""
        self.write_log("mlx_server.log", "one\n", 1000)
        stand_in(self.fake_dir / "tail", """printf '%s\\0' "$@" > "$FAKE_DIR/args"\n""")

        result = self.invoke("logs", "--follow")

        self.assertEqual(result.exit_code, 0, result.output)
        log_file = self.state_dir / "logs" / "mlx_server.log"
        self.assertEqual(self.child_args(), ["-f", str(log_file)])


class TestHealth(RuntimeTestBase):
    """Test the health command."""

    def test_check_option_selects_checks(self):
        """-c passes the named checks on."""
        from cortex.health import health_monitor

        run = AsyncMock(return_value={"system": {"status": "healthy"}})
        with patch.object(health_monitor, "run_health_checks", run):
            result = self.invoke("health", "-c", "system")

        self.assertEqual(result.exit_code, 0, result.output)
        run.assert_awaited_once_with(["system"])

    def test_verbose_shows_a_healthy_check(self):
        """Without -v only the overall status is shown while there are no issues."""
        from cortex.health import health_monitor

        checks = {"network": AsyncMock(return_value={"status": "healthy", "connectivity": 100.0})}
        for options, shown in ([], False), (["-v"], True):
            with patch.dict(health_monitor.checks, checks), patch.dict(health_monitor.status):
                health_monitor.status.clear()
                result = self.invoke("health", "-c", "network", *options)
            self.assertEqual(result.exit_code, 0, result.output)
            self.assertIn("Overall Status", result.output)
            self.assertEqual("Connectivity: 100%" in result.output, shown, result.output)

    def test_answer_of_another_program_is_reported(self):
        """Something else on the configured port is an error, not a crash."""
        from cortex.health import health_monitor

        config = yaml.safe_load(self.config_file.read_text())
        config["providers"]["mlx"]["port"] = 9999
        self.config_file.write_text(yaml.safe_dump(config))
        session = MagicMock()
        session.get = MagicMock(return_value=make_cm(make_response(404)))

        with patch("aiohttp.ClientSession", make_session_class(session)):
            with patch.dict(health_monitor.status, clear=True):
                result = self.invoke("health", "-c", "mlx_server")

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("localhost:9999", session.get.call_args[0][0])
        self.assertIn("mlx_server: HTTP 404", result.output)
        self.assertNotIn("Not running", result.output)

    def test_unknown_check_is_rejected(self):
        """A misspelled check is a usage error, not a healthy system."""
        result = self.invoke("health", "-c", "bogus")

        self.assertEqual(result.exit_code, 2)
        self.assertIn("unknown check bogus", result.output)
        self.assertIn("mlx_server", result.output)


class TestState(RuntimeTestBase):
    """Test where commands write."""

    def test_commands_leave_the_config_directory_alone(self):
        """model, start, stop, download and chat write only to the state directory."""
        self.linger()
        before = tree_contents(self.dotfiles)

        for command in (
            ["model", "mlx-community/other"],
            ["start", "--background", "--port", str(free_port())],
            ["stop"],
            ["download", "-m", "mlx-community/new"],
        ):
            result = self.invoke(*command)
            self.assertEqual(result.exit_code, 0, (command, result.output))
        (self.fake_dir / "linger").unlink()
        self.assertEqual(self.invoke("chat", "hi").exit_code, 0)

        self.assertEqual(tree_contents(self.dotfiles), before)

        state = yaml.safe_load((self.state_dir / "state.yaml").read_text())
        self.assertEqual(state["current_model"]["id"], "mlx-community/other")
        self.assertEqual(state["server_status"], {})
        self.assertEqual(state["download_stats"][0]["model_id"], "mlx-community/new")
        self.assertIn("mlx-community/other", (self.state_dir / "cortex.env").read_text())
        self.assertTrue((self.state_dir / "logs" / "mlx_server.log").exists())

    def test_mistake_in_the_config_file_is_one_line(self):
        """A YAML mistake names its place, and the file stays as it is."""
        self.config_file.write_text("mode: online\nproviders: {mlx: [}\n")

        result = self.invoke("model", "mlx-community/other")

        self.assertEqual(result.exit_code, 1)
        self.assertRegex(result.output, r"^Error: .*config\.yaml:2:\d+: .*\n$")
        self.assertIn("providers: {mlx: [}", self.config_file.read_text())

    def test_missing_config_file_is_a_usage_error(self):
        """--config with a mistyped path fails and creates nothing."""
        for missing in (self.tmp / "missing.yaml", self.tmp / "missing"):
            result = self.invoke("-c", str(missing), "model")

            self.assertEqual(result.exit_code, 2)
            self.assertIn("does not exist", result.output.replace("\n", " "))
            self.assertFalse(missing.exists())

    def test_config_option_accepts_a_file(self):
        """--config with a file reads it."""
        other = self.tmp / "other"
        other.mkdir()
        (other / "mine.yaml").write_text("current_model: {id: from-file, provider: ollama}\n")

        result = self.invoke("-c", str(other / "mine.yaml"), "model")

        self.assertEqual(result.exit_code, 0, result.output)
        self.assertIn("from-file", result.output)


class TestList(RuntimeTestBase):
    """Test how the list command treats models without a published size."""

    def setUp(self):
        super().setUp()
        model = make_model("mlx-community/huge", "mlx", ram_gb=0)
        model.context_window = 0
        model.metadata["size_unknown"] = True
        self.mlx_provider._models = [model]

    def test_unknown_size_is_not_shown_as_cloud(self):
        """The table prints ? for the size, RAM and context."""
        with patch.object(cli_module.console, "_width", 200):
            result = self.invoke("list")

        row = next(line for line in result.output.splitlines() if "huge" in line)
        self.assertEqual([cell.strip() for cell in row.split("│")[2:5]], ["?", "?", "?"])
        self.assertIn("Can Run on System: 0", result.output)

    def test_max_ram_skips_unknown_size(self):
        """A model that may be too large is not listed as fitting."""
        result = self.invoke("list", "--max-ram", "8")

        self.assertNotIn("huge", result.output)

    def test_detailed_and_export(self):
        """The detail panel says so, and an export has no size."""
        with temporary_cwd():
            result = self.invoke("list", "--detailed", "--export", "json")
            exported = json.loads(next(Path(".").glob("cortex_models_*.json")).read_text())

        self.assertIn("Size unknown", result.output)
        self.assertIsNone(exported[0]["size_gb"])


class TestTable(RuntimeTestBase):
    """Test the table of the list command in a narrow terminal."""

    def test_numbers_are_complete_at_80_columns(self):
        """The model column gives way, not the size, RAM and context."""
        model = make_model("mlx-community/Some-Quite-Long-Model-Name-32B-Instruct-4bit", "mlx")
        model.size_gb, model.ram_gb, model.context_window = 123.4, 148.1, 131072
        self.mlx_provider._models = [model]

        with patch.object(cli_module.console, "_width", 80):
            result = self.invoke("list")

        for text in ("123.4GB", "148.1GB", "131K", "Context", "Capabilities"):
            self.assertIn(text, result.output)
        self.assertLessEqual(max(map(len, result.output.splitlines())), 80)


class TestMain(unittest.TestCase):
    """Test the entry point in a process of its own, as a shell runs it."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.tmp)
        (self.tmp / "dotfiles" / ".dotfiles.private").mkdir(parents=True)
        (self.tmp / "dotfiles" / "config" / "cortex").mkdir(parents=True)

    def run_cortex(self, *args, code="from cortex.cli import main; main()"):
        env = {
            "PATH": os.environ["PATH"],
            "HOME": str(self.tmp / "home"),
            "XDG_STATE_HOME": str(self.tmp / "state"),
            "DOTFILES": str(self.tmp / "dotfiles"),
            "PYTHONPATH": str(Path(cli_module.__file__).parent.parent),
            # The packages may be installed for the user, whose home is not HOME here
            "PYTHONUSERBASE": site.getuserbase(),
            "PYTHONDONTWRITEBYTECODE": "1",
        }
        return subprocess.run(
            [sys.executable, "-c", code, *args], env=env, capture_output=True, text=True
        )

    def test_log_lines_need_verbose(self):
        """stderr is empty by default; -v logs the loading of the configuration too."""
        quiet = self.run_cortex("model")
        self.assertEqual((quiet.returncode, quiet.stderr), (0, ""))

        config_file = self.tmp / "dotfiles" / "config" / "cortex" / "config.yaml"
        config_file.write_text("mode: offline\n")
        verbose = self.run_cortex("-v", "model")
        self.assertEqual(verbose.returncode, 0)
        self.assertIn("Loaded configuration from", verbose.stderr)

    def test_unexpected_error_is_one_line(self):
        """An exception prints one line and exits 1; -v adds the traceback."""
        code = (
            "import cortex.cli as c\n"
            "def fail(config): raise RuntimeError('bad [/value] ' + 'x' * 200)\n"
            "c._show_current_model = fail\n"
            "c.main()\n"
        )
        result = self.run_cortex("model", code=code)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr, "Error: bad [/value] " + "x" * 200 + "\n")
        self.assertNotIn("Traceback", result.stdout)

        self.assertIn("Traceback", self.run_cortex("-v", "model", code=code).stderr)


if __name__ == "__main__":
    unittest.main()
