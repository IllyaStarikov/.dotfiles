#!/usr/bin/env zsh
# Unit tests for logging.zsh library

# Get the test directory path
TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

# Set up test environment
export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

# Test framework
source "${TEST_DIR}/lib/test_helpers.zsh"

# Source the library under test, with colors even when the test run has them off
unset NO_COLOR
source "${DOTFILES_DIR}/src/lib/logging.zsh"

# ============================================================================
# Log Level Tests
# ============================================================================

# In a clean zsh, because this process may have a LOG_LEVEL of its own.
test_log_level_default() {
  local child="$TEST_TMP_DIR/log_level_default.zsh" out
  print -r -- 'source $LIB/logging.zsh
    print -r -- "level $LOG_LEVEL"
    LOG INFO shown
    LOG DEBUG hidden' >"$child"
  out=$(env -i PATH="$PATH" HOME="$TEST_TMP_DIR" LIB="$DOTFILES_DIR/src/lib" \
    zsh -f "$child" 2>&1 </dev/null)
  assert_success $? "$out" && assert_contains "$out" "level INFO" \
    && assert_contains "$out" "shown" && assert_not_contains "$out" "hidden"
}

# ============================================================================
# LOG Output Tests
# ============================================================================

test_log_info_outputs() {
  test_case "LOG INFO outputs message"
  export LOG_LEVEL=INFO
  local output=$(LOG INFO "test message" 2>&1)
  if [[ "$output" == *"[INFO]"* ]] && [[ "$output" == *"test message"* ]]; then
    pass
  else
    fail "Expected INFO log with message, got: '$output'"
  fi
}

test_log_error_outputs() {
  test_case "LOG ERROR outputs message"
  export LOG_LEVEL=INFO
  local output=$(LOG ERROR "error message" 2>&1)
  if [[ "$output" == *"[ERROR]"* ]] && [[ "$output" == *"error message"* ]]; then
    pass
  else
    fail "Expected ERROR log with message, got: '$output'"
  fi
}

test_log_debug_suppressed() {
  test_case "LOG DEBUG suppressed at INFO level"
  export LOG_LEVEL=INFO
  local output=$(LOG DEBUG "debug message" 2>&1)
  if [[ -z "$output" ]]; then
    pass
  else
    fail "Expected no output for DEBUG at INFO level, got: '$output'"
  fi
}

test_log_debug_shown_at_debug() {
  test_case "LOG DEBUG shown at DEBUG level"
  export LOG_LEVEL=DEBUG
  local output=$(LOG DEBUG "debug message" 2>&1)
  if [[ "$output" == *"[DEBUG]"* ]]; then
    pass
  else
    fail "Expected DEBUG output, got: '$output'"
  fi
  export LOG_LEVEL=INFO
}

test_log_prints_backslashes_as_they_are() {
  local LOG_LEVEL=INFO
  assert_contains "$(LOG INFO 'a\tb\nc C:\new\table \bfoo\b' 2>&1)" \
    '[INFO]'$'\e[0m'' a\tb\nc C:\new\table \bfoo\b'
}

test_log_level_names_ignore_case_and_unknown_ones_count_as_info() {
  local LOG_LEVEL=warn
  assert_empty "$(LOG info x 2>&1)" && assert_contains "$(LOG error x 2>&1)" "[ERROR]" \
    || return 1
  LOG_LEVEL=nonsense
  assert_empty "$(LOG DEBUG x 2>&1)" && assert_contains "$(LOG notice x 2>&1)" "[NOTICE]"
}

test_log_starts_no_process() {
  local trace
  # $ZSH_SUBSHELL in the trace is above 1 for anything LOG runs in a subshell of its own.
  trace=$(
    LOG_LEVEL=INFO
    PS4='subshell=$ZSH_SUBSHELL '
    setopt prompt_subst xtrace
    { LOG INFO shown; LOG DEBUG hidden; } 2>&1
  )
  assert_contains "$trace" "subshell=1" "the trace works" \
    && assert_not_contains "$trace" "subshell=2" "LOG forks"
}

# ============================================================================
# Output Stream
# ============================================================================

# Callers capture the output of their functions with $(...). A message on stdout would
# end up in the captured value.
test_every_level_and_its_function_write_to_stderr_only() {
  local LOG_LEVEL=TRACE level err="$TEST_TMP_DIR/log.err"
  for level in TRACE DEBUG INFO WARN ERROR FATAL; do
    assert_empty "$(LOG $level "a message" 2>"$err")" "LOG $level on stdout" \
      && assert_contains "$(<"$err")" "[$level]"$'\e[0m a message' "LOG $level on stderr" \
      && assert_empty "$($level "a message" 2>"$err")" "$level on stdout" \
      && assert_contains "$(<"$err")" "[$level]"$'\e[0m a message' "$level on stderr" \
      || return 1
  done
}

# ============================================================================
# Run Tests
# ============================================================================

run_test_functions
run_tests
