#!/usr/bin/env zsh
# Tests of test/lib/nvim_probe.zsh: what a case gets when Neovim ends without a result. A stand-in
# plays Neovim, so this needs none.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_probe.zsh"

SANDBOX="$TEST_TMP_DIR"
mkdir "$SANDBOX/bin"
path=("$SANDBOX/bin" $path)

test_a_case_gets_the_result() {
  stand_in "$SANDBOX/bin/nvim" <<<'echo noise; cat "$CASE_DIR/case.lua" >"$CASE_DIR/result"'
  probe <<<'return 1'
  assert_equals "$REPLY" "return 1"
}

# A crash writes nothing at all, and an empty text would not say that there was one.
test_a_crash_is_named() {
  stand_in "$SANDBOX/bin/nvim" <<<'exit 139'
  probe <<<''
  assert_equals "$REPLY" "Neovim ended with status 139"
}

test_the_status_follows_the_output() {
  stand_in "$SANDBOX/bin/nvim" <<<'printf "E1: some error" >&2; exit 1'
  probe <<<''
  assert_equals "$REPLY" "E1: some error"$'\n'"Neovim ended with status 1"
}

test_a_normal_end_without_a_result_leaves_the_output() {
  stand_in "$SANDBOX/bin/nvim" <<<'echo "some message"'
  probe <<<''
  assert_equals "$REPLY" "some message"
}

test_a_case_that_hangs_is_stopped_and_named() {
  stand_in "$SANDBOX/bin/nvim" <<<'exec sleep 30'
  PROBE_LIMIT=0.2 probe <<<''
  assert_equals "$REPLY" "Neovim was stopped after 0.2 seconds"
}

run_test_functions
run_tests
