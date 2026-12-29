#!/usr/bin/env zsh
# Unified Test Runner for Dotfiles
# Consolidates all test functionality into a single, comprehensive runner
# Usage: ./test/runner.zsh [OPTIONS]
# Reference: https://google.github.io/styleguide/shellguide.html

set -uo pipefail

zmodload zsh/datetime zsh/zselect
# Built-in ln, mkdir and rm: preparing the plugin data makes about a thousand links.
zmodload -F zsh/files b:zf_ln b:zf_mkdir b:zf_rm

# ============================================================================
# CONFIGURATION
# ============================================================================

# Paths
readonly COMMAND="$0" # as it was typed, for the help
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export TEST_DIR="$SCRIPT_DIR"
export DOTFILES_DIR="$(dirname "$TEST_DIR")"

# Holds a `tmux` that refuses to talk to the live server. It comes first in the
# PATH of every test.
readonly GUARD_DIR="$TEST_DIR/lib/guard"

# The home directory this run was started with. Tests get private ones.
export REAL_HOME="$HOME"

# Every run works in a new directory below this one. The default is not $TMPDIR:
# on macOS that is so long that tmux socket paths below it exceed their limit.
readonly TMP_PARENT="${TEST_TMP_DIR:-/tmp}"
unset TEST_TMP_DIR
RUN_ROOT=""

# Print the numeric value of an on/off environment variable. Numbers are kept
# (VERBOSE=2 asks tests for more detail), other values such as "true" mean 1.
env_flag() {
  case "${1:l}" in
    "" | false | no) print 0 ;;
    <->) print -r -- "$1" ;;
    *) print 1 ;;
  esac
}

# Test levels and options. The environment sets the defaults.
TEST_LEVEL="standard"
DEBUG="$(env_flag "${DEBUG:-}")"
VERBOSE="$(env_flag "${VERBOSE:-}")"
CI_MODE="$(env_flag "${CI_MODE:-}")"
for _value in "${CI:-}" "${GITHUB_ACTIONS:-}"; do
  (( $(env_flag "$_value") )) && CI_MODE=1
done
NO_COLOR="${NO_COLOR:+1}"
NO_COLOR="${NO_COLOR:-0}"
BAIL_ON_FAIL=0
JUNIT=0
JOBS=1 # Test files run at the same time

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

# State of the test files of this run, by path below test/
typeset -A TEST_ID        # Number of the file, which names its directory
typeset -A TEST_PID       # Process of a running test
typeset -A TEST_STARTED   # Start time
typeset -A TEST_LIMIT     # Time limit in seconds
typeset -A TEST_STATUS    # Exit status of a finished test
typeset -A TEST_DURATION  # Run time in seconds
typeset -A TEST_LEFT      # Names of the programs that a finished test left running
INTERRUPTED=0

# Checks skipped inside test files, as "test name: reason"
typeset -a SKIPPED_CHECKS

# Tests that took more than half of their time limit, as "test name: 70s of 120s"
typeset -a SLOW_TESTS

# Test result tracking for detailed reporting
# Format: "name|status|duration|message"
typeset -a TEST_RESULTS

# ============================================================================
# COLORS AND OUTPUT
# ============================================================================

# True when the output goes to a terminal and colors are not turned off.
use_color() {
  [[ -t 1 ]] && (( ! NO_COLOR ))
}

# Copy text from stdin to stdout without the escape sequences for colors, cursor
# movements and window titles.
strip_escapes() {
  local esc=$'\033' bell=$'\a'
  LC_ALL=C sed -E \
    -e "s,${esc}\\[[0-9;:?<=>]*[ -/]*[@-~],,g" \
    -e "s,${esc}\\][^${bell}${esc}]*(${bell}|${esc}\\\\),,g"
}

