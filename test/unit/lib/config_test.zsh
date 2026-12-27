#!/usr/bin/env zsh
# Unit tests for config.zsh library

# Get the test directory path
TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

# Set up test environment
export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

# Test framework
source "${TEST_DIR}/lib/test_helpers.zsh"

# Source the library under test, then point it at a sandboxed config directory.
typeset -g CONFIG_TEST_DIR="$TEST_TMP_DIR/config_test_$$"
mkdir -p "$CONFIG_TEST_DIR"
source "${DOTFILES_DIR}/src/lib/config.zsh"
CONFIG_DIR="$CONFIG_TEST_DIR"

# Run code in a clean zsh, in a script file as the callers do. None of the variables and
# functions of this process reach it. The code finds the library in $LIB.
run_child() {
  print -r -- "$1" >"$TEST_TMP_DIR/child.zsh"
  env -i PATH="$PATH" HOME="$TEST_TMP_DIR" LIB="$DOTFILES_DIR/src/lib" "${@:2}" \
    CONFIG_FIXTURES="$CONFIG_TEST_DIR" zsh -f "$TEST_TMP_DIR/child.zsh" </dev/null
}

# ============================================================================
# Test Fixtures
# ============================================================================

setup_fixtures() {
  # teardown_fixtures removes the whole dir; recreate it for each test.
  mkdir -p "$CONFIG_TEST_DIR"
  cat >"$CONFIG_TEST_DIR/sample.json" <<'JSON'
{
  "string_value": "hello",
  "number_value": 42,
  "array_value": ["one", "two", "three"],
  "nested": {
    "key": "nested_value"
  },
  "flag_false": false,
  "zero": 0,
  "nothing": null,
  "regex": "a\\nb"
}
JSON
  print -r -- '{"string_value": "hello",}' >"$CONFIG_TEST_DIR/malformed.json"
}

teardown_fixtures() {
  rm -rf "$CONFIG_TEST_DIR"
}

# ============================================================================
# get_config
# ============================================================================

test_get_config_string() {
  test_case "get_config reads a string value"
  if ! command -v jq >/dev/null 2>&1; then
    skip "jq not installed"
    return
  fi
  setup_fixtures
  local result
  result=$(get_config "sample.json" ".string_value")
  if [[ "$result" == "hello" ]]; then
    pass
  else
    fail "Expected 'hello', got: $result"
  fi
  teardown_fixtures
}

test_get_config_number() {
  test_case "get_config reads a number value"
  if ! command -v jq >/dev/null 2>&1; then
    skip "jq not installed"
    return
  fi
  setup_fixtures
  local result
  result=$(get_config "sample.json" ".number_value")
  if [[ "$result" == "42" ]]; then
    pass
  else
    fail "Expected '42', got: $result"
  fi
  teardown_fixtures
}

test_get_config_nested() {
  test_case "get_config reads a nested value"
  if ! command -v jq >/dev/null 2>&1; then
    skip "jq not installed"
    return
  fi
  setup_fixtures
  local result
  result=$(get_config "sample.json" ".nested.key")
  if [[ "$result" == "nested_value" ]]; then
    pass
  else
    fail "Expected 'nested_value', got: $result"
  fi
  teardown_fixtures
}

test_get_config_default_on_missing_file() {
  test_case "get_config returns default when file is missing"
  setup_fixtures
  local result
  result=$(get_config "nonexistent.json" ".any" "fallback")
  if [[ "$result" == "fallback" ]]; then
    pass
  else
    fail "Expected 'fallback', got: $result"
  fi
  teardown_fixtures
}

test_get_config_default_on_missing_key() {
  test_case "get_config returns default when key is missing"
  if ! command -v jq >/dev/null 2>&1; then
    skip "jq not installed"
    return
  fi
  setup_fixtures
  local result
  result=$(get_config "sample.json" ".missing_key" "fallback")
  if [[ "$result" == "fallback" ]]; then
    pass
  else
    fail "Expected 'fallback', got: $result"
  fi
  teardown_fixtures
}

