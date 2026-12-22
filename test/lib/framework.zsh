#!/usr/bin/env zsh
#
# framework.zsh - Test framework shim
#
# DESCRIPTION:
#   Compatibility wrapper around test_helpers.zsh for tests that were
#   originally written against an older "framework.zsh" file. Provides:
#     - Everything in test_helpers.zsh: assertions, pass/fail/skip,
#       run_test_functions
#     - log() function with TRACE/DEBUG/INFO/SUCCESS/WARN/ERROR levels
#     - TEST_SNAPSHOTS / TEST_WORKSPACE default paths
#
#   New tests should source test_helpers.zsh directly. This file exists
#   to keep older tests in test/smoke/, test/integration/,
#   test/performance/, test/e2e/, test/stress/, and test/security_test.zsh
#   working without rewriting them all at once.

# Source the canonical test helpers (provides assertions, pass/fail/skip,
# describe, test_case, test_suite, etc.).
source "${0:A:h}/test_helpers.zsh"

# Default workspace and snapshot directories used by older tests.
: "${TEST_WORKSPACE:=${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}/workspace}"
: "${TEST_SNAPSHOTS:=${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}/snapshots}"
mkdir -p "$TEST_WORKSPACE" "$TEST_SNAPSHOTS" 2>/dev/null

# Logging compatibility shim. Older tests call log "TRACE"/"WARNING" which
# the runner's log() doesn't recognize; map them to DEBUG/WARN.
if ! (( $+functions[log] )); then
  log() {
    local level="$1"
    shift
    local message="$*"
    local timestamp
    timestamp=$(date '+%H:%M:%S')

    case "$level" in
      TRACE | DEBUG)
        [[ ${DEBUG:-0} -eq 1 ]] && echo "[DEBUG] ${timestamp} - $message" >&2
        ;;
      INFO)
        echo "[INFO] ${timestamp} - $message"
        ;;
      SUCCESS)
        echo "[SUCCESS] $message"
        ;;
      WARN | WARNING)
        echo "[WARN] ${timestamp} - $message" >&2
        ;;
      ERROR)
        echo "[ERROR] ${timestamp} - $message" >&2
        ;;
      *)
        echo "$message"
        ;;
    esac
  }
fi