setup_colors() {
  # Auto-detect CI environments and disable colors
  if (( CI_MODE )); then
    NO_COLOR=1
  fi

  if use_color; then
    RED=$'\033[0;31m'
    GREEN=$'\033[0;32m'
    YELLOW=$'\033[0;33m'
    BLUE=$'\033[0;34m'
    BOLD=$'\033[1m'
    DIM=$'\033[2m'
    NC=$'\033[0m' # No Color
  else
    RED=''
    GREEN=''
    YELLOW=''
    BLUE=''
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
      print -r -- "${RED}[ERROR]${NC} ${timestamp} - $message" >&2
      ;;
    WARN)
      print -r -- "${YELLOW}[WARN]${NC} ${timestamp} - $message" >&2
      ((WARNINGS++))
      ;;
    INFO)
      print -r -- "${BLUE}[INFO]${NC} ${timestamp} - $message"
      ;;
    SUCCESS)
      print -r -- "${GREEN}[${check_mark}]${NC} $message"
      ;;
    FAIL)
      print -r -- "${RED}[${x_mark}]${NC} $message"
      ;;
    DEBUG)
      (( DEBUG )) && print -r -- "${DIM}[DEBUG]${NC} ${timestamp} - $message" >&2
      ;;
    *)
      echo "$message"
      ;;
  esac
}

# The progress bar is for somebody who watches the run.
progress_enabled() {
  (( ! VERBOSE )) && use_color
}

# Usage: show_progress <number of the current test> <number of tests>
show_progress() {
  progress_enabled || return 0
  local percent=$(($1 * 100 / $2)) bar="$GREEN"
  repeat $((percent / 2)); do bar+="█"; done
  bar+="$NC"
  repeat $((50 - percent / 2)); do bar+="░"; done
  print -rn -- $'\r'"[$bar] $percent% ($1/$2)"
}

clear_progress() {
  progress_enabled && printf "\r%-80s\r" " "
  return 0
}

# ============================================================================
# USAGE AND HELP
# ============================================================================

