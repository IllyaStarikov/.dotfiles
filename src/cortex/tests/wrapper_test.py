"""
Tests for src/scripts/cortex, the command that starts the CLI.

They run the script with a private home and stand-in interpreters.
"""

import shutil
import site
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

DOTFILES = Path(__file__).resolve().parents[3]
WRAPPER = DOTFILES / "src" / "scripts" / "cortex"
ZSH = shutil.which("zsh")


@unittest.skipUnless(ZSH, "zsh is not installed")
class TestWrapper(unittest.TestCase):
    """Test which interpreter runs cortex, and what happens when it cannot."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.home = self.tmp / "home"
        self.project = self.tmp / "project"
        self.bin = self.tmp / "bin"
        for directory in (self.home, self.project, self.bin):
            directory.mkdir()
        (self.bin / "zsh").symlink_to(ZSH)

    def add_python(self, path, body):
        """Write a stand-in interpreter."""
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"#!/bin/sh\n{body}\n")
        path.chmod(0o755)
        return path

    def add_pyenv(self, root, version_file):
        """Write a pyenv whose python3 prints the version it was asked for."""
        self.add_python(root / "shims" / "python3", 'echo "version=${PYENV_VERSION-unset}"')
        if version_file is not None:
            (root / "version").write_text(version_file)

    def run_wrapper(self, *args, **env):
        """Run the script in the project directory."""
        return subprocess.run(
            [str(WRAPPER), *args],
            cwd=self.project,
            env={
                "HOME": str(self.home),
                "DOTFILES": str(DOTFILES),
                "PATH": f"{self.bin}:/usr/bin:/bin",
                "PYTHONDONTWRITEBYTECODE": "1",
                # The packages may be installed for the user, whose home is not HOME here
                "PYTHONUSERBASE": site.getuserbase(),
                **env,
            },
            capture_output=True,
            text=True,
            timeout=60,
        )

    def test_runs_the_cli_with_its_arguments(self):
        """The real CLI gets the arguments, and calls itself cortex."""
        self.add_python(self.bin / "python3", f'exec "{sys.executable}" "$@"')

        result = self.run_wrapper("model", "--help")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(result.stdout.startswith("Usage: cortex model "), result.stdout)

    def test_modules_of_the_project_are_not_imported(self):
        """A file in the current directory never replaces a dependency."""
        self.add_python(self.bin / "python3", f'exec "{sys.executable}" "$@"')
        (self.project / "yaml.py").write_text("raise SystemExit('imported from the project')\n")

        result = self.run_wrapper("--help")

        self.assertEqual(result.returncode, 0, result.stderr)

    def test_missing_dependencies(self):
        """An interpreter without the packages gives one line that says what to run."""
        # -S leaves out site-packages
        self.add_python(self.bin / "python3", f'exec "{sys.executable}" -S "$@"')

        result = self.run_wrapper("--help")

        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertEqual(len(result.stderr.splitlines()), 1, result.stderr)
        self.assertIn(f"{sys.executable} -m pip install -e {DOTFILES}/src/cortex", result.stderr)

    def test_dotfiles_default_to_the_home_directory(self):
        """Without DOTFILES the package is the one in ~/.dotfiles."""
        self.add_python(self.bin / "python3", 'echo "$DOTFILES $PYTHONPATH"')

        result = self.run_wrapper(DOTFILES="")

        root = self.home / ".dotfiles"
        self.assertEqual(result.stdout, f"{root} {root}/src/cortex\n", result.stderr)

    def test_global_pyenv_version_wins(self):
        """Neither a .python-version file nor PYENV_VERSION picks the interpreter."""
        (self.project / ".python-version").write_text("3.0.1\n")
        for content, expected in (
            ("3.0.9\n", "3.0.9"),
            ("# comment\n\n3.0.9 # why\n2.7.9\n", "3.0.9:2.7.9"),
            ("3.0.9", "3.0.9"),
            # Without a global version the choice stays with pyenv
            ("", "3.0.2"),
            (None, "3.0.2"),
        ):
            with self.subTest(content=content):
                root = self.home / ".pyenv"
                shutil.rmtree(root, ignore_errors=True)
                self.add_pyenv(root, content)

                result = self.run_wrapper(PYENV_VERSION="3.0.2")

                self.assertEqual(result.stdout, f"version={expected}\n", result.stderr)

    def test_pyenv_root_is_respected(self):
        """A pyenv outside the home directory is used too."""
        root = self.tmp / "pyenv"
        self.add_pyenv(root, "3.0.9\n")

        result = self.run_wrapper(PYENV_ROOT=str(root), PYENV_VERSION="3.0.2")

        self.assertEqual(result.stdout, "version=3.0.9\n", result.stderr)

    def test_cortex_python_overrides_pyenv(self):
        """CORTEX_PYTHON names the interpreter to use."""
        self.add_pyenv(self.home / ".pyenv", "3.0.9\n")
        python = self.add_python(self.tmp / "my venv" / "python", "echo chosen")

        result = self.run_wrapper(CORTEX_PYTHON=str(python))

        self.assertEqual(result.stdout, "chosen\n", result.stderr)

        result = self.run_wrapper(CORTEX_PYTHON=str(self.tmp / "missing"))

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CORTEX_PYTHON", result.stderr)


if __name__ == "__main__":
    unittest.main()
