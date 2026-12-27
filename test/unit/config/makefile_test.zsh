#!/usr/bin/env zsh
# Unit tests for the Makefile
#
# Runs its targets in a directory where every script of this repo that a target may start is a
# stand-in, which only records its arguments.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

command -v make >/dev/null || skip_file "make is not installed"
[[ -x /bin/zsh ]] || skip_file "the Makefile needs /bin/zsh"

readonly WORK="${TEST_TMP_DIR:A}/repo"
readonly CALLS="$WORK/calls"

setup_repo() {
  local file
  mkdir -p "$WORK"
  cp "$DOTFILES_DIR/Makefile" "$WORK/"
  for file in "$DOTFILES_DIR"/{src/{scripts,setup},test,test/smoke}/*(.x); do
    file="$WORK/${file#$DOTFILES_DIR/}"
    mkdir -p "${file:h}"
    print -r -- '#!/bin/sh
echo "${0##*/} $*" >>'"${(q)CALLS}" >"$file"
    chmod +x "$file"
  done
}

# Run a target. Sets RC, OUT and CALLED, the script that it started and its arguments.
run_target() {
  : >"$CALLS"
  OUT="$(make -C "$WORK" "$1" 2>&1 </dev/null)"
  RC=$?
  CALLED="$(<"$CALLS")"
}

test_every_target_in_the_help_starts_a_script() {
  local target
  local -a targets
  targets=(${(f)"$(make -s -C "$WORK" help | sed -nE 's/^ +make ([a-z-]+) .*/\1/p')"})
  assert_greater_than "${#targets}" 8 "targets in the help"
  for target in "${targets[@]}"; do
    run_target "$target"
    assert_equals "$RC" 0 "make $target: $OUT"
    assert_not_empty "$CALLED" "make $target starts nothing"
  done
}

# Without an option, theme opens a picker when it is started from a terminal.
test_theme_follows_the_appearance_of_macos() {
  run_target theme
  assert_equals "$CALLED" "theme --auto"
}

setup_repo
run_test_functions
run_tests