usage() {
  setup_colors

  cat <<EOF
${BOLD}Dotfiles Unified Test Runner${NC}

${BOLD}Usage:${NC} $COMMAND [OPTIONS] [TEST...]

${BOLD}Selecting Tests:${NC}
  A TEST is a test file, a directory, the start or any part of a path below
  test/, or a quoted glob. Several are combined. Without a level or category
  option, every category is searched. A TEST that matches nothing is an error.

${BOLD}Test Levels:${NC}
  --quick         Run the unit tests only
  --standard      Run the unit and functional tests (default)
  --full          Also run the integration, performance and workflow tests
  --ci            Run the tests of --full in CI mode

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

  optional_plugin_test clones every Neovim plugin from GitHub. No option runs it,
  not even --all: set NETWORK_TESTS=1.

${BOLD}Output Options:${NC}
  -v, --verbose   Show detailed output
  -d, --debug     Enable debug logging
  --no-color      Disable colored output
  --junit         Write a JUnit XML report to test/test-results.xml

${BOLD}Execution Options:${NC}
  -j, --jobs N    Run N test files at the same time (default: 1).
                  Performance and stress tests always run one at a time.
  --parallel      Run one test file per processor core
  --bail          Stop on first failure
  --exclude PAT   Exclude tests whose path below test/ matches a regex

${BOLD}Examples:${NC}
  $COMMAND                          # Run standard tests
  $COMMAND --quick                  # Run the unit tests
  $COMMAND --unit nvim              # Run Neovim unit tests
  $COMMAND unit/nvim/init_zsh_test.zsh  # Run one test file
  $COMMAND integration/setup        # Run the setup integration tests
  $COMMAND --full --ci              # Full CI test run
  $COMMAND --debug "*_zsh_test.zsh"  # Debug specific tests

${BOLD}Environment Variables:${NC}
  TEST_TMP_DIR    Where to create the temporary directory of the run
                  (default: /tmp)
  TEST_TIMEOUT    Time limit for each test file, in seconds (default: 120, and more
                  for the few files that need it)
  NETWORK_TESTS   Set to 1 to run optional_plugin_test
  REQUIRE_NVIM_PLUGINS
                  Set to 1 to fail, not skip, a test that needs Neovim plugins
                  when they are not installed
  CI              Set to 1 for CI mode: plain output
  DEBUG, VERBOSE  Set to 1 for debug or detailed output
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

# Print the time limit for a test, in seconds. It is there for files that hang and does not
# judge how fast a file is. So it leaves room for a busy machine, and a few jobs are enough to
# make it busy: a file that takes 20 s alone can then need 60 s.
time_limit() {
  local file="$1" limit=120

  # Clones every Neovim plugin, if it is asked to.
  [[ "${file:t}" == optional_plugin_test.zsh ]] && limit=600

  # Runs the test files that switch themes once more, all at the same time.
  [[ "$file" == unit/config/theme_isolation_test.zsh ]] && limit=300

  # Starts this runner about a hundred times.
  [[ "$file" == unit/framework/runner_test.zsh ]] && limit=300

  # Starts a shell for every case, and waits a second for each ssh agent that does not answer:
  # 75 s alone, and 240 s on a machine that starts many new programs at the same time.
  [[ "$file" == unit/config/zsh_startup_test.zsh ]] && limit=480

  print "${TEST_TIMEOUT:-$limit}"
}

# Set `reply` to the whole environment of a test, as NAME=value: a home of its own, and nothing
# from the shell that the runner was started in except for the names below. The rest leads out
# of the sandbox (running programs, access tokens, settings of the user) or lets a test pass on
# one machine and fail on another. test/README.md lists what tests may rely on.
# Usage: test_environment <directory of the test>
test_environment() {
  local dir="$1" home="$1/home" name ctype=""
  local -a passed_on=(USER LOGNAME SHELL TMPDIR LANG CI CI_MODE GITHUB_ACTIONS
    REQUIRE_NVIM_PLUGINS NETWORK_TESTS)
  # Plugins are downloaded through the proxy of the network. Its address can hold a password.
  [[ "${NETWORK_TESTS:-0}" == 1 ]] && passed_on+=(http_proxy https_proxy no_proxy)

  reply=()
  # Only exported ones: the runner has variables of its own with some of these names.
  for name in "${passed_on[@]}"; do
    [[ "${parameters[$name]:-}" == *export* ]] && reply+=("$name=${(P)name}")
  done

  # sort, comm and the (o) of zsh follow the collation of the locale, which glibc, macOS and
  # the Rust coreutils each implement differently. Tests compare such output with fixed text,
  # so they sort by bytes. LC_ALL would overrule that: it only names the character set here.
  for name in LC_CTYPE LC_ALL; do
    [[ "${parameters[$name]:-}" == *export* && -n "${(P)name}" ]] && ctype="${(P)name}"
  done
  [[ -n "$ctype" ]] && reply+=(LC_CTYPE="$ctype")
  reply+=(LC_COLLATE=C)

  # Without tmux the guard would make it look installed.
  whence -p tmux >/dev/null && reply+=(PATH="$GUARD_DIR:$PATH") || reply+=(PATH="$PATH")

  reply+=(
    TMUX_GUARD_LIVE="${TMUX_GUARD_LIVE-${${TMUX:-}%%,*}}"
    HOME="$home"
    REAL_HOME="$REAL_HOME"
    DOTFILES_DIR="$DOTFILES_DIR"
    TEST_DIR="$TEST_DIR"
    DEBUG="$DEBUG"
    VERBOSE="$VERBOSE"
    XDG_CONFIG_HOME="$home/.config"
    XDG_CACHE_HOME="$home/.cache"
    XDG_STATE_HOME="$home/.local/state"
    XDG_DATA_HOME="$home/.local/share"
    TEST_TMP_DIR="$dir/tmp"
    TEST_STAND_IN="$RUN_ROOT/stand_in"
    TMUX_TMPDIR="$dir"
    GIT_CONFIG_GLOBAL="$RUN_ROOT/gitconfig"
    GIT_AUTHOR_NAME="Test User"
    GIT_AUTHOR_EMAIL="test@example.com"
    GIT_COMMITTER_NAME="Test User"
    GIT_COMMITTER_EMAIL="test@example.com"
  )
  [[ -d "$RUN_ROOT/data/zinit/zinit.git" ]] \
    && reply+=(ZINIT_HOME="$home/.local/share/zinit/zinit.git")
  # Tools that look for their installation in the home directory
  [[ -d "${PYENV_ROOT:-$REAL_HOME/.pyenv}" ]] \
    && reply+=(PYENV_ROOT="${PYENV_ROOT:-$REAL_HOME/.pyenv}")
}

# Start a test in the background. Its directory holds the output, the counters,
# its home and its TEST_TMP_DIR, which are separate because tests may empty the
# latter. The names are short to keep socket paths below their limit.
# Usage: start_test <path below test/>
start_test() {
  local file="$1" dir entry live=0
  local -a reply command

  TEST_LIMIT[$file]="$(time_limit "$file")"
  log DEBUG "Running $file (limit: $TEST_LIMIT[$file] s)"
  TEST_ID[$file]=$((${#TEST_ID} + 1))
  dir="$RUN_ROOT/$TEST_ID[$file]"
  zf_mkdir -p "$dir/tmp" "$dir/home"/{.config,.cache/nvim,.local/state,.local/share}
  if [[ -d "$DOTFILES_DIR/src/neovim" ]]; then
    link_tree "$DOTFILES_DIR/src/neovim" "$dir/home/.config/nvim" 0
    # lazy.nvim writes to the lock file when it installs something.
    if [[ -f "$dir/home/.config/nvim/lazy-lock.json" ]]; then
      zf_rm -f "$dir/home/.config/nvim/lazy-lock.json"
      cp "$DOTFILES_DIR/src/neovim/lazy-lock.json" "$dir/home/.config/nvim/"
    fi
  fi
  for entry in "$RUN_ROOT"/data/*(N/); do
    [[ "${entry:t}" == nvim ]] || zf_ln -s "$entry" "$dir/home/.local/share/${entry:t}"
  done
  zf_mkdir -p "$dir/home/.local/share/nvim"
  for entry in "$RUN_ROOT"/data/nvim/*(N/); do
    zf_ln -s "$entry" "$dir/home/.local/share/nvim/${entry:t}"
  done
  [[ -f "$RUN_ROOT/mason-registry-update" ]] \
    && cp "$RUN_ROOT/mason-registry-update" "$dir/home/.cache/nvim/"

  test_environment "$dir"
  reply+=(TEST_TIMEOUT="$TEST_LIMIT[$file]")
  if (( VERBOSE && JOBS == 1 )) && [[ -t 1 ]]; then
    # With one test at a time its output can be shown while it runs.
    live=1
    (( NO_COLOR )) && reply+=(NO_COLOR=1)
  fi
  # In a session of its own a test has no terminal. On the one of the user it would be a program in
  # the background, and the system stops such a program, until its time limit here, when it changes
  # the settings of the terminal, as `read -d` does. Linux has setsid(1), and macOS has perl, which
  # gets no locale because it warns about one that is not installed. Both keep the process id.
  if (( $+commands[setsid] )); then
    command=(setsid)
  elif (( $+commands[perl] )); then
    command=(env -i PATH="$PATH" perl -MPOSIX=setsid -e 'setsid(); exec @ARGV; die')
  fi
  command+=(env -i "${reply[@]}")
  if (( $+commands[gtimeout] )); then
    command+=(gtimeout --kill-after=5 "$TEST_LIMIT[$file]")
  elif (( $+commands[timeout] )); then
    command+=(timeout --kill-after=5 "$TEST_LIMIT[$file]")
  fi
  command+=(zsh "$RUN_ROOT/wrapper.zsh" "$TEST_DIR/$file" "$dir/counts")

  TEST_STARTED[$file]=$EPOCHREALTIME
  if (( live )); then
    "${command[@]}" 2>&1 </dev/null &
  else
    "${command[@]}" >"$dir/output.log" 2>&1 </dev/null &
  fi
  TEST_PID[$file]="$!" # zsh does not expand an unquoted $! here
}

# Record the tests that have finished. Returns 1 when there is none.
collect_finished() {
  local file rc found=1
  local -i duration
  for file in "${(@k)TEST_PID}"; do
    kill -0 "$TEST_PID[$file]" 2>/dev/null && continue
    wait "$TEST_PID[$file]" 2>/dev/null
    rc=$?
    TEST_STATUS[$file]=$rc
    duration=$((EPOCHREALTIME - TEST_STARTED[$file]))
    TEST_DURATION[$file]=$duration
    stop_test_processes "$file"
    unset "TEST_PID[$file]"
    found=0
  done
  return $found
}

# Stop the tests that are still running and wait until they are gone, so that
# their directories can be removed.
stop_running_tests() {
  local file
  for file in "${(@k)TEST_PID}"; do
    kill -TERM "$TEST_PID[$file]" 2>/dev/null
  done
  for file in "${(@k)TEST_PID}"; do
    wait "$TEST_PID[$file]" 2>/dev/null
    stop_test_processes "$file"
    remove_test_dir "$file"
  done
  TEST_PID=()
}

# Stop what a test has left running, whatever its result is. Its own process has ended, and
# TEST_PID still has the id of that.
# Usage: stop_test_processes <path below test/>
stop_test_processes() {
  # An empty part would turn the pattern below into "/", which matches nearly every process.
  [[ -n "${RUN_ROOT:-}" && -n "${TEST_ID[$1]:-}" ]] || return 0
  local dir="$RUN_ROOT/$TEST_ID[$1]" group="${TEST_PID[$1]:-}" socket
  local -aU names

  for socket in "$dir"/**/tmux-<->/*(N=); do
    # A link can lead to the socket of a server that is not the test's own.
    [[ "${socket:A}" == "${dir:A}"/* ]] || continue
    "$GUARD_DIR/tmux" -S "$socket" kill-server 2>/dev/null
  done

  # A test is in a process group that has the id of its first process, because of its session or
  # else of `timeout`. What it has only just stopped gets up to a second to end.
  [[ "$group" == <2-> ]] || group=""
  repeat 50; do
    [[ -n "$group" ]] && kill -0 -- "-$group" 2>/dev/null || { group=""; break; }
    zselect -t 2
  done
  if [[ -n "$group" ]]; then
    names=(${${(f)"$(pgrep -l -g "$group" 2>/dev/null)"}#* })
    kill -KILL -- "-$group" 2>/dev/null
    TEST_LEFT[$1]="${(j:, :)names}"
  fi

  # Tmux servers with a socket elsewhere, and programs with a terminal of their own, are in no such
  # group. They have the unique directory of the test in their command line.
  pkill -KILL -f -- "$dir/" 2>/dev/null
  return 0
}

# Usage: remove_test_dir <path below test/>
remove_test_dir() {
  [[ -n "${RUN_ROOT:-}" && -n "${TEST_ID[$1]:-}" ]] || return 0
  rm -rf "$RUN_ROOT/$TEST_ID[$1]"
}

# Print the part of a failed test's output that explains the failure: each
# failed check with the name of its test case, then the end of the output.
# Usage: print_failure <line of output>...
print_failure() {
  local tail_lines=20 i case_line="" in_failure=0
  local -a lines=("$@")
  local tail_start=$((${#lines} - tail_lines + 1))
  (( tail_start < 1 )) && tail_start=1

  for ((i = 1; i < tail_start; i++)); do
    if [[ "$lines[i]" == *▶* ]]; then
      case_line="$lines[i]"
      in_failure=0
    elif [[ "$lines[i]" == *"✗ FAILED"* ]]; then
      [[ -n "$case_line" ]] && print -r -- "$case_line"
      case_line=""
      in_failure=1
      print -r -- "$lines[i]"
    elif (( in_failure )) && [[ "$lines[i]" == "    "* ]]; then
      # The compared values and the line of the test
      print -r -- "$lines[i]"
    else
      in_failure=0
    fi
  done
  (( tail_start > 1 )) && print -r -- "... last $tail_lines lines of output:"
  print -rl -- "${(@)lines[tail_start,-1]}"
}

# Count a finished test and print its result. Returns 1 when it failed.
# Usage: report_test <path below test/>
report_test() {
  local file="$1" name="${1:t:r}" rc="$TEST_STATUS[$1]" duration="$TEST_DURATION[$1]"
  local dir="$RUN_ROOT/${TEST_ID[$1]:-none}" failed_checks=0 reason title message _
  local limit="$TEST_LIMIT[$1]" timed_out=0 again=""
  local -a skip_reasons output

  # A failed assertion fails the test whatever its exit status is.
  if [[ -s "$dir/counts" ]]; then
    skip_reasons=("${(@f)$(<$dir/counts)}")
    read -r _ failed_checks _ <<<"$skip_reasons[1]"
    shift skip_reasons
  fi
  (( failed_checks > 0 )) && [[ $rc -eq 0 || $rc -eq 77 ]] && rc=1

  # `timeout` exits with 124, or 137 when it had to use SIGKILL. It also sends SIGCONT, which is
  # 19 on macOS, and there `wait` in zsh can return that instead. A file can end with one of
  # these by itself, for example after a `timeout` of its own, but then it ends in time.
  (( duration >= limit )) && [[ "$rc" == (19|124|137|143) ]] && timed_out=1
  # Seen in time, a file that gets slower can be repaired before it is killed.
  (( ! timed_out && duration * 2 > limit )) && SLOW_TESTS+=("$name: ${duration}s of ${limit}s")

  if [[ -f "$dir/output.log" ]] && use_color; then
    output=("${(@f)$(<$dir/output.log)}")
  elif [[ -f "$dir/output.log" ]]; then
    output=("${(@f)$(strip_escapes <$dir/output.log)}")
  fi
  clear_progress
  (( VERBOSE )) && (( ${#output} )) && print -rl -- "${output[@]}"
  if (( ${+TEST_LEFT[$file]} && ! timed_out )); then
    log WARN "$name left processes running${TEST_LEFT[$file]:+: $TEST_LEFT[$file]} (now stopped)"
  fi

  if (( rc == 0 )); then
    (( ${#skip_reasons} )) && duration+="s, ${#skip_reasons} skipped" || duration+="s"
    log SUCCESS "$name ($duration)"
    ((PASSED++))
    TEST_RESULTS+=("$name|pass|$TEST_DURATION[$file]|")
    SKIPPED_CHECKS+=("${(@)skip_reasons/#/$name: }")
    remove_test_dir "$file"
    return 0
  fi

  if (( rc == 77 )); then
    # automake convention: the file cannot run here, e.g. a tool is missing
    reason="${(j:; :)skip_reasons}"
    reason="${reason:-${output[-1]:-no reason given}}"
    log WARN "$name - SKIPPED ($reason)"
    ((SKIPPED++))
    TEST_RESULTS+=("$name|skip|$duration|$reason")
    remove_test_dir "$file"
    return 0
  fi

  ((FAILED++))
  if (( timed_out )); then
    title="TIMEOUT (killed after ${limit}s; TEST_TIMEOUT sets another limit)"
    message="TIMEOUT after ${limit}s"
    again="TEST_TIMEOUT=$((limit * 2)) "
  else
    title="EXIT $rc"
    # A range that starts before the first line would be empty.
    (( ${#output} > 5 )) && message="${(j: :)output[-5,-1]}" || message="${(j: :)output}"
    message="Exit code $rc${message:+: $message}"
  fi
  log FAIL "$name - $title"
  TEST_RESULTS+=("$name|fail|$duration|$message")
  gh_annotation "error" "$TEST_DIR/$file" "Test failed: $name - $title"

  if (( ${#output} && ! VERBOSE )); then
    print_failure "${output[@]}"
  fi
  if [[ -f "$dir/output.log" ]]; then
    print -r -- "Full output: $dir/output.log"
  else
    print -r -- "Files of the test: $dir"
  fi
  print -r -- "Run it again:  $again${(q-)TEST_DIR}/runner.zsh ${(q-)file} -v"
  return 1
}

# Run the selected tests of a category, up to JOBS at a time, and report them in
# order. Returns 1 when --bail ends the run.
run_test_category() {
  local category="$1" jobs="$JOBS"
  local -a test_files=("${(@)${(@M)SELECTION:#$category:*}#$category:}")
  local total=${#test_files} started=0 reported=0 file

  log INFO "Running $category tests..."
  log INFO "Found $total $category test(s)"

  # These measure time and load, so nothing else may run next to them.
  [[ "$category" == (performance|stress) ]] && jobs=1

  show_progress 1 "$total"
  while (( reported < total )); do
    while (( started < total && ${#TEST_PID} < jobs )); do
      ((started++))
      start_test "$test_files[started]"
    done

    # Poll, because zsh cannot wait for whichever of several jobs ends first.
    collect_finished || (( ${#TEST_PID} == 0 )) || zselect -t 2

    while (( reported < total )); do
      file="$test_files[reported+1]"
      (( ${+TEST_STATUS[$file]} )) || break
      ((reported++))
      if ! report_test "$file" && (( BAIL_ON_FAIL )); then
        stop_running_tests
        return 1
      fi
      (( reported < total )) && show_progress "$((reported + 1))" "$total"
    done
  done

  echo
  return 0
}

# ============================================================================
# TEST ENVIRONMENT
# ============================================================================

cpu_count() {
  getconf _NPROCESSORS_ONLN 2>/dev/null || print 1
}

# Recreate a directory with links to the files of another one. Directories are
# recreated down to a depth and linked below it. A program that adds, replaces or
# removes something above that depth changes only the copy.
# Usage: link_tree <from> <to> <depth>
link_tree() {
  local from="$1" to="$2" depth="$3" dir
  local -a entries

  zf_mkdir -p "$to"
  if (( depth == 0 )); then
    entries=("$from"/*(ND))
  else
    entries=("$from"/*(ND^-/))
    for dir in "$from"/*(ND-/); do
      link_tree "$dir" "$to/${dir:t}" $((depth - 1))
    done
  fi
  (( ${#entries} )) && zf_ln -s "${entries[@]}" "$to/"
  return 0
}

# Prepare the installed plugins for the tests.
#
# Tests use what is installed so that they need no network, but must not change
# it: lazy.nvim installs what it misses, and Mason downloads its registry once a
# day. All tests share the result, because it takes too long to make for each.
prepare_plugins() {
  local data="${XDG_DATA_HOME:-$REAL_HOME/.local/share}"
  local state="${XDG_CACHE_HOME:-$REAL_HOME/.cache}/nvim/mason-registry-update"
  local dir
  local -a state_lines

  # lazy.nvim only accepts real directories as installed plugins.
  for dir in nvim/lazy nvim/mason nvim/site zinit; do
    [[ -d "$data/$dir" ]] && link_tree "$data/$dir" "$RUN_ROOT/data/$dir" 1
  done

  # blink.cmp keeps a downloaded library in its directory and replaces it when it belongs to
  # another release. In a copy, a test cannot change the one that is installed.
  if [[ -d "$data/nvim/lazy/blink.cmp/target" ]]; then
    zf_rm -f "$RUN_ROOT/data/nvim/lazy/blink.cmp/target"
    cp -R "$data/nvim/lazy/blink.cmp/target" "$RUN_ROOT/data/nvim/lazy/blink.cmp/target"
  fi

  if [[ -d "$data/nvim/mason/registries" ]]; then
    rm -rf "$RUN_ROOT/data/nvim/mason/registries"
    cp -R "$data/nvim/mason/registries" "$RUN_ROOT/data/nvim/mason/registries"
    # A checksum and the time of the last download. A current time stops Mason
    # from downloading the registry again in every test.
    if [[ -f "$state" ]]; then
      state_lines=("${(@f)$(<$state)}")
      print -rn -- "$state_lines[1]"$'\n'"$EPOCHSECONDS" >"$RUN_ROOT/mason-registry-update"
    fi
  fi
}

setup_test_environment() {
  zf_mkdir -p "$TMP_PARENT"
  RUN_ROOT="$(mktemp -d "${TMP_PARENT:A}/dotfiles_test.XXXXXX")" || exit 1

  prepare_plugins
  cat >"$RUN_ROOT/gitconfig" <<'EOT'
[init]
	defaultBranch = main
[safe]
	directory = *
EOT
  write_wrapper >"$RUN_ROOT/wrapper.zsh"
  # Read only, so that a test which writes to a stand-in by mistake gets an error.
  install -m 555 "$TEST_DIR/lib/stand_in.sh" "$RUN_ROOT/stand_in"
  log DEBUG "Test environment ready: $RUN_ROOT"
}

# Print the script that runs one test file.
# Usage of the script: wrapper.zsh <test file> <file for the counters>
write_wrapper() {
  cat <<'EOT'
#!/usr/bin/env zsh
# Without the helpers a test could only fail in confusing ways.
source "$TEST_DIR/lib/test_helpers.zsh" || exit 1

# Tests that source src/zsh/zshrc must never trigger zinit's network
# bootstrap (sandboxed HOMEs have no zinit checkout).
export DOTFILES_SKIP_ZINIT_INSTALL=1

# Report the counters and the reasons for skipped checks to the runner. Many
# test files end with an unconditional `exit 0`, so the exit status alone does
# not show a failed assertion. zshexit also runs when a test sets its own EXIT
# trap. A subshell that calls `exit` reports as well, but the test ends after it
# and replaces that.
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
EOT
}

# Remove the directory of this run, unless it holds the output of a failed test.
cleanup_test_environment() {
  [[ -n "$RUN_ROOT" ]] || return 0
  (( FAILED )) || rm -rf "$RUN_ROOT"
}

# Stop on a signal: end the running tests, show the results so far and clean up.
# Usage: interrupt <exit status>
interrupt() {
  trap '' HUP INT TERM
  INTERRUPTED=1
  if [[ -n "$RUN_ROOT" ]]; then
    clear_progress
    stop_running_tests
    TOTAL_TIME=$((EPOCHSECONDS - RUN_STARTED))
    generate_report
  fi
  exit "$1"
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

  if (( ${#SLOW_TESTS} )); then
    echo "${YELLOW}Slow Tests (more than half of the time limit):${NC}"
    echo "$subsep"
    print -rl -- "  ${(@)^SLOW_TESTS}"
    echo
  fi

  if (( ${#SKIPPED_CHECKS} )); then
    echo "${YELLOW}Skipped Checks:${NC}"
    echo "$subsep"
    print -rl -- "  ${(@)^SKIPPED_CHECKS}"
    echo
  fi

  if (( INTERRUPTED )); then
    echo "${RED}${BOLD}Interrupted: not every selected test ran${NC}"
  elif [[ $FAILED -eq 0 && $PASSED -eq 0 ]]; then
    echo "${YELLOW}${BOLD}No test ran: everything was skipped${NC}"
  elif [[ $FAILED -eq 0 ]]; then
    echo "${GREEN}${BOLD}All tests passed!${NC}"
  else
    echo "${RED}${BOLD}Tests failed!${NC}"
  fi

  echo "$sep"
}

# Print text that can be put into an XML element or attribute. XML allows neither
# control characters nor bytes that are not valid UTF-8, not even escaped.
xml_escape() {
  if [[ "$1" != *[^A-Za-z0-9_-]* ]]; then
    print -r -- "$1" # which is most names, without starting five processes
    return
  fi
  print -r -- "$1" | strip_escapes | LC_ALL=C tr -d '\000-\010\013\014\016-\037' \
    | iconv -c -f UTF-8 -t UTF-8 \
    | LC_ALL=C sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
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

    name="$(xml_escape "$name")"
    message="$(xml_escape "$message")"

    print -r -- "    <testcase name=\"$name\" classname=\"dotfiles\" time=\"$duration\">" \
      >>"$report_file"

    case "$test_status" in
      fail)
        print -r -- "      <failure message=\"Test failed\">$message</failure>" >>"$report_file"
        ;;
      skip)
        print -r -- "      <skipped message=\"$message\"/>" >>"$report_file"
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
  RUN_STARTED=$EPOCHSECONDS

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
        (( VERBOSE )) || VERBOSE=1
        shift
        ;;
      -d | --debug)
        DEBUG=1
        (( VERBOSE )) || VERBOSE=1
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
      -j | --jobs)
        [[ "${2:-}" == <1-> ]] || usage_error "$1 needs a number of test files, 1 or more"
        JOBS="$2"
        shift 2
        ;;
      --parallel)
        JOBS="$(cpu_count)"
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

  [[ "${TEST_TIMEOUT:-1}" == <1-> ]] \
    || usage_error "TEST_TIMEOUT needs a number of seconds, 1 or more: $TEST_TIMEOUT"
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
  echo "Categories: ${(j:, :)${(@u)SELECTION%%:*}}"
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

  TOTAL_TIME=$((EPOCHSECONDS - RUN_STARTED))

  # Generate reports
  generate_report
  (( JUNIT )) && generate_junit_report "$TEST_DIR/test-results.xml"
  generate_github_summary

  # Exit with appropriate code
  (( FAILED == 0 && PASSED > 0 )) && exit 0
  exit 1
}

# These are set here because zsh runs an EXIT trap that is set inside a function
# when that function returns.
trap cleanup_test_environment EXIT
trap 'interrupt 129' HUP
trap 'interrupt 130' INT
trap 'interrupt 143' TERM

main "$@"
