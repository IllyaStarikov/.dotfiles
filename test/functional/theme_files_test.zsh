#!/usr/bin/env zsh
# The committed theme files must be what the generator writes from colors.json
# and the templates. A file edited by hand would be lost on the next run.

export TEST_DIR="${TEST_DIR:-${0:A:h}/..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Generated theme files"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq is not installed"
  exit 77
fi

test_committed_files_match_the_generator() {
  local output rc=0
  output="$(HOME="$TEST_TMP_DIR" "$DOTFILES_DIR/src/theme/regenerate-all.sh" --check 2>&1)" \
    || rc=$?
  assert_equals "$rc" 0 "Run src/theme/regenerate-all.sh. Out of date: $output"
}

run_test_functions
run_tests
