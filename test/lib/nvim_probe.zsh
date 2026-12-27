#!/usr/bin/env zsh
# Helper for tests that run each case in a new `nvim --clean`, which quits when the case is done.
#
# Usage: source it after test_helpers.zsh and set SANDBOX to a directory of the test. Then write
# "$SANDBOX/harness.lua", which prepares Neovim, runs "$CASE_DIR/case.lua", writes what that returns
# to "$CASE_DIR/result" and quits. A case can use:
#   probe <<<'return vim.fn.getline(1)'
#   assert_equals "$REPLY" "expected"

# Run the Lua chunk on stdin with the harness. $REPLY is what it returns, or the output of Neovim
# when there is no result, and then also why Neovim ended, unless it quit normally: a crash
# prints nothing.
# PROBE_LIMIT is the time in seconds that Neovim gets, 20 without it. A case that waits longer for
# something sets one above all its waits, so that it can still say what it was waiting for.
probe() {
  local case_dir limit="${PROBE_LIMIT:-20}"
  local -i code
  case_dir="$(mktemp -d "$SANDBOX/case.XXXXXX")" || return 1
  cat >"$case_dir/case.lua"
  CASE_DIR="$case_dir" timeout "$limit" nvim --clean --headless -i NONE \
    -c "luafile $SANDBOX/harness.lua" >"$case_dir/output" 2>&1 </dev/null
  code=$?
  if [[ -e "$case_dir/result" ]]; then
    REPLY="$(<"$case_dir/result")"
    return
  fi
  REPLY="$(<"$case_dir/output")"
  # Neovim prints no newline after its last message.
  (( code != 0 )) && [[ -n "$REPLY" ]] && REPLY+=$'\n'
  case "$code" in
    0) ;;
    124) REPLY+="Neovim was stopped after $limit seconds" ;;
    *) REPLY+="Neovim ended with status $code" ;;
  esac
}
