#!/usr/bin/env zsh
# Shared test helpers and utilities

# Ensure we have required variables
: "${DOTFILES_DIR:?"DOTFILES_DIR must be set"}"
: "${TEST_TMP_DIR:?"TEST_TMP_DIR must be set"}"

# Load library for colors (provides $RED, $GREEN, $BLUE, $YELLOW, $CYAN, $NC)
# Use DOTFILES_DIR since init.zsh needs DOTFILES
export DOTFILES="${DOTFILES_DIR}"
source "${DOTFILES}/src/lib/init.zsh" 2>/dev/null || {
  # Fallback colors if library not available
  : ${RED:='\033[0;31m'}
  : ${GREEN:='\033[0;32m'}
  : ${BLUE:='\033[0;34m'}
  : ${YELLOW:='\033[1;33m'}
  : ${CYAN:='\033[0;36m'}
  : ${NC:='\033[0m'}
}

# Initialize counters if not already set
: ${PASSED:=0}
: ${FAILED:=0}
: ${SKIPPED:=0}

# Why checks were skipped, as "test case: reason". The runner lists these.
(( ${+SKIP_REASONS} )) || typeset -ga SKIP_REASONS=()
: ${__CURRENT_TEST_CASE:=}

# Test framework functions
test_case() {
  __CURRENT_TEST_CASE="$1"
  echo -e "${BLUE}▶${NC} $1"
}

pass() {
  echo -e "  ${GREEN}✓ PASSED${NC}"
  : $((PASSED++)) # Use : to avoid set -e failure when PASSED=0
  return 0
}

# Record a failure. The message is printed as it is, followed by the line of
# the test file that failed.
fail() {
  local frame location=""
  # The first caller outside this directory is the test itself.
  for frame in "${funcfiletrace[@]}"; do
    [[ "$frame" == */lib/(test_helpers|framework).zsh:* ]] && continue
    location="$frame"
    break
  done

  echo -en "  ${RED}✗ FAILED${NC}: "
  print -r -- "${1:-Test failed}"
  [[ -n "$location" ]] && print -r -- "    at ${location#$DOTFILES_DIR/}"
  : $((FAILED++)) # Use : to avoid set -e failure when FAILED=0
  return 1
}

skip() {
  local reason="${1:-Not applicable}"
  echo -e "  ${YELLOW}⚠ SKIPPED${NC}: $reason"
  SKIP_REASONS+=("${__CURRENT_TEST_CASE:+$__CURRENT_TEST_CASE: }$reason")
  : $((SKIPPED++)) # Use : to avoid set -e failure when SKIPPED=0
  return 0
}

# True when lazy.nvim (and therefore the plugin stack) is synced on this
# machine. CI never installs plugins by design (see CLAUDE.md: plugin
# auto-install times out in the Docker harness), so runtime checks that need
# a working plugin stack must skip when this returns non-zero - a plugin-less
# nvim boots with "Plugin X is not installed" errors that pollute stderr and
# abort autocmd chains nondeterministically.
nvim_plugins_synced() {
  local lazy_root="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
  # lazy.nvim alone does NOT count: CI clones the manager itself (test.yml
  # setup step) and the config self-bootstraps it on first boot, while the
  # actual plugin stack stays uninstalled. Require real plugins too —
  # tokyonight (priority-loaded) AND blink.cmp (completion stack): the e2e
  # Docker images carry tokyonight but not the full stack, and the
  # LSP/completion tests hard-fail with "Plugin blink.cmp is not installed"
  # when this gate lets a partial install through.
  [[ -d "$lazy_root/lazy.nvim" && -d "$lazy_root/tokyonight.nvim" && -d "$lazy_root/blink.cmp" ]]
}

# Timing helper
measure_time_ms() {
  local start=$(date +%s%N)
  eval "$1" >/dev/null 2>&1
  local end=$(date +%s%N)
  echo $(((end - start) / 1000000))
}

