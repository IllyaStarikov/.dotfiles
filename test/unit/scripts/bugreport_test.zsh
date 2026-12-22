#!/usr/bin/env zsh
# Test suite for bugreport script
# Tests behavior, not implementation

# Test framework
source "$(dirname "$0")/../../lib/test_helpers.zsh"

# Script under test
SCRIPT_PATH="$DOTFILES_DIR/src/scripts/bugreport"

# Test that script exists and is executable
test_script_exists() {
  assert_file_exists "$SCRIPT_PATH" "bugreport script should exist"
  assert_executable "$SCRIPT_PATH" "bugreport script should be executable"
}

# Test help output
test_help_output() {
  local output
  output=$("$SCRIPT_PATH" --help 2>&1)
  assert_contains "$output" "Bug Report Generator" "Should show help title"
  assert_contains "$output" "USAGE:" "Should show usage section"
  assert_contains "$output" "OPTIONS:" "Should show options"
  assert_contains "$output" "--test" "Should document test option"
  assert_contains "$output" "--no-logs" "Should document no-logs option"
}

# Test that sanitize function works
test_sanitize_function() {
  # Source the script in a subshell to test the sanitize function
  local result
  result=$(
    source "$SCRIPT_PATH"
    echo "token=abc123xyz456" | sanitize  # gitleaks:allow — fake test fixture, not a real secret
  )
  assert_equals "$result" "<REDACTED>" "Should replace the token"
  assert_not_contains "$result" "abc123xyz456" "Should sanitize tokens"
}

# Test that dry run doesn't create files
test_dry_run() {
  # Count files before
  local before_count=$(find "$DOTFILES_DIR" -maxdepth 1 -name "bugreport_*" | wc -l)

  # Run with debug mode (doesn't create archive)
  "$SCRIPT_PATH" --debug --help >/dev/null 2>&1

  # Count files after
  local after_count=$(find "$DOTFILES_DIR" -maxdepth 1 -name "bugreport_*" | wc -l)

  assert_equals "$before_count" "$after_count" "Should not create files in help mode"
}

# Test invalid option handling
test_invalid_option() {
  local output
  output=$("$SCRIPT_PATH" --invalid-option 2>&1 || true)
  assert_contains "$output" "Unknown option" "Should report unknown option"
}

# Test that the script starts when only the system tools are installed
test_missing_commands() {
  local output rc=0
  output=$(PATH=/usr/bin:/bin "$SCRIPT_PATH" --help 2>&1) || rc=$?
  assert_success "$rc" "Should not need optional tools to start"
  assert_contains "$output" "USAGE:" "Should show usage without optional tools"
}

run_test_functions
run_tests
