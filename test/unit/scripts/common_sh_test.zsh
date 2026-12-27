#!/usr/bin/env zsh
# Behavioral tests for common.sh: source it and call what it defines.

export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"
source "$TEST_DIR/lib/test_helpers.zsh"

COMMON_LIB="$DOTFILES_DIR/src/scripts/common.sh"
WORK="$(mktemp -d "$TEST_TMP_DIR/common.XXXXXX")"

# Run code in a new zsh that has sourced common.sh and nothing else.
# Sets OUT, ERR and RC.
with_common() {
  env -i HOME="$WORK" ZDOTDIR="$WORK" TERM=xterm-256color PATH="$PATH" \
    zsh -c 'source "$1" || exit 99; eval "$2"' zsh "$COMMON_LIB" "$1" \
    >"$WORK/out" 2>"$WORK/err" </dev/null
  RC=$?
  OUT="$(<$WORK/out)"
  ERR="$(<$WORK/err)"
}

test_print_color_prints_the_message() {
  with_common 'print_color green "all good"'
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$OUT" "all good" "There should be no color codes in a file"
  assert_empty "$ERR"
}

test_print_color_requires_a_message() {
  with_common 'print_color green'
  assert_failure "$RC"
  assert_contains "$ERR" "message required"
}

test_has_command() {
  with_common 'has_command ls'
  assert_equals "$RC" 0 "ls exists"
  with_common 'has_command no-such-command-here'
  assert_failure "$RC" "no-such-command-here does not exist"
}

test_platform_command_picks_the_branch() {
  local call='platform_command "echo on mac" "echo on linux" "echo elsewhere"'
  with_common "get_os() { echo macos }; $call"
  assert_equals "$OUT" "on mac"
  with_common "get_os() { echo linux }; $call"
  assert_equals "$OUT" "on linux"
  with_common "get_os() { echo plan9 }; $call"
  assert_equals "$OUT" "elsewhere"
}

test_platform_command_falls_back_when_a_branch_is_empty() {
  with_common 'get_os() { echo macos }; platform_command "" "echo on linux" "echo elsewhere"'
  assert_equals "$OUT" "elsewhere"
}

run_test_functions
rm -rf "$WORK"
run_tests
