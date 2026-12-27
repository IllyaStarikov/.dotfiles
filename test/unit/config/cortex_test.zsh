#!/usr/bin/env zsh
# Unit tests for the cortex package: every file parses, and its own pytest suite passes.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

CORTEX_DIR="$DOTFILES_DIR/src/cortex"

if ! command -v python3 >/dev/null 2>&1; then
  skip_file "python3 is not installed"
fi

# Keeps __pycache__ out of the checkout
export PYTHONDONTWRITEBYTECODE=1

# Needs no packages, so this runs where the suite below cannot.
test_python_files_parse() {
  local output
  output="$(
    python3 - "$CORTEX_DIR" 2>&1 <<'PYTHON'
import ast
import pathlib
import sys

files = sorted(pathlib.Path(sys.argv[1]).rglob("*.py"))
broken = []
for path in files:
    try:
        ast.parse(path.read_bytes(), str(path))
    except SyntaxError as error:
        broken.append(f"{path}:{error.lineno}: {error.msg}")
if not any(path.parent.name == "providers" for path in files):
    broken.append("no provider found")
sys.exit("\n".join(broken) or 0)
PYTHON
  )"
  assert_success $? "$output"
}

test_pytest_suite() {
  local missing output
  # The last line of a traceback names the package
  if ! missing="$(python3 -c 'import aiohttp, click, psutil, pytest, requests, rich, yaml' 2>&1)"
  then
    skip "python3 lacks a package of src/cortex/setup.py[dev]: ${missing##*$'\n'}"
    return 0
  fi

  output="$(cd "$CORTEX_DIR" && python3 -m pytest tests -q -p no:cacheprovider </dev/null 2>&1)"
  assert_success $? "$(print -r -- "$output" | tail -n 40)"
}

run_test_functions
run_tests
