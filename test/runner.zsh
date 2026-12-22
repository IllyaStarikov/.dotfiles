#!/usr/bin/env zsh
# Unified Test Runner for Dotfiles
# Consolidates all test functionality into a single, comprehensive runner
# Usage: ./test/runner.zsh [OPTIONS]
# Reference: https://google.github.io/styleguide/shellguide.html

set -uo pipefail

# ============================================================================
# CONFIGURATION
# ============================================================================

# Paths
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export TEST_DIR="$SCRIPT_DIR"
export DOTFILES_DIR="$(dirname "$TEST_DIR")"
export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"

# Test levels and options
TEST_LEVEL="standard"
DEBUG=0
VERBOSE=0
CI_MODE=0
NO_COLOR=0
PARALLEL=0
BAIL_ON_FAIL=0

# Test selection
RUN_UNIT=0
RUN_FUNCTIONAL=0
RUN_INTEGRATION=0
RUN_PERFORMANCE=0
RUN_SMOKE=0
RUN_E2E=0
RUN_SECURITY=0
RUN_STRESS=0
RUN_WORKFLOWS=0
RUN_ALL=0

# Counters
PASSED=0
FAILED=0
SKIPPED=0
WARNINGS=0
TOTAL_TIME=0

# Test selection by path. SELECTION holds "category:path below test/" entries.
typeset -ra CATEGORIES=(
  unit functional integration performance smoke e2e security stress workflows
)
typeset -a TEST_PATTERNS SELECTION
EXCLUDE_PATTERN=""

# Results the tests report to the runner. This directory is not exported and is
# not inside TEST_TMP_DIR, which tests may empty.
RESULTS_DIR=""

# Checks skipped inside test files, as "test name: reason"
typeset -a SKIPPED_CHECKS

# Test result tracking for detailed reporting
# Format: "name|status|duration|message"
typeset -a TEST_RESULTS

# ============================================================================
# COLORS AND OUTPUT
# ============================================================================

setup_colors() {
  # Auto-detect CI environments and disable colors
  if [[ -n "${CI:-}" ]] || [[ -n "${GITHUB_ACTIONS:-}" ]] || [[ $CI_MODE -eq 1 ]]; then
    NO_COLOR=1
  fi

  if [[ -t 1 ]] && [[ $NO_COLOR -eq 0 ]]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[0;33m'
    BLUE='\033[0;34m'
    MAGENTA='\033[0;35m'
    CYAN='\033[0;36m'
    WHITE='\033[0;37m'
    BOLD='\033[1m'
    DIM='\033[2m'
    NC='\033[0m' # No Color
  else
    RED=''
    GREEN=''
    YELLOW=''
    BLUE=''
    MAGENTA=''
    CYAN=''
    WHITE=''
    BOLD=''
    DIM=''
    NC=''
  fi
}

# ============================================================================
# GITHUB ACTIONS INTEGRATION
# ============================================================================

# Emit GitHub Actions annotation
# Usage: gh_annotation "error|warning|notice" "file" "message"
gh_annotation() {
  local level="$1"
  local file="$2"
  local message="$3"

  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    echo "::${level} file=${file}::${message}"
  fi
}

# Start a collapsible group in GitHub Actions logs
gh_group_start() {
  [[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::group::$1"
}

# End a collapsible group
gh_group_end() {
  [[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::endgroup::"
}

# Logging functions
log() {
  local level="$1"
  shift
  local message="$*"
  local timestamp=$(date '+%H:%M:%S')

  # Use ASCII symbols in CI mode
  local check_mark="✓"
  local x_mark="✗"
  if [[ $NO_COLOR -eq 1 ]]; then
    check_mark="PASS"
    x_mark="FAIL"
  fi

  case "$level" in
    ERROR)
      echo -e "${RED}[ERROR]${NC} ${timestamp} - $message" >&2
      ;;
    WARN)
      echo -e "${YELLOW}[WARN]${NC} ${timestamp} - $message" >&2
      ((WARNINGS++))
      ;;
    INFO)
      echo -e "${BLUE}[INFO]${NC} ${timestamp} - $message"
      ;;
    SUCCESS)
      echo -e "${GREEN}[${check_mark}]${NC} $message"
      ;;
    FAIL)
      echo -e "${RED}[${x_mark}]${NC} $message"
      ;;
    DEBUG)
      [[ $DEBUG -eq 1 ]] && echo -e "${DIM}[DEBUG]${NC} ${timestamp} - $message" >&2
      ;;
    *)
      echo "$message"
      ;;
  esac
}

