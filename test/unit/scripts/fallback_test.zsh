#!/usr/bin/env zsh
# Test suite for fallback script
# Tests command fallback behavior

# Set up test environment
export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"

# Source test framework
source "$TEST_DIR/lib/test_helpers.zsh"

describe "fallback script behavioral tests"

setup_test
FALLBACK="$DOTFILES_DIR/src/scripts/fallback"

test_show_usage_with_help() {
  local output rc=0
  output=$("$FALLBACK" --help 2>&1) || rc=$?
  assert_equals "$rc" 0
  assert_contains "$output" "Usage:"
  assert_contains "$output" "fallback"
}

test_error_when_no_commands_provided() {
  local output rc=0
  output=$("$FALLBACK" 2>&1) || rc=$?
  assert_equals "$rc" 1
  assert_contains "$output" "No commands provided"
}

test_execute_first_available_command() {
  local output
  # Use commands we know exist
  output=$("$FALLBACK" echo printf -- "test" 2>&1)
  assert_equals "$output" "test"
}

test_fall_back_to_second_command_if_first_not_found() {
  local output
  # Use a non-existent command followed by echo
  output=$("$FALLBACK" nonexistentcmd123 echo -- "fallback worked" 2>&1)
  assert_equals "$output" "fallback worked"
}

test_handle_verbose_mode() {
  local output
  output=$("$FALLBACK" -v nonexistentcmd123 echo -- "test" 2>&1)
  assert_contains "$output" "Checking if"
  assert_contains "$output" "not found"
}

test_error_when_no_commands_are_found() {
  local output rc=0
  output=$("$FALLBACK" nonexistent1 nonexistent2 2>&1) || rc=$?
  assert_equals "$rc" 1
  assert_contains "$output" "None of the following commands were found"
}

test_returns_the_status_of_the_command() {
  local rc=0
  "$FALLBACK" nonexistentcmd123 sh -- -c 'exit 3' || rc=$?
  assert_equals "$rc" 3
}

test_pass_multiple_arguments_correctly() {
  local output
  output=$("$FALLBACK" echo -- "arg1" "arg2" "arg3" 2>&1)
  assert_equals "$output" "arg1 arg2 arg3"
}

test_stops_when_the_library_does_not_load() {
  local output rc=0
  output=$(DOTFILES="$TEST_TMP_DIR/nowhere" "$FALLBACK" echo -- "it ran" 2>&1) || rc=$?
  assert_equals "$rc" 1
  assert_contains "$output" "DOTFILES directory not found"
  assert_not_contains "$output" "it ran"
}

run_test_functions
cleanup_test
run_tests