# Test suite functions for organization
describe() {
  echo -e "\n${CYAN}━━━ $1 ━━━${NC}"
}

it() {
  test_case "$1"
  return 0
}

# Mock framework
mock_command() {
  local cmd="$1"
  local return_value="${2:-0}"
  local output="${3:-}"

  eval "
  ${cmd}() {
    [[ -n \"$output\" ]] && echo \"$output\"
    return $return_value
  }
  export -f ${cmd}
  "
}

unmock_command() {
  local cmd="$1"
  unset -f "$cmd" 2>/dev/null || true
}

# Cleanup helper
cleanup_test() {
  # Remove any test artifacts
  if [[ -n "${TEST_TMP_DIR:-}" ]] && [[ -d "$TEST_TMP_DIR" ]]; then
    # Use find to avoid glob errors
    find "$TEST_TMP_DIR" -mindepth 1 -delete 2>/dev/null || true
  fi
}

# Setup helper
setup_test() {
  # Create clean test environment
  cleanup_test
  mkdir -p "$TEST_TMP_DIR"
}

# Keep theme switches away from the user's live setup. Call this before running
# `theme` or switch-theme.sh. A temporary XDG_CONFIG_HOME alone is not enough:
# the switcher also reloads the running tmux server and recolors the terminal.
sandbox_theme() {
  export HOME="$TEST_TMP_DIR/theme_home"
  export XDG_CONFIG_HOME="$HOME/.config"
  export XDG_CACHE_HOME="$HOME/.cache"
  export TMUX_TMPDIR="$HOME"  # no server here, so there is nothing to reload
  export THEME_TTY=/dev/null
  unset TMUX TMUX_PANE
  mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
}

# Run a command with timeout
run_with_timeout() {
  local timeout="$1"
  shift
  timeout "$timeout" "$@" 2>&1
}

# Parameterized test support
run_parameterized_test() {
  local test_name="$1"
  shift
  local params=("$@")

  for param in "${params[@]}"; do
    it "$test_name with $param" && {
      eval "$test_name \"$param\""
    }
  done
}

# Run individual test with description
run_test() {
  local description="$1"
  local test_function="$2"

  test_case "$description"
  if $test_function; then
    return 0
  else
    return 1
  fi
}

# Assertion helpers
#
# Every assertion takes an optional message as its last argument. A failure
# prints that message and then the values that were compared.

# Fail with the caller's message, if there is one, and the detail.
# Usage: _assertion_failed <message> <detail>
_assertion_failed() {
  local newline=$'\n'
  fail "${1:+$1$newline    }$2"
}

# Print the first 300 characters of a value.
_excerpt() {
  print -rn -- "${1[1,300]}"
  (( ${#1} > 300 )) && print -rn -- "... (${#1} characters)"
  return 0
}

# True for a decimal integer, which may be padded with blanks as `wc` does.
_is_integer() {
  [[ "$1" =~ '^[[:blank:]]*-?[0-9]+[[:blank:]]*$' ]]
}

assert_file_exists() {
  [[ -f "$1" ]] || _assertion_failed "${2:-}" "File does not exist: $1"
}

assert_file_executable() {
  [[ -x "$1" ]] || _assertion_failed "${2:-}" "File is not executable: $1"
}

assert_symlink_exists() {
  [[ -L "$1" ]] || _assertion_failed "${2:-}" "Symlink does not exist: $1"
}

assert_directory_exists() {
  [[ -d "$1" ]] || _assertion_failed "${2:-}" "Directory does not exist: $1"
}

assert_command_exists() {
  command -v "$1" &>/dev/null || _assertion_failed "${2:-}" "Command not found: $1"
}

assert_empty() {
  [[ -z "$1" ]] || _assertion_failed "${2:-}" "Value is not empty: $(_excerpt "$1")"
}

assert_not_empty() {
  [[ -n "$1" ]] || _assertion_failed "${2:-}" "Value is empty"
}

# Usage: assert_equals <actual> <expected> [message]
assert_equals() {
  [[ "$1" == "$2" ]] || _assertion_failed "${3:-}" "Expected '$2' but got '$1'"
}

assert_not_equals() {
  [[ "$1" != "$2" ]] || _assertion_failed "${3:-}" "Values should not be equal: $1"
}

# Numeric assertions reject operands that are not integers: zsh evaluates an
# empty string or an unset name as 0, which would let a broken probe pass.
assert_less_than() {
  if ! _is_integer "$1" || ! _is_integer "$2"; then
    _assertion_failed "${3:-}" "Not an integer: '$1' or '$2'"
  else
    [[ "$1" -lt "$2" ]] || _assertion_failed "${3:-}" "$1 is not less than $2"
  fi
}

assert_greater_than() {
  if ! _is_integer "$1" || ! _is_integer "$2"; then
    _assertion_failed "${3:-}" "Not an integer: '$1' or '$2'"
  else
    [[ "$1" -gt "$2" ]] || _assertion_failed "${3:-}" "$1 is not greater than $2"
  fi
}

# Usage: assert_success [exit code] [message]   (default: the last exit code)
assert_success() {
  local exit_code="${1-$?}"
  if ! _is_integer "$exit_code"; then
    _assertion_failed "${2:-}" "Not an exit code: '$exit_code'"
  else
    [[ "$exit_code" -eq 0 ]] \
      || _assertion_failed "${2:-}" "Command did not succeed (exit code: $exit_code)"
  fi
}

# Usage: assert_failure [exit code] [message]   (default: the last exit code)
assert_failure() {
  local exit_code="${1-$?}"
  if ! _is_integer "$exit_code"; then
    _assertion_failed "${2:-}" "Not an exit code: '$exit_code'"
  else
    [[ "$exit_code" -ne 0 ]] \
      || _assertion_failed "${2:-}" "Command succeeded but should have failed"
  fi
}

# Usage: assert_contains <text> <substring> [message]
assert_contains() {
  if [[ -z "$2" ]]; then
    _assertion_failed "${3:-}" "The text to look for is empty"
  elif [[ "$1" != *"$2"* ]]; then
    _assertion_failed "${3:-}" "expected to contain: $2"$'\n'"    actual: $(_excerpt "$1")"
  fi
}

assert_not_contains() {
  if [[ -z "$2" ]]; then
    _assertion_failed "${3:-}" "The text to look for is empty"
  elif [[ "$1" == *"$2"* ]]; then
    _assertion_failed "${3:-}" "expected not to contain: $2"$'\n'"    actual: $(_excerpt "$1")"
  fi
}

# Assert that a file's contents match a basic regex pattern (POSIX BRE).
# Usage: assert_file_contains <path> <pattern> [message]
# Note: uses BRE so `+` and `?` are literal; use `\+`, `\?`, `\|` for repetition
# and alternation, matching the convention used throughout the test suite.
assert_file_contains() {
  if [[ ! -f "$1" ]]; then
    _assertion_failed "${3:-}" "File does not exist: $1"
  else
    grep -q -- "$2" "$1" || _assertion_failed "${3:-}" "File '$1' should contain '$2'"
  fi
}

# Assert that a file is executable.
# Usage: assert_executable <path> [message]
assert_executable() {
  assert_file_executable "$@"
}

# Assert that a value matches a regex pattern.
# Usage: assert_match <value> <pattern> [message]
assert_match() {
  [[ "$1" =~ $2 ]] \
    || _assertion_failed "${3:-}" "Value '$(_excerpt "$1")' should match pattern '$2'"
}

# Print the totals and return 1 when a check failed or when there was none.
# This does not run anything: call run_test_functions first in a file that
# defines test_* functions and does not call them itself.
run_tests() {
  local total=$((PASSED + FAILED + SKIPPED))
  if (( total == 0 )); then
    fail "No checks ran in this file"
    total=1
  fi

  echo -e "\n${CYAN}━━━ Test Results ━━━${NC}"
  echo -e "${GREEN}Passed: $PASSED${NC}"
  [[ $FAILED -gt 0 ]] && echo -e "${RED}Failed: $FAILED${NC}"
  [[ $SKIPPED -gt 0 ]] && echo -e "${YELLOW}Skipped: $SKIPPED${NC}"
  echo -e "Total: $total"

  [[ $FAILED -eq 0 ]]
}

# Headless Neovim helper with timeout and error handling
nvim_headless() {
  local timeout=${2:-5000}
  local output

  output=$(timeout 10s nvim --headless --noplugin -u "$DOTFILES_DIR/src/neovim/init.lua" \
    -c "set noswapfile" \
    -c "$1" \
    -c "qa!" 2>&1)

  local exit_code=$?

  if [[ $exit_code -eq 124 ]]; then
    echo "TIMEOUT: Command took too long"
    return 1
  elif [[ $exit_code -ne 0 ]]; then
    echo "ERROR: Neovim exited with code $exit_code"
    echo "$output"
    return 1
  else
    echo "$output"
    return 0
  fi
}

# Wait for LSP to attach
wait_for_lsp() {
  local file=$1
  local timeout=${2:-5000}

  nvim_headless "
    edit $file
    lua vim.wait($timeout, function()
      return #vim.lsp.get_clients() > 0
    end)
    lua print(#vim.lsp.get_clients() > 0 and 'lsp-attached' or 'lsp-timeout')
  " $((timeout + 1000))
}

# Check if a command exists in Neovim
nvim_command_exists() {
  local cmd=$1
  nvim_headless "lua print(vim.fn.exists(':$cmd') > 0 and 'exists' or 'missing')"
}

# Check if a plugin is loaded
nvim_plugin_loaded() {
  local plugin=$1
  nvim_headless "
    lua vim.defer_fn(function()
      local lazy = require('lazy')
      local loaded = require('lazy.core.loader').is_loaded('$plugin')
      print(loaded and 'loaded' or 'not-loaded')
      vim.cmd('qa!')
    end, 2000)
  "
}

# Test keybinding exists
nvim_key_mapped() {
  local mode=$1
  local key=$2

  nvim_headless "
    lua local map = vim.fn.maparg('$key', '$mode')
    lua print(map ~= '' and 'mapped' or 'unmapped')
  "
}

# Test if a Neovim plugin is loaded
test_plugin_loaded() {
  local plugin=$1
  local module=${2:-$1}

  local result=$(nvim --headless -c "lua local ok = pcall(require, '$module'); print(ok and '✓' or '✗'); vim.cmd('qa!')" 2>&1 | grep -E '✓|✗' | head -1)

  if [[ "$result" == "✓" ]]; then
    echo "  ✓ $plugin loaded"
    return 0
  else
    echo "  ✗ $plugin not found"
    return 1
  fi
}

# Test if a Neovim command exists
test_command_exists() {
  local cmd=$1
  local result=$(nvim --headless -c "lua print(vim.fn.exists(':$cmd') > 0 and 'exists' or 'missing')" -c "qa!" 2>&1 | grep -E 'exists|missing' | head -1)

  if [[ "$result" == "exists" ]]; then
    echo "  ✓ $cmd command available"
    return 0
  else
    echo "  ✗ $cmd command not found"
    return 1
  fi
}

# Test suite: print a header and run each test function passed as an argument.
# Usage: test_suite "Suite Name" test_func1 test_func2 ...
test_suite() {
  local suite_name="$1"
  shift
  describe "$suite_name"
  local func
  for func in "$@"; do
    if (( $+functions[$func] )); then
      "$func"
    else
      fail "Test function not defined: $func"
    fi
  done
}

# Neovim test helper with expected output
nvim_test() {
  local test_name=$1
  local lua_code=$2
  local expected=${3:-}

  # Async tests schedule work via vim.defer_fn and call vim.cmd('qa!')
  # themselves when done; appending -c "qa!" here used to kill nvim before
  # any callback ran, so their output was ALWAYS empty. Only append the
  # quit for synchronous snippets that never quit on their own, and cap
  # runtime so a buggy async test cannot hang the suite.
  local -a quit_cmd=(-c "qa!")
  [[ "$lua_code" == *"qa!"* ]] && quit_cmd=()

  local output=$(timeout 30 nvim --headless -c "lua $lua_code" "${quit_cmd[@]}" 2>&1)

  if [[ -n "$expected" ]]; then
    if [[ "$output" == *"$expected"* ]]; then
      pass
      return 0
    else
      fail "Expected: $expected, Got: $output"
      return 1
    fi
  else
    # Just check for no errors
    if [[ "$output" == *"Error"* ]] || [[ "$output" == *"error"* ]]; then
      fail "Neovim error: $output"
      return 1
    else
      pass
      return 0
    fi
  fi
}

# Create a test file with content
create_test_file() {
  local filename=$1
  local content=$2

  cat >"$TEST_TMP_DIR/$filename" <<EOF
$content
EOF
}

# Run a command and check exit code
run_and_check() {
  local cmd=$1
  local expected_exit=${2:-0}

  eval "$cmd" >/dev/null 2>&1
  local actual_exit=$?

  if [[ $actual_exit -eq $expected_exit ]]; then
    return 0
  else
    echo "Expected exit code $expected_exit, got $actual_exit"
    return 1
  fi
}

# Check if a process is running
is_process_running() {
  local process=$1
  pgrep -f "$process" >/dev/null 2>&1
}

# Cleanup helper
cleanup_test_processes() {
  # Kill any leftover Neovim instances
  pkill -f "nvim.*--headless" 2>/dev/null || true

  # Kill test tmux sessions
  tmux kill-session -t test-session 2>/dev/null || true
}

# Setup test environment
setup_test_env() {
  # Ensure clean test directory
  rm -rf "$TEST_TMP_DIR"
  mkdir -p "$TEST_TMP_DIR"

  # Set up test-specific config if needed
  export NVIM_APPNAME="nvim-test"

  # Disable any auto-commands that might interfere
  export NVIM_TEST_MODE=1
}

# Teardown test environment
teardown_test_env() {
  cleanup_test_processes

  # Clean up test directory
  rm -rf "$TEST_TMP_DIR"

  # Unset test variables
  unset NVIM_APPNAME
  unset NVIM_TEST_MODE
}

# Run every test_* function that the test file defined, in alphabetical order.
# Each function gets one result: what it recorded itself through pass, fail,
# skip or an assertion, or else its return status (0 passed, 77 skipped, any
# other status failed).
run_test_functions() {
  local func rc failed_before skipped_before passed_before
  for func in ${(ok)functions[(I)test_*]}; do
    (( ${+__HELPER_FUNCTIONS[$func]} )) && continue

    test_case "$func"
    failed_before=$FAILED skipped_before=$SKIPPED passed_before=$PASSED
    rc=0
    "$func" || rc=$?

    if (( FAILED > failed_before )); then
      continue
    elif (( rc != 0 && rc != 77 )); then
      fail "$func returned $rc"
    elif (( SKIPPED > skipped_before )); then
      continue
    elif (( rc == 77 )); then
      skip "$func returned 77"
    elif (( PASSED == passed_before )); then
      pass
    fi
  done
  return 0
}

# The functions defined up to here, which run_test_functions must not run.
typeset -gA __HELPER_FUNCTIONS=()
() {
  local func
  for func in ${(k)functions}; do
    __HELPER_FUNCTIONS[$func]=1
  done
}
