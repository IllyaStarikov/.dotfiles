"""
Shared offline test doubles for the cortex test suite.

No test in this suite may touch the network: providers are faked in-memory and
aiohttp sessions are replaced with canned responses.
"""

import atexit
import contextlib
import functools
import os
import shutil
import tempfile
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock

from cortex.providers import BaseProvider, ModelCapability, ModelInfo
from cortex.system_utils import PerformanceTier, SystemInfo, SystemType

STAND_IN = Path(__file__).resolve().parents[3] / "test" / "lib" / "stand_in.sh"


@functools.lru_cache(maxsize=None)
def copy_of_stand_in():
    """Return a read-only copy of stand_in.sh, which is removed when Python ends."""
    directory = tempfile.mkdtemp()
    atexit.register(shutil.rmtree, directory)
    program = Path(directory) / "stand_in"
    shutil.copyfile(STAND_IN, program)
    program.chmod(0o555)
    return program


def stand_in(path, script):
    """Put a program at path that runs a script (bash), and return the path.

    It is a link to one program that all stand-ins share, because macOS checks every new
    executable when it is first started. That can take seconds. See test/lib/stand_in.sh.
    The program is a copy, so that no write through a link can reach the checkout: the copy of
    test/runner.zsh, or one of this process when the tests run without it.
    """
    program = os.environ.get("TEST_STAND_IN", "")
    if not os.access(program, os.X_OK):
        program = copy_of_stand_in()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.with_name(f"{path.name}.sh").write_text(script)
    path.unlink(missing_ok=True)
    path.symlink_to(program)
    return path


@contextlib.contextmanager
def temporary_cwd():
    """Run a block in a new directory, which is removed afterwards."""
    before = os.getcwd()
    with tempfile.TemporaryDirectory() as tmp:
        os.chdir(tmp)
        try:
            yield
        finally:
            os.chdir(before)


def make_model(model_id, provider, capabilities=None, ram_gb=2.0, online=False):
    """Build a ModelInfo with sensible defaults for tests."""
    return ModelInfo(
        id=model_id,
        name=model_id.split("/")[-1],
        provider=provider,
        size_gb=ram_gb / 1.2,
        ram_gb=ram_gb,
        context_window=8192,
        capabilities=capabilities or [ModelCapability.CHAT],
        online=online,
        open_source=not online,
        recommended_ram=int(ram_gb * 1.5),
    )


def make_system_info():
    """Build a SystemInfo for an M1 Max with 64GB RAM."""
    return SystemInfo(
        os_type=SystemType.MACOS_APPLE_SILICON,
        cpu_model="Apple M1 Max",
        cpu_cores=10,
        ram_gb=64.0,
        ram_available_gb=30.0,
        gpu_info="Apple M1 Max",
        gpu_memory_gb=48.0,
        performance_tier=PerformanceTier.ULTRA,
        has_neural_engine=True,
        has_cuda=False,
        has_metal=True,
        platform_details={},
    )


class FakeProvider(BaseProvider):
    """Offline in-memory provider used to avoid any network calls."""

    def __init__(self, name, models, download_result=True):
        super().__init__({})
        self.name = name
        self._models = models
        self.download_result = download_result
        self.download_calls = []
        self.fetch_calls = 0

    async def fetch_models(self):
        self.fetch_calls += 1
        return self._models

    async def download_model(self, model_id, progress_callback=None):
        self.download_calls.append(model_id)
        self.progress_callback = progress_callback
        return self.download_result

    async def is_model_available(self, model_id):
        return any(m.id == model_id for m in self._models)


def make_response(status=200, json_data=None, text=""):
    """Build a fake aiohttp response object."""
    response = MagicMock()
    response.status = status
    response.json = AsyncMock(return_value=json_data)
    response.text = AsyncMock(return_value=text)
    return response


def make_cm(value):
    """Wrap a value in an async context manager mock."""
    cm = MagicMock()
    cm.__aenter__.return_value = value
    cm.__aexit__.return_value = False
    return cm


def make_session_class(session):
    """Return a mock class suitable for patching aiohttp.ClientSession."""
    return MagicMock(return_value=make_cm(session))


class FakeStreamContent:
    """Async iterator over canned byte lines, mimicking aiohttp response.content."""

    def __init__(self, lines):
        self._lines = list(lines)

    def __aiter__(self):
        return self

    async def __anext__(self):
        if not self._lines:
            raise StopAsyncIteration
        return self._lines.pop(0)
