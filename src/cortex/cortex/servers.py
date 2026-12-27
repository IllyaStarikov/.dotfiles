"""
Local model server processes: probing, finding and stopping them.
"""

from __future__ import annotations

import socket
from pathlib import Path

import psutil

# Where a server lists its models once it is up, and the key that holds the list
PROBES = {"mlx": ("/v1/models", "data"), "ollama": ("/api/tags", "models")}

# Words that the command line of a server contains, however it was started
COMMAND_WORDS = {"mlx": ("mlx_lm", "server"), "ollama": ("ollama", "serve")}

STOP_TIMEOUT = 10


def port_open(port: int) -> bool:
    """Whether something listens on a local port."""
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=0.5):
            return True
    except OSError:
        return False


def is_responding(provider: str, port: int) -> bool:
    """Whether the provider's server answers on a local port."""
    import requests

    path, key = PROBES[provider]
    try:
        with requests.Session() as session:
            # A proxy from the environment cannot reach the ports of this machine
            session.trust_env = False
            response = session.get(f"http://127.0.0.1:{port}{path}", timeout=2)
        # Other web servers may use the port, and many answer every path with a page
        content_type = response.headers.get("Content-Type", "")
        if response.status_code != 200 or not content_type.startswith("application/json"):
            return False
        # mlx_lm sends no body when there is no HuggingFace cache whose models it could list
        return not response.content or key in response.json()
    except (requests.RequestException, ValueError, TypeError):
        return False


def find_process(pid_file: Path, provider: str) -> psutil.Process | None:
    """Return the server a PID file names, or None if it is not running.

    PID files outlive a reboot, after which the PID may belong to anything. So the command
    line has to be that of the provider's server.
    """
    try:
        process = psutil.Process(int(pid_file.read_text()))
        command = " ".join(process.cmdline())
    except (OSError, ValueError, OverflowError, psutil.Error):
        return None
    return process if all(word in command for word in COMMAND_WORDS[provider]) else None


def stop_from_pid_file(pid_file: Path, provider: str) -> bool:
    """Stop the server a PID file names, and remove the file.

    Returns:
        Whether a server was stopped. If not, the file was missing or stale.

    Raises:
        psutil.Error: The server could not be stopped; the file is kept.
    """
    process = find_process(pid_file, provider)
    if process:
        try:
            process.terminate()
            process.wait(STOP_TIMEOUT)
        except psutil.NoSuchProcess:
            pass
    pid_file.unlink(missing_ok=True)
    return process is not None