# Progress indicator
show_progress() {
  # Skip progress bar in CI - it creates noise in logs
  [[ $NO_COLOR -eq 1 ]] && return

  local current=$1
  local total=$2
  local percent=$((current * 100 / total))
  local filled=$((percent / 2))

  # Ensure filled doesn't exceed 50 and calculate empty correctly
  if [[ $filled -gt 50 ]]; then
    filled=50
  fi
  local empty=$((50 - filled))

  # For 100%, ensure the bar is fully green
  if [[ $percent -eq 100 ]]; then
    filled=50
    empty=0
  fi

  printf "\r[${GREEN}"
  printf "%0.s█" $(seq 1 $filled)
  printf "${NC}"
  if [[ $empty -gt 0 ]]; then
    printf "%0.s░" $(seq 1 $empty)
  fi
  printf "] ${percent}%% ($current/$total)"
}

# ============================================================================
# USAGE AND HELP
# ============================================================================

usage() {
  # Initialize colors if not already done
  [[ -z "${BOLD:-}" ]] && setup_colors

  cat <<EOF
${BOLD}Dotfiles Unified Test Runner${NC}

${BOLD}Usage:${NC} $0 [OPTIONS] [TEST...]

${BOLD}Selecting Tests:${NC}
  A TEST is a test file, a directory, the start or any part of a path below
  test/, or a quoted glob. Several are combined. Without a level or category
  option, every category is searched. A TEST that matches nothing is an error.

${BOLD}Test Levels:${NC}
  --quick         Run essential tests only (< 30s)
  --standard      Run standard test suite (default, < 2min)
  --full          Run complete test suite including performance tests
  --ci            CI mode with artifacts and reporting

${BOLD}Test Categories:${NC}
  --unit          Run unit tests only
  --functional    Run functional tests only
  --integration   Run integration tests only
  --performance   Run performance tests only
  --smoke         Run smoke tests only
  --e2e           Run end-to-end tests only
  --security      Run security tests only
  --stress        Run stress tests only
  --workflows     Run workflow tests only
  --all           Run all test categories

${BOLD}Output Options:${NC}
  -v, --verbose   Show detailed output
  -d, --debug     Enable debug logging
  --no-color      Disable colored output
  --junit         Output JUnit XML report

${BOLD}Execution Options:${NC}
  --parallel      Currently a no-op (broken counters/races) — pending rewrite
  --bail          Stop on first failure
  --exclude PAT   Exclude tests whose path below test/ matches a regex

${BOLD}Examples:${NC}
  $0                          # Run standard tests
  $0 --quick                  # Quick smoke test
  $0 --unit nvim              # Run Neovim unit tests
  $0 unit/nvim/init_zsh_test.zsh  # Run one test file
  $0 integration/setup        # Run the setup integration tests
  $0 --full --ci              # Full CI test run
  $0 --debug "*_zsh_test.zsh"  # Debug specific tests

${BOLD}Environment Variables:${NC}
  TEST_TMP_DIR    Temporary directory for tests
  TEST_TIMEOUT    Time limit for each test file, in seconds
  CI              Set to 1 for CI mode
  DEBUG           Set to 1 for debug output
  NO_COLOR        Set to 1 to disable colors

${BOLD}Exit Status:${NC}
  0  At least one test file ran and none failed
  1  A test failed, or every selected test was skipped
  2  Usage error, or nothing matched

EOF
  exit 0
}

# ============================================================================
# TEST DISCOVERY
# ============================================================================

# Print a usage error and exit.
usage_error() {
  print -r -- "$1" >&2
  print -r -- "Run '$TEST_DIR/runner.zsh --help' for usage." >&2
  exit 2
}

# Set `reply` to the test files of a category, as sorted paths below test/.
category_files() {
  local category="$1"
  local -a files

  case "$category" in
    security)
      # Security test is at top level
      files=("$TEST_DIR"/security_test.zsh(N.))
      ;;
    workflows)
      # Workflow validation tests are unit tests over .github/workflows/*.yml
      # and live with them. This category selects just those.
      files=("$TEST_DIR"/unit/config/workflow*.zsh(N.))
      ;;
    e2e)
      # docker-e2e-test.zsh runs INSIDE a Docker container (it expects
      # /home/testuser, CI=true, etc.), so the host runner skips it.
      # The test/e2e/runner.zsh entrypoint launches Docker and copies
      # the script in.
      files=("$TEST_DIR"/e2e/**/*.zsh(N.))
      files=("${(@)files:#*/(runner|docker-e2e-test).zsh}")
      ;;
    *)
      files=("$TEST_DIR/$category"/**/*.zsh(N.))
      ;;
  esac

  reply=("${(@)files#$TEST_DIR/}")
}

