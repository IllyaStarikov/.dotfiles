#!/usr/bin/env zsh
# Unit tests for utils.zsh library

source "${0:A:h:h:h}/lib/test_helpers.zsh"

# Source the library under test
source "${DOTFILES_DIR}/src/lib/utils.zsh"

# ============================================================================
# System Utilities Tests
# ============================================================================

test_command_exists_true() {
  test_case "command_exists returns true for existing command"
  if command_exists "zsh"; then
    pass
  else
    fail "Expected true for 'zsh'"
  fi
}

test_command_exists_false() {
  test_case "command_exists returns false for non-existing command"
  if ! command_exists "nonexistent_command_xyz123"; then
    pass
  else
    fail "Expected false for non-existing command"
  fi
}

test_os_checks_agree_with_uname() {
  local expected
  case "$(uname -s)" in
    Darwin) expected="yes no" ;;
    Linux) expected="no yes" ;;
    *)
      skip "neither macOS nor Linux"
      return
      ;;
  esac
  # With an empty PATH the answer cannot come from an external command.
  local actual
  actual=$(
    path=()
    is_macos && macos=yes || macos=no
    is_linux && linux=yes || linux=no
    print -r -- "$macos $linux"
  )
  assert_equals "$actual" "$expected"
}

test_os_checks_know_every_platform() {
  local pair actual
  for pair in darwin25.0:macos linux-gnu:linux linux-musl:linux msys:neither \
    freebsd14.0:neither; do
    actual=$(
      OSTYPE="${pair%%:*}"
      is_macos && print macos
      is_linux && print linux
      is_macos || is_linux || print neither
    )
    assert_equals "$actual" "${pair##*:}" "on ${pair%%:*}" || return 1
  done
}

test_cpu_cores() {
  test_case "cpu_cores returns positive number"
  local cores=$(cpu_cores)
  if [[ "$cores" -gt 0 ]]; then
    pass
  else
    fail "Expected positive number, got: $cores"
  fi
}

# ============================================================================
# Validation Tests
# ============================================================================

test_is_numeric_integer() {
  test_case "is_numeric returns true for integer"
  if is_numeric "12345"; then
    pass
  else
    fail "Expected true for '12345'"
  fi
}

test_is_numeric_non_numeric() {
  test_case "is_numeric returns false for non-numeric"
  if ! is_numeric "12.34"; then
    pass
  else
    fail "Expected false for '12.34'"
  fi
}

# ============================================================================
# Run Tests
# ============================================================================

run_test_functions
run_tests
