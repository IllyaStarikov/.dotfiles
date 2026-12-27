#!/usr/bin/env zsh
# Test: src/zsh/completion-fix.zsh, which cleans up after a failed command.
#
# The cases stand in for zsh-autosuggestions. For each suggestion the plugin
# starts a process and reads its answer from a pipe. It keeps two variables,
# the pipe's file descriptor and the PID, and clears only the first one.
#
# The part that needs the line editor is in functional/zsh_test.zsh.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

describe "Zsh cleanup after a failed command"

test_failed_command_drops_a_pending_suggestion() {
  new_sandbox pending
  local output
  # The command after the cleanup must still be able to print errors.
  output="$(sandbox_zsh -ic '
    exec {pipe}</dev/null
    _ZSH_AUTOSUGGEST_ASYNC_FD=$pipe
    false
    _precmd_zle_state_prep
    print -r -- "RESULT variable ${_ZSH_AUTOSUGGEST_ASYNC_FD:-empty}"
    { true <&$pipe } 2>/dev/null && print "RESULT pipe open" || print "RESULT pipe closed"
    print -u2 "error after the cleanup"')"
  assert_contains "$output" "RESULT variable empty"
  assert_contains "$output" "RESULT pipe closed"
  assert_equals "$(sandbox_errors)" "error after the cleanup"
}

test_failed_command_signals_no_process() {
  new_sandbox finished
  local output
  # The suggestion has arrived, so the PID may belong to another program by now.
  output="$(sandbox_zsh -ic '
    kill() { print -r -- "RESULT kill $*" }
    _ZSH_AUTOSUGGEST_ASYNC_FD= _ZSH_AUTOSUGGEST_CHILD_PID=99999
    false
    _precmd_zle_state_prep
    print -r -- "RESULT failed $_LAST_CMD_FAILED"')"
  assert_contains "$output" "RESULT failed 1"
  assert_not_contains "$output" "RESULT kill"
}

test_successful_command_keeps_a_pending_suggestion() {
  new_sandbox success
  assert_contains "$(sandbox_zsh -ic '
    exec {pipe}</dev/null
    _ZSH_AUTOSUGGEST_ASYNC_FD=$pipe
    true
    _precmd_zle_state_prep
    { true <&$_ZSH_AUTOSUGGEST_ASYNC_FD } 2>/dev/null && print "RESULT pipe open"')" \
    "RESULT pipe open"
}

# The cases above call the function themselves. Here the shell has to do it, before a prompt.
test_prompt_cleans_up_after_a_failed_command() {
  new_sandbox prompt
  local output
  output="$(sandbox_env "$ZSH_BIN" -is 2>"$SANDBOX/stderr" <<'COMMANDS'
exec {pipe}</dev/null
_ZSH_AUTOSUGGEST_ASYNC_FD=$pipe
true
print -r -- "RESULT after true: ${_ZSH_AUTOSUGGEST_ASYNC_FD:+pending}"
false
print -r -- "RESULT after false: ${_ZSH_AUTOSUGGEST_ASYNC_FD:-empty}"
COMMANDS
)"
  assert_contains "$output" "RESULT after true: pending"
  assert_contains "$output" "RESULT after false: empty"
}

run_test_functions
run_tests
