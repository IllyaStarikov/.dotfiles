#!/usr/bin/env zsh
# Tests for the `theme` wrapper: it finds the theme switcher and hands over to
# it. The switcher is a stand-in here, so no theme is ever switched.

source "$(dirname "$0")/../../lib/test_helpers.zsh"

THEME_SCRIPT="$DOTFILES_DIR/src/scripts/theme"
WORK="$(mktemp -d "$TEST_TMP_DIR/theme_wrapper.XXXXXX")" || exit 1

mkdir -p "$WORK/dotfiles/src/theme" "$WORK/empty" "$WORK/bin"
print -r -- '#!/bin/sh
printf "<%s>" "$@"
exit 3' >"$WORK/dotfiles/src/theme/switch-theme.sh"
chmod +x "$WORK/dotfiles/src/theme/switch-theme.sh"

test_forwards_arguments_and_status() {
  local output rc=0
  output="$(DOTFILES="$WORK/dotfiles" "$THEME_SCRIPT" --local "two words" day 2>&1)" || rc=$?
  assert_equals "$output" "<--local><two words><day>" "Arguments should arrive unchanged"
  assert_equals "$rc" 3 "Should return the exit status of the switcher"
}

# When the repo is not in ~/.dotfiles, the switcher is next to the script itself. ~/.scripts is
# a link to its directory, and the script can be linked from a directory in PATH as well.
test_finds_the_switcher_through_a_symlink() {
  mkdir -p "$WORK/dotfiles/src/scripts" "$WORK/links"
  cp "$THEME_SCRIPT" "$WORK/dotfiles/src/scripts/theme"
  ln -s "$WORK/dotfiles/src/scripts/theme" "$WORK/links/theme"
  ln -s "$WORK/dotfiles/src/scripts" "$WORK/links/scripts"
  local link output
  for link in theme scripts/theme; do
    output="$(DOTFILES="$WORK/empty" "$WORK/links/$link" day 2>&1)"
    assert_equals "$output" "<day>" "Started through $link"
  done
}

test_reports_a_missing_switcher() {
  # A copy outside the repo has no switcher next to it to fall back on.
  cp "$THEME_SCRIPT" "$WORK/bin/theme"
  local output rc=0
  output="$(DOTFILES="$WORK/empty" "$WORK/bin/theme" day 2>&1)" || rc=$?
  assert_failure "$rc" "Should fail without a switcher"
  assert_contains "$output" "Theme switcher not found"
}

run_test_functions
rm -rf "$WORK"
run_tests