# Set `reply` to the files that a TEST argument selects from a list of paths
# below test/. Usage: match_files <argument> <path>...
match_files() {
  local pattern="$1" candidate root="${TEST_DIR:A}"
  shift

  # An existing file or directory, relative to test/ or to the current directory
  for candidate in "$TEST_DIR/$pattern" "$pattern"; do
    [[ -e "$candidate" ]] || continue
    candidate="${candidate:A}"
    if [[ "$candidate" == "$root" ]]; then
      reply=("$@")
    elif [[ "$candidate" == "$root"/* ]]; then
      candidate="${candidate#$root/}"
      reply=("${(@M)@:#$candidate(|/*)}")
    else
      continue
    fi
    (( ${#reply} )) && return
  done

  # Only the path below test/ is matched, never the location of the checkout.
  pattern="${pattern#$TEST_DIR/}"
  pattern="${pattern#./}"
  pattern="${pattern#test/}"
  if [[ "$pattern" == *[\*\?\[]* ]]; then
    reply=("${(@M)@:#(${~pattern}|*/${~pattern})}")
  else
    reply=("${(@M)@:#*$pattern*}")
  fi
}

# Fill SELECTION from the enabled categories, the TEST arguments and --exclude.
# Usage: select_tests <category>...
select_tests() {
  local category file pattern
  local -a files unmatched reply
  local -A category_of wanted

  # A file that belongs to two enabled categories runs once, in the first one.
  for category in "$@"; do
    category_files "$category"
    if (( ${#reply} == 0 && ${#TEST_PATTERNS} == 0 )); then
      log WARN "No $category tests found"
    fi
    for file in "${reply[@]}"; do
      (( ${+category_of[$file]} )) && continue
      category_of[$file]="$category"
      files+=("$file")
    done
  done

  for pattern in "${TEST_PATTERNS[@]}"; do
    match_files "$pattern" "${files[@]}"
    (( ${#reply} )) || unmatched+=("$pattern")
    for file in "${reply[@]}"; do
      wanted[$file]=1
    done
  done
  if (( ${#unmatched} )); then
    usage_error "No tests matched: ${(j:, :)unmatched} (searched: ${(j:, :)@})
Name a test file, a directory, part of a path below test/, or a quoted glob:
  unit/nvim/init_zsh_test.zsh   unit/nvim   integration/setup   '*_zsh_test.zsh'"
  fi

  SELECTION=()
  for file in "${files[@]}"; do
    (( ${#TEST_PATTERNS} )) && (( ! ${+wanted[$file]} )) && continue
    [[ -n "$EXCLUDE_PATTERN" && "$file" =~ $EXCLUDE_PATTERN ]] && continue
    SELECTION+=("${category_of[$file]}:$file")
  done
  (( ${#SELECTION} )) || usage_error "No tests to run (searched: ${(j:, :)@})"
}

# ============================================================================
# TEST EXECUTION
# ============================================================================

run_test() {
  local test_file="$1"
  local test_name=$(basename "$test_file" .zsh)
  local test_dir=$(dirname "$test_file")
  local start_time=$(date +%s)

  log DEBUG "Running test: $test_file"

  # Create test-specific temp dir
  local test_tmp="$TEST_TMP_DIR/$test_name"
  mkdir -p "$test_tmp"

  # Set up test environment
  export DOTFILES_DIR
  export TEST_DIR
  export TEST_TMP_DIR

  # Create a wrapper script that sources helpers and runs the test
  local wrapper_script="$test_tmp/wrapper.zsh"
  cat >"$wrapper_script" <<'EOF'
#!/usr/bin/env zsh
# Source test helpers if not already sourced
if ! type test_case >/dev/null 2>&1; then
  if [[ -f "$TEST_DIR/lib/test_helpers.zsh" ]]; then
    source "$TEST_DIR/lib/test_helpers.zsh"
  fi
fi

# Add missing test functions that some tests expect
if ! type test_suite >/dev/null 2>&1; then
  test_suite() { echo "=== $* ==="; }
fi

if ! type test_plugin_loaded >/dev/null 2>&1; then
  test_plugin_loaded() {
    # Simple check if plugin exists in lazy directory
    local plugin=$1
    if [[ -d "$HOME/.local/share/nvim/lazy/$plugin" ]]; then
      echo "  ✓ $plugin loaded"
      return 0
    else
      echo "  ✗ $plugin not found"
      return 1
    fi
  }
fi

if ! type nvim_test >/dev/null 2>&1; then
  nvim_test() {
    # Simple nvim headless test
    local cmd=$1
    nvim --headless -c "$cmd" -c 'qa!' 2>/dev/null
    return $?
  }
fi

# Required environment variables; the parent runner exports these.
# Fail fast instead of falling back to a single user's hardcoded path.
: "${DOTFILES_DIR:?DOTFILES_DIR must be set by the test runner}"
: "${TEST_DIR:=$DOTFILES_DIR/test}"
: "${TEST_TMP_DIR:=/tmp/test-$$}"

# Tests that source src/zsh/zshrc must never trigger zinit's network
# bootstrap (sandboxed HOMEs have no zinit checkout).
export DOTFILES_SKIP_ZINIT_INSTALL=1

# Report the counters and the reasons for skipped checks to the runner. Many
# test files end with an unconditional `exit 0`, so the exit status alone does
# not show a failed assertion. zshexit also runs when a test sets its own EXIT
# trap, and never in a subshell.
typeset -r __runner_counts_file="$2"
zshexit() {
  emulate -L zsh
  {
    print -r -- "${PASSED:-0} ${FAILED:-0} ${SKIPPED:-0}"
    (( ${#SKIP_REASONS} )) && print -rl -- "${(@)SKIP_REASONS//$'\n'/ }"
  } >|"$__runner_counts_file"
}
set -- "$1"

# Run the actual test
source "$1"
EOF

  # Run test through wrapper with timeout
  local test_output
  local test_status
  local test_timeout=30 # Default 30 second timeout per test

  # Special handling for init tests which load Neovim and can be slow
  if [[ "$test_name" == *"init"* ]] || [[ "$test_name" == *"startup"* ]]; then
    test_timeout=60 # Much longer timeout for initialization tests
  fi

  # optional_plugin_test downloads >50 plugins from GitHub and runs
  # `make`/`cargo` builds for several of them; allow up to 10 minutes.
  if [[ "$test_name" == "optional_plugin_test" ]]; then
    test_timeout=600
  fi

  # Stress tests intentionally exercise long-running scenarios
  # (extreme file sizes, memory pressure, sustained load). Give them
  # 5 minutes instead of the 30s default.
  if [[ "$test_dir" == */stress ]]; then
    test_timeout=300
  fi

  # In CI mode, use a longer default timeout for tests that load Neovim
  # plugins (Mason/treesitter installs are slow on first run).
  if [[ "${CI_MODE:-0}" == "1" ]] || [[ "${NONINTERACTIVE:-0}" == "1" ]] || [[ "${E2E_TEST:-0}" == "1" ]] || [[ "${CI:-0}" == "true" ]]; then
    [[ "$test_name" != *"init"* ]] && test_timeout=60

    # Permanent CI skip: optional_plugin_test downloads >50 plugins from
    # GitHub on each run. The full plugin install (Mason + treesitter parsers)
    # takes >5 minutes and frequently times out on hosted runners. Run locally
    # via `./test/runner.zsh --full` if you need to validate plugin downloads.
    if [[ "$test_name" == "optional_plugin_test" ]]; then
      [[ $VERBOSE -eq 0 ]] && [[ $NO_COLOR -eq 0 ]] && printf "\r%-80s\r" " "
      log WARN "$test_name - SKIPPED (plugin downloads timeout in CI)"
      ((SKIPPED++))
      TEST_RESULTS+=("$test_name|skip|0|plugin downloads timeout in CI")
      rm -rf "$test_tmp"
      return 0
    fi
  fi

  test_timeout="${TEST_TIMEOUT:-$test_timeout}"

  # Use timeout command (macOS doesn't support --kill-after)
  # Using arrays to properly handle command and arguments
  local -a timeout_cmd
  local counts_file="$RESULTS_DIR/counts"
  rm -f "$counts_file"
  local -a test_cmd=(zsh "$wrapper_script" "$test_file" "$counts_file")
  local has_timeout=1

  if command -v gtimeout >/dev/null 2>&1; then
    # Use GNU timeout if available (installed via coreutils on macOS)
    timeout_cmd=(gtimeout --kill-after=5)
  elif command -v timeout >/dev/null 2>&1; then
    # Check if timeout exists at all
    if [[ "$(uname)" == "Linux" ]]; then
      # Linux has GNU timeout with --kill-after
      timeout_cmd=(timeout --kill-after=5)
    else
      # Basic timeout without kill-after
      timeout_cmd=(timeout)
    fi
  else
    # No timeout command available - will run without timeout
    has_timeout=0
  fi

  if [[ $VERBOSE -eq 1 ]]; then
    # Run with or without timeout in verbose mode
    if [[ $has_timeout -eq 1 ]]; then
      "${timeout_cmd[@]}" $test_timeout "${test_cmd[@]}" 2>&1 </dev/null
    else
      "${test_cmd[@]}" 2>&1 </dev/null
    fi
    test_status=$?
  else
    # Run with or without timeout in quiet mode
    if [[ $has_timeout -eq 1 ]]; then
      test_output=$("${timeout_cmd[@]}" $test_timeout "${test_cmd[@]}" 2>&1 </dev/null)
    else
      test_output=$("${test_cmd[@]}" 2>&1 </dev/null)
    fi
    test_status=$?
  fi

  local end_time=$(date +%s)
  local duration=$((end_time - start_time))

  # A failed assertion fails the test whatever its exit status is.
  local failed_checks=0 _
  local -a skip_reasons
  if [[ -s "$counts_file" ]]; then
    skip_reasons=("${(@f)$(<$counts_file)}")
    read -r _ failed_checks _ <<<"$skip_reasons[1]"
    shift skip_reasons
  fi
  if (( failed_checks > 0 )) && [[ $test_status -eq 0 || $test_status -eq 77 ]]; then
    test_status=1
  fi

  # Process result
  if [[ $test_status -eq 77 ]]; then
    # automake convention: the file cannot run here, e.g. a tool is missing
    local reason="${(j:; :)skip_reasons}"
    if [[ -z "$reason" ]]; then
      local -a output_lines=("${(@f)${test_output:-no reason given}}")
      reason="$output_lines[-1]"
    fi
    [[ $VERBOSE -eq 0 ]] && [[ $NO_COLOR -eq 0 ]] && printf "\r%-80s\r" " "
    log WARN "$test_name - SKIPPED ($reason)"
    ((SKIPPED++))
    TEST_RESULTS+=("$test_name|skip|$duration|$reason")
  elif [[ $test_status -eq 0 ]]; then
    # Clear the rest of the line after the progress bar for clean output
    # Only clear if progress bar was shown (not in CI/NO_COLOR mode)
    [[ $VERBOSE -eq 0 ]] && [[ $NO_COLOR -eq 0 ]] && printf "\r%-80s\r" " "
    log SUCCESS "$test_name (${duration}s)"
    ((PASSED++))
    TEST_RESULTS+=("$test_name|pass|$duration|")
    SKIPPED_CHECKS+=("${(@)skip_reasons/#/$test_name: }")
  elif [[ $test_status -eq 124 ]] || [[ $test_status -eq 137 ]] || [[ $test_status -eq 143 ]]; then
    # Timeout exit codes: 124 (timeout), 137 (SIGKILL), 143 (SIGTERM)
    [[ $VERBOSE -eq 0 ]] && [[ $NO_COLOR -eq 0 ]] && printf "\r%-80s\r" " "
    local error_msg="TIMEOUT after ${test_timeout}s"
    log FAIL "$test_name - TIMEOUT (killed after ${test_timeout}s)"
    ((FAILED++))
    TEST_RESULTS+=("$test_name|fail|$duration|$error_msg")
    gh_annotation "error" "$test_file" "Test timeout: $test_name (killed after ${test_timeout}s)"
    if [[ $VERBOSE -eq 0 ]] && [[ -n "${test_output:-}" ]]; then
      echo "$test_output" | grep -v "^[a-z_]* ()" | head -20
    fi
    # Bail on timeout if requested
    [[ $BAIL_ON_FAIL -eq 1 ]] && return 1
  else
    [[ $VERBOSE -eq 0 ]] && [[ $NO_COLOR -eq 0 ]] && printf "\r%-80s\r" " "
    # Capture last few lines of output for error context
    local error_context=""
    if [[ -n "${test_output:-}" ]]; then
      error_context=$(echo "$test_output" | grep -v "^[a-z_]* ()" | tail -5 | tr '\n' ' ')
    fi
    local error_msg="Exit code $test_status${error_context:+: $error_context}"
    log FAIL "$test_name - EXIT $test_status"
    ((FAILED++))
    TEST_RESULTS+=("$test_name|fail|$duration|$error_msg")
    gh_annotation "error" "$test_file" "Test failed: $test_name (exit $test_status)"
    if [[ $VERBOSE -eq 0 ]] && [[ -n "${test_output:-}" ]]; then
      echo "$test_output" | grep -v "^[a-z_]* ()" | head -20
    fi

    # Bail on first failure if requested
    [[ $BAIL_ON_FAIL -eq 1 ]] && return 1
  fi

  # Clean up test temp dir
  rm -rf "$test_tmp"

  return 0
}

run_test_category() {
  local category="$1"
  local -a test_files=("${(@)${(@M)SELECTION:#$category:*}#$category:}")
  local total=${#test_files}

  log INFO "Running $category tests..."
  log INFO "Found $total $category test(s)"

  # --parallel was a known-broken option: PASSED/FAILED counters are not
  # atomic across subshells, parallel tests race with the cleanup
  # `rm -rf $TEST_TMP_DIR`, and per-test results were getting lost.
  # Until someone rewrites it as `xargs -P` with per-test result files,
  # honour --parallel as a hint only and run sequentially.
  if [[ $PARALLEL -eq 1 ]]; then
    log WARN "--parallel is currently a no-op (broken counters/races); running sequentially"
  fi

  local count=0 rc=0 test_file
  for test_file in "${test_files[@]}"; do
    ((count++))

    # Show progress bar before running test
    [[ $VERBOSE -eq 0 ]] && show_progress "$count" "$total"

    run_test "$TEST_DIR/$test_file"
    rc=$?

    # After the last test, ensure we have a clean line
    if [[ $count -eq $total ]] && [[ $VERBOSE -eq 0 ]]; then
      echo # Add newline after the completed progress bar
    fi

    if [[ $rc -ne 0 ]] && [[ $BAIL_ON_FAIL -eq 1 ]]; then
      return 1
    fi
  done

  [[ $VERBOSE -eq 0 ]] && echo # New line after progress bar
  return 0
}

# ============================================================================
# TEST HELPERS
# ============================================================================

setup_test_environment() {
  # Create temp directory
  mkdir -p "$TEST_TMP_DIR"
  RESULTS_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles_results.XXXXXX")" || exit 1

  # Export environment variables for tests
  export DOTFILES_DIR
  export TEST_DIR
  export TEST_TMP_DIR

  log DEBUG "Test environment ready"
}

cleanup_test_environment() {
  # Clean up temp directory
  if [[ -d "$TEST_TMP_DIR" ]]; then
    rm -rf "$TEST_TMP_DIR"
  fi
  rm -rf "$RESULTS_DIR"

  log DEBUG "Test environment cleaned up"
}

# ============================================================================
# REPORTING
# ============================================================================

generate_report() {
  local total=$((PASSED + FAILED + SKIPPED))
  local success_rate=0
  [[ $total -gt 0 ]] && success_rate=$((PASSED * 100 / total))

  # Use ASCII separators in CI mode
  local sep="━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  local subsep="─────────────"
  local x_mark="✗"
  if [[ $NO_COLOR -eq 1 ]]; then
    sep="========================================================"
    subsep="-------------"
    x_mark="[FAIL]"
  fi

  local skipped="$SKIPPED"
  (( ${#SKIPPED_CHECKS} )) && skipped="$SKIPPED files, ${#SKIPPED_CHECKS} checks in other files"

  echo
  echo "$sep"
  echo "${BOLD}Test Results Summary${NC}"
  echo "$sep"
  echo
  printf "  ${GREEN}%-12s${NC} %s\n" "Passed:" "$PASSED"
  printf "  ${RED}%-12s${NC} %s\n" "Failed:" "$FAILED"
  printf "  ${YELLOW}%-12s${NC} %s\n" "Skipped:" "$skipped"
  [[ $WARNINGS -gt 0 ]] && printf "  ${YELLOW}%-12s${NC} %s\n" "Warnings:" "$WARNINGS"
  echo
  printf "  ${BOLD}%-12s${NC} %s\n" "Total:" "$total"
  printf "  ${BOLD}%-12s${NC} %s%%\n" "Success:" "$success_rate"
  printf "  ${BOLD}%-12s${NC} %ss\n" "Time:" "$TOTAL_TIME"
  echo

  # List failed tests with details
  if [[ $FAILED -gt 0 ]]; then
    echo "${RED}Failed Tests:${NC}"
    echo "$subsep"
    for result in "${TEST_RESULTS[@]}"; do
      local name="${result%%|*}"
      local rest="${result#*|}"
      local test_status="${rest%%|*}"
      if [[ "$test_status" == "fail" ]]; then
        echo "  ${RED}${x_mark}${NC} $name"
      fi
    done
    echo
  fi

  if (( ${#SKIPPED_CHECKS} )); then
    echo "${YELLOW}Skipped Checks:${NC}"
    echo "$subsep"
    print -rl -- "  ${(@)^SKIPPED_CHECKS}"
    echo
  fi

  if [[ $FAILED -eq 0 && $PASSED -eq 0 ]]; then
    echo "${YELLOW}${BOLD}No test ran: everything was skipped${NC}"
  elif [[ $FAILED -eq 0 ]]; then
    echo "${GREEN}${BOLD}All tests passed!${NC}"
  else
    echo "${RED}${BOLD}Tests failed!${NC}"
  fi

  echo "$sep"
}

generate_junit_report() {
  local report_file="${1:-$TEST_DIR/test-results.xml}"
  local timestamp=$(date -Iseconds 2>/dev/null || date +%Y-%m-%dT%H:%M:%S)
  local total=$((PASSED + FAILED + SKIPPED))

  cat >"$report_file" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<testsuites name="Dotfiles Tests" time="$TOTAL_TIME" tests="$total" failures="$FAILED" skipped="$SKIPPED">
  <testsuite name="dotfiles" timestamp="$timestamp" tests="$total" failures="$FAILED" skipped="$SKIPPED" time="$TOTAL_TIME">
EOF

  for result in "${TEST_RESULTS[@]}"; do
    local name="${result%%|*}"
    local rest="${result#*|}"
    local test_status="${rest%%|*}"
    rest="${rest#*|}"
    local duration="${rest%%|*}"
    local message="${rest#*|}"

    # Escape XML special characters in name and message
    name="${name//&/&amp;}"
    name="${name//</&lt;}"
    name="${name//>/&gt;}"
    name="${name//\"/&quot;}"
    message="${message//&/&amp;}"
    message="${message//</&lt;}"
    message="${message//>/&gt;}"

    echo "    <testcase name=\"$name\" classname=\"dotfiles\" time=\"$duration\">" >>"$report_file"

    case "$test_status" in
      fail)
        echo "      <failure message=\"Test failed\"><![CDATA[$message]]></failure>" >>"$report_file"
        ;;
      skip)
        echo "      <skipped message=\"$message\"/>" >>"$report_file"
        ;;
    esac

    echo "    </testcase>" >>"$report_file"
  done

  cat >>"$report_file" <<EOF
  </testsuite>
</testsuites>
EOF

  log INFO "JUnit report: $report_file"
}

generate_github_summary() {
  [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] && return

  local total=$((PASSED + FAILED + SKIPPED))
  local success_rate=0
  [[ $total -gt 0 ]] && success_rate=$((PASSED * 100 / total))

  cat >> "$GITHUB_STEP_SUMMARY" <<EOF
## Test Results

| Metric | Value |
|--------|-------|
| Passed | $PASSED |
| Failed | $FAILED |
| Skipped | $SKIPPED |
| Skipped checks | ${#SKIPPED_CHECKS} |
| **Total** | $total |
| **Success Rate** | ${success_rate}% |
| **Duration** | ${TOTAL_TIME}s |

EOF

  if [[ $FAILED -gt 0 ]]; then
    echo "### Failed Tests" >> "$GITHUB_STEP_SUMMARY"
    echo "" >> "$GITHUB_STEP_SUMMARY"
    for result in "${TEST_RESULTS[@]}"; do
      local name="${result%%|*}"
      local rest="${result#*|}"
      local test_status="${rest%%|*}"
      if [[ "$test_status" == "fail" ]]; then
        echo "- \`$name\`" >> "$GITHUB_STEP_SUMMARY"
      fi
    done
    echo "" >> "$GITHUB_STEP_SUMMARY"
  fi
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

main() {
  local start_time=$(date +%s)

  # Parse arguments
  local level_given=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      # Test levels
      --quick)
        TEST_LEVEL="quick"
        level_given=1
        shift
        ;;
      --standard)
        TEST_LEVEL="standard"
        level_given=1
        shift
        ;;
      --full)
        TEST_LEVEL="full"
        level_given=1
        shift
        ;;
      --ci)
        CI_MODE=1
        TEST_LEVEL="full"
        level_given=1
        shift
        ;;

      # Test categories
      --unit)
        RUN_UNIT=1
        shift
        ;;
      --functional)
        RUN_FUNCTIONAL=1
        shift
        ;;
      --integration)
        RUN_INTEGRATION=1
        shift
        ;;
      --performance)
        RUN_PERFORMANCE=1
        shift
        ;;
      --smoke)
        RUN_SMOKE=1
        shift
        ;;
      --e2e)
        RUN_E2E=1
        shift
        ;;
      --security)
        RUN_SECURITY=1
        shift
        ;;
      --stress)
        RUN_STRESS=1
        shift
        ;;
      --workflows)
        RUN_WORKFLOWS=1
        shift
        ;;
      --all)
        RUN_ALL=1
        shift
        ;;

      # Output options
      -v | --verbose)
        VERBOSE=1
        shift
        ;;
      -d | --debug)
        DEBUG=1
        VERBOSE=1
        shift
        ;;
      --no-color)
        NO_COLOR=1
        shift
        ;;
      --junit)
        JUNIT=1
        shift
        ;;

      # Execution options
      --parallel)
        PARALLEL=1
        shift
        ;;
      --bail)
        BAIL_ON_FAIL=1
        shift
        ;;
      --exclude)
        [[ -n "${2:-}" ]] || usage_error "--exclude needs a pattern"
        EXCLUDE_PATTERN="$2"
        shift 2
        ;;

      # Help
      -h | --help)
        usage
        ;;

      -*)
        usage_error "Unknown option: $1"
        ;;

      # Test file, directory or pattern
      *)
        TEST_PATTERNS+=("$1")
        shift
        ;;
    esac
  done

  setup_colors

  # Determine what to run based on level
  if [[ $RUN_ALL -eq 1 ]]; then
    RUN_UNIT=1
    RUN_FUNCTIONAL=1
    RUN_INTEGRATION=1
    RUN_PERFORMANCE=1
    RUN_SMOKE=1
    RUN_E2E=1
    RUN_SECURITY=1
    RUN_STRESS=1
    RUN_WORKFLOWS=1
  elif [[ $RUN_UNIT -eq 0 && $RUN_FUNCTIONAL -eq 0 && $RUN_INTEGRATION -eq 0 && $RUN_PERFORMANCE -eq 0 && $RUN_SMOKE -eq 0 && $RUN_E2E -eq 0 && $RUN_SECURITY -eq 0 && $RUN_STRESS -eq 0 && $RUN_WORKFLOWS -eq 0 ]]; then
    # No specific category selected, use the test level. A named test is looked
    # up in every category unless a level was asked for.
    local level="$TEST_LEVEL"
    (( ${#TEST_PATTERNS} && ! level_given )) && level="any"
    case "$level" in
      quick)
        RUN_UNIT=1
        ;;
      standard)
        RUN_UNIT=1
        RUN_FUNCTIONAL=1
        ;;
      full)
        RUN_UNIT=1
        RUN_FUNCTIONAL=1
        RUN_INTEGRATION=1
        RUN_PERFORMANCE=1
        RUN_WORKFLOWS=1
        ;;
      any)
        RUN_UNIT=1
        RUN_FUNCTIONAL=1
        RUN_INTEGRATION=1
        RUN_PERFORMANCE=1
        RUN_SMOKE=1
        RUN_E2E=1
        RUN_SECURITY=1
        RUN_STRESS=1
        RUN_WORKFLOWS=1
        ;;
    esac
  fi

  local _cat _flag
  local -a enabled_categories
  for _cat in "${CATEGORIES[@]}"; do
    _flag="RUN_${(U)_cat}"
    (( ${(P)_flag} )) && enabled_categories+=("$_cat")
  done
  select_tests "${enabled_categories[@]}"
  setup_test_environment

  # Print header
  local sep="━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  [[ $NO_COLOR -eq 1 ]] && sep="========================================================"

  echo
  echo "${BOLD}Dotfiles Test Runner${NC}"
  echo "$sep"
  echo "Level: $TEST_LEVEL"
  (( ${#TEST_PATTERNS} )) && echo "Pattern: ${(j:, :)TEST_PATTERNS}"
  [[ -n "$EXCLUDE_PATTERN" ]] && echo "Exclude: $EXCLUDE_PATTERN"
  echo "$sep"
  echo

  # Run the categories that have selected tests, in order.
  for _cat in "${CATEGORIES[@]}"; do
    (( ${SELECTION[(I)$_cat:*]} )) || continue
    if ! run_test_category "$_cat"; then
      log WARN "Bailing on first failure (--bail set)"
      break
    fi
  done

  # Calculate total time
  local end_time=$(date +%s)
  TOTAL_TIME=$((end_time - start_time))

  # Generate reports
  generate_report
  [[ "${JUNIT:-0}" -eq 1 ]] && generate_junit_report "$TEST_DIR/test-results.xml"
  generate_github_summary

  # Cleanup
  cleanup_test_environment

  # Exit with appropriate code
  (( FAILED == 0 && PASSED > 0 )) && exit 0
  exit 1
}

# Run main function
main "$@"
