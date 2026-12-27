#!/usr/bin/env zsh
# Behavioral tests for src/scripts/cortex, the command that starts the cortex package.
# They need neither Python nor its packages: a stand-in python3 records how it is called.
# What the real interpreter does with the script is covered by src/cortex/tests/wrapper_test.py.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

CORTEX="$DOTFILES_DIR/src/scripts/cortex"
SANDBOX="${TEST_TMP_DIR:A}/cortex_wrapper"
mkdir -p "$SANDBOX/bin" "$SANDBOX/empty" "$SANDBOX/home"
ln -sf "$(whence -p zsh)" "$SANDBOX/bin/zsh"
ln -sf "$(whence -p zsh)" "$SANDBOX/empty/zsh"

cat >"$SANDBOX/bin/python3" <<'PYTHON'
#!/bin/sh
echo "path=$PYTHONPATH"
shift 2
for argument; do echo "argument=$argument"; done
exit 7
PYTHON
chmod +x "$SANDBOX/bin/python3"

# Run the script with a private home and only the given directory in PATH.
# Usage: run_cortex <PATH> <PYTHONPATH> [argument...]
run_cortex() {
  local search_path="$1" python_path="$2"
  shift 2
  /usr/bin/env -i HOME="$SANDBOX/home" DOTFILES="$DOTFILES_DIR" PATH="$search_path" \
    PYTHONPATH="$python_path" "$CORTEX" "$@" 2>&1
}

test_arguments_and_exit_status_pass_through() {
  local output
  output="$(run_cortex "$SANDBOX/bin" "" chat "two words" --system "")"
  assert_equals $? 7 "the status should be that of the interpreter"
  assert_equals "$output" "path=$DOTFILES_DIR/src/cortex
argument=chat
argument=two words
argument=--system
argument="
}

test_pythonpath_of_the_caller_is_kept() {
  local output
  output="$(run_cortex "$SANDBOX/bin" /elsewhere)"
  assert_equals "$output" "path=$DOTFILES_DIR/src/cortex:/elsewhere"
}

test_missing_python_is_an_error() {
  local output
  output="$(run_cortex "$SANDBOX/empty" "")"
  assert_equals $? 1
  assert_contains "$output" "Python not found"
}

run_test_functions
run_tests
