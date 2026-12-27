#!/usr/bin/env zsh
# Run code in a clean zsh, away from the variables and functions of the test.
#
#   source "$TEST_DIR/lib/child_zsh.zsh"    # after test_helpers.zsh
#   run_child 'source $LIB/init.zsh; die 2 "bad flag"' LOG_LEVEL=DEBUG
#   assert_equals "$RC" 2 && assert_empty "$OUT" && assert_contains "$ERR" "bad flag"

# Usage: run_child <code> [NAME=value]...
# Sets RC, OUT and ERR. The code finds src/lib in $LIB. It runs from a script file, as in
# the callers of the library: `zsh -c` can report success for an error that ends a script.
run_child() {
  print -r -- "$1" >"$TEST_TMP_DIR/child.zsh"
  RC=0
  env -i PATH="$PATH" HOME="$TEST_TMP_DIR" LIB="$DOTFILES_DIR/src/lib" "${@:2}" \
    zsh -f "$TEST_TMP_DIR/child.zsh" </dev/null \
    >"$TEST_TMP_DIR/child.out" 2>"$TEST_TMP_DIR/child.err" || RC=$?
  OUT="$(<"$TEST_TMP_DIR/child.out")"
  ERR="$(<"$TEST_TMP_DIR/child.err")"
}