test_get_config_keeps_false_and_zero() {
  command -v jq >/dev/null 2>&1 || { skip "jq not installed"; return; }
  setup_fixtures
  assert_equals "$(get_config sample.json .flag_false true)" "false" \
    && assert_equals "$(get_config sample.json .zero 60)" "0" \
    && assert_equals "$(get_config sample.json .nothing fallback)" "fallback" "null is missing"
  teardown_fixtures
}

test_get_config_prints_backslashes_as_they_are() {
  command -v jq >/dev/null 2>&1 || { skip "jq not installed"; return; }
  setup_fixtures
  assert_equals "$(get_config sample.json .regex)" 'a\nb'
  teardown_fixtures
}

test_malformed_file_falls_back_under_errexit() {
  command -v jq >/dev/null 2>&1 || { skip "jq not installed"; return; }
  setup_fixtures
  local out rc=0
  out=$(run_child 'set -euo pipefail
    source $LIB/config.zsh
    CONFIG_DIR=$CONFIG_FIXTURES
    value=$(get_config malformed.json .string_value fallback)
    items=(old)
    load_config_array items malformed.json .array_value
    print -r -- "value=$value items=${#items}"' 2>"$TEST_TMP_DIR/stderr") || rc=$?
  assert_success $rc && assert_equals "$out" "value=fallback items=0" \
    && assert_equals "$(grep -c 'invalid JSON in .*/malformed.json' "$TEST_TMP_DIR/stderr")" 2 \
      "each reader names the bad file"
  teardown_fixtures
}

test_missing_values_do_not_warn() {
  command -v jq >/dev/null 2>&1 || { skip "jq not installed"; return; }
  setup_fixtures
  local -a result
  assert_empty "$(get_config sample.json .missing 2>&1)" \
    && assert_empty "$(load_config_array result sample.json .missing 2>&1)"
  teardown_fixtures
}

# ============================================================================
# get_config_array
# ============================================================================

test_get_config_array() {
  command -v jq >/dev/null 2>&1 || { skip "jq not installed"; return; }
  setup_fixtures
  assert_equals "$(get_config_array sample.json .array_value)" $'one\ntwo\nthree' \
    && assert_empty "$(get_config_array sample.json .missing 2>&1)" "missing key"
  teardown_fixtures
}

# ============================================================================
# load_config_array
# ============================================================================

test_load_config_array_into_variable() {
  test_case "load_config_array populates a named array"
  if ! command -v jq >/dev/null 2>&1; then
    skip "jq not installed"
    return
  fi
  setup_fixtures
  local -a result
  load_config_array result "sample.json" ".array_value"
  if (( ${#result[@]} == 3 )) && [[ "${result[1]}" == "one" ]]; then
    pass
  else
    fail "Expected 3 elements starting with 'one', got: ${result[*]}"
  fi
  teardown_fixtures
}

# The library's own local names must not shadow the caller's array.
test_load_config_array_accepts_any_target_name() {
  command -v jq >/dev/null 2>&1 || { skip "jq not installed"; return; }
  setup_fixtures
  local -a items item query config_file var_name
  local name
  for name in items item query config_file var_name; do
    load_config_array "$name" sample.json .array_value
    assert_equals "${(Pj:,:)name}" "one,two,three" "array named $name" || break
  done
  teardown_fixtures
}

test_load_config_array_empties_the_target_when_nothing_is_found() {
  command -v jq >/dev/null 2>&1 || { skip "jq not installed"; return; }
  setup_fixtures
  local -a result
  local source
  for source in "sample.json .missing" "malformed.json .array_value" "absent.json .array_value"; do
    result=(old1 old2)
    load_config_array result ${=source} 2>/dev/null
    assert_equals "${#result}" "0" "$source" || break
  done
  teardown_fixtures
}

# ============================================================================
# has_config
# ============================================================================

test_has_config_existing() {
  test_case "has_config returns 0 for existing file"
  setup_fixtures
  if has_config "sample.json"; then
    pass
  else
    fail "has_config should return 0 for sample.json"
  fi
  teardown_fixtures
}

test_has_config_missing() {
  test_case "has_config returns 1 for missing file"
  setup_fixtures
  if ! has_config "nonexistent.json"; then
    pass
  else
    fail "has_config should return non-zero for nonexistent.json"
  fi
  teardown_fixtures
}

# ============================================================================
# Run Tests
# ============================================================================

run_test_functions
run_tests
