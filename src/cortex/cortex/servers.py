"""
Local model server processes: probing, finding and stopping them.
"""

from __future__ import annotations

import socket
from pathlib import Path

import psutil

# What a server answers with status 200 once it is up
PROBE_PATHS = {"mlx": "/v1/models", "ollama": "/api/tags"}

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

    try:
        url = f"http://127.0.0.1:{port}{PROBE_PATHS[provider]}"
        with requests.Session() as session:
            # A proxy from the environment cannot reach the ports of this machine
            session.trust_env = False
            return session.get(url, timeout=2).status_code == 200
    except requests.RequestException:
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
