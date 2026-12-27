#!/usr/bin/env zsh
# Behavioral tests for common.sh: source it and call what it defines.

export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"
source "$TEST_DIR/lib/test_helpers.zsh"

COMMON_LIB="$DOTFILES_DIR/src/scripts/common.sh"
WORK="$(mktemp -d "$TEST_TMP_DIR/common.XXXXXX")"

# Run code in a new zsh that has sourced common.sh and nothing else.
# Usage: with_common <code> [NAME=value]...   Sets OUT, ERR and RC.
with_common() {
  env -i HOME="$WORK" ZDOTDIR="$WORK" TERM=xterm-256color PATH="$PATH" "${@:2}" \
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

# A script in a second checkout must not run the library of ~/.dotfiles, which is
# what interactive shells export DOTFILES for.
test_loads_the_library_of_its_own_checkout() {
  local COMMON_LIB="$WORK/checkout/src/scripts/common.sh"
  mkdir -p "${COMMON_LIB:h}"
  cp "$DOTFILES_DIR/src/scripts/common.sh" "$COMMON_LIB"
  cp -R "$DOTFILES_DIR/src/lib" "$WORK/checkout/src/"

  with_common 'print -r -- "$LIB_DIR"' DOTFILES="$DOTFILES_DIR"
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$OUT" "${WORK:A}/checkout/src/lib"
}

# symlinks.sh links common.sh into ~/.local/bin, next to the scripts that source it.
test_finds_the_library_through_a_symlink() {
  local COMMON_LIB="$WORK/bin/common.sh"
  mkdir -p "${COMMON_LIB:h}"
  ln -s "$DOTFILES_DIR/src/scripts/common.sh" "$COMMON_LIB"

  with_common 'print -r -- "$LIB_DIR"'
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$OUT" "${DOTFILES_DIR:A}/src/lib"
}

test_dotfiles_defaults_to_the_checkout() {
  with_common 'print -r -- "$DOTFILES"'
  assert_equals "$OUT" "${DOTFILES_DIR:A}"
}

test_dotfiles_is_kept_when_set() {
  with_common 'print -r -- "$DOTFILES"' DOTFILES="$WORK"
  assert_equals "$OUT" "$WORK"
}

run_test_functions
rm -rf "$WORK"
run_tests
