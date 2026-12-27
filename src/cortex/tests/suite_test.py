"""
Tests for the suite itself, and for the documents and the metadata of the package.
"""

import ast
import importlib.util
import re
import subprocess
import sys
import tempfile
import unittest
from fnmatch import fnmatch
from pathlib import Path

from cortex.cli import cli

import cortex

TESTS_DIR = Path(__file__).resolve().parent
ROOT = TESTS_DIR.parent
WRAPPER = ROOT.parent / "scripts" / "cortex"

# Not tests, but used by them
HELPERS = ("__init__.py", "fakes.py")

# What pytest collects when nothing is configured
COLLECTED = ("test_*.py", "*_test.py")


class TestSuite(unittest.TestCase):
    """Test that no test file is left out."""

    def test_every_test_file_is_collected(self):
        """A file with another name would never run."""
        files = [path for path in TESTS_DIR.rglob("*.py") if path.name not in HELPERS]
        ignored = [p.name for p in files if not any(fnmatch(p.name, c) for c in COLLECTED)]

        self.assertIn(Path(__file__).resolve(), files)
        self.assertEqual(ignored, [])

    def test_every_test_file_is_in_the_readme(self):
        """The list of test files matches the directory."""
        listed = re.findall(r"^- `(\w+\.py)`", (TESTS_DIR / "README.md").read_text(), re.M)

        self.assertEqual(sorted(listed), sorted(p.name for p in TESTS_DIR.glob("*_test.py")))


class TestDocuments(unittest.TestCase):
    """Test what the documents say about the commands."""

    def test_documented_commands_exist(self):
        """Every command line in a code block or in the script's header names a real command."""
        repo = ROOT.parent.parent
        documents = (
            ROOT / "README.md",
            ROOT / "cortex" / "README.md",
            WRAPPER,
            repo / "CLAUDE.md",
            repo / "doc" / "guides" / "editor" / "cortex.md",
        )
        for document in documents:
            # Matches a missing command too, with which cortex only prints its help
            line = r"^(?:#   )?cortex(?! +-)(?: +([a-z]*).*)?$"
            named = re.findall(line, document.read_text(), re.M)
            with self.subTest(document=document):
                self.assertIn("status", named)
                self.assertEqual(set(named) - set(cli.commands), set())

    def test_every_command_is_documented(self):
        """The lists of commands in the README and in the guide are complete."""
        section = (ROOT / "README.md").read_text().split("\n## Commands\n")[1].split("\n## ")[0]
        guide = (ROOT.parent.parent / "doc" / "guides" / "editor" / "cortex.md").read_text()
        # start and stop share an item
        items = re.findall(r"^- `([a-z/]+)", section, re.M)
        for document, named in (
            ("README", {name for item in items for name in item.split("/")}),
            ("guide", set(re.findall(r"^\| `cortex ([a-z]+)", guide, re.M))),
        ):
            with self.subTest(document=document):
                self.assertEqual(set(cli.commands) - named, set())


class TestPackage(unittest.TestCase):
    """Test what is in the package and what setup.py installs."""

    def test_every_definition_is_used(self):
        """A function or class that only tests mention is left over from a change."""
        defined, used = set(), set()
        for path in (ROOT / "cortex").rglob("*.py"):
            for node in ast.walk(ast.parse(path.read_bytes())):
                if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                    defined.add(node.name)
                elif isinstance(node, ast.Attribute):
                    used.add(node.attr)
                elif isinstance(node, ast.Name):
                    used.add(node.id)
        commands = {command.callback.__name__ for command in cli.commands.values()}
        self.assertTrue(commands < defined)
        # Python itself calls methods such as __init__
        unused = {name for name in defined - used - commands if not name.startswith("__")}
        self.assertEqual(unused, set())

    @unittest.skipUnless(importlib.util.find_spec("setuptools"), "setuptools is not installed")
    def test_metadata(self):
        """Only the cortex package is installed, with the version it reports."""
        with tempfile.TemporaryDirectory() as tmp:
            command = [sys.executable, "setup.py", "-q", "egg_info", "--egg-base", tmp]
            subprocess.run(command, cwd=ROOT, check=True, capture_output=True, timeout=60)
            (info,) = Path(tmp).glob("*.egg-info")
            top_level = (info / "top_level.txt").read_text().split()
            sources = (info / "SOURCES.txt").read_text().split()
            metadata = (info / "PKG-INFO").read_text()
            requires = (info / "requires.txt").read_text()

        self.assertEqual(top_level, ["cortex"])
        self.assertIn("cortex/providers/mlx.py", sources)
        self.assertRegex(metadata, rf"(?m)^Version: {re.escape(cortex.__version__)}$")
        # Without it this test is skipped in an environment made for the tests
        self.assertIn("setuptools", requires.split("[dev]")[1].split("[")[0])


if __name__ == "__main__":
    unittest.main()
