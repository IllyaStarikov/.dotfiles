#!/usr/bin/env zsh
# Shared test helpers and utilities

# The path of this file can be relative, so it is used only before the change of directory.
typeset -g __TEST_LIB="${${(%):-%x}:A:h}"

# The runner sets these. A test file that is started directly tests the checkout it is in.
export TEST_DIR="${${TEST_DIR:-${__TEST_LIB:h}}:a}"
export DOTFILES_DIR="${${DOTFILES_DIR:-${TEST_DIR:h}}:a}"

# Let a signal end the file with `exit`, because zsh runs the EXIT trap and the exit hooks, which
# remove directories, only then. The runner stops a file with timeout(1), which sends TERM twice,
# and only the first signal counts. A trap must not replace itself with `trap ""` for that: when
# the second signal is handled inside the first one, zsh 5.9 goes on with a trap that is gone, and
# crashes. A second call keeps the count.
exit_on_signals() {
  typeset -gi __SIGNALS
  trap '(( __SIGNALS++ )) || exit 129' HUP
  trap '(( __SIGNALS++ )) || exit 130' INT
  trap '(( __SIGNALS++ )) || exit 143' TERM
}

# Such a file also gets a temporary directory, which is removed when this process ends.
zmodload zsh/system
if [[ -z "${TEST_TMP_DIR:-}" ]]; then
  TEST_TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-test.XXXXXX")" || exit 1
  TEST_TMP_DIR="${TEST_TMP_DIR:A}"
  typeset -gr __OWN_TMP_DIR="$TEST_TMP_DIR" __TMP_DIR_OWNER="$sysparams[pid]"
  exit_on_signals
fi
export TEST_TMP_DIR="${TEST_TMP_DIR:a}"

# Every test starts in there, whoever starts it. In the checkout, a name that is relative by
# mistake, or an `ln -s` that lost its second argument, would leave files behind.
# A file that loads the helpers again stays where it is.
if (( ! ${+__TEST_SUBSHELL} )); then
  { [[ -d "$TEST_TMP_DIR" ]] || mkdir -p "$TEST_TMP_DIR" } && cd "$TEST_TMP_DIR" || exit 1
fi

# Sort by bytes, as under the runner: the collation of a locale differs between systems, and
# tests compare sorted output with fixed text. LC_ALL would overrule LC_COLLATE.
if [[ -n "${LC_ALL:-}" ]]; then
  export LC_CTYPE="$LC_ALL"
  unset LC_ALL
fi
export LC_COLLATE=C

# Keep every tmux command of a test, and of the code it runs, away from the live server:
# plain tmux gets there through $TMUX, and through /tmp when $TMUX_TMPDIR is gone.
# See test/lib/guard/tmux. Once set, TMUX_GUARD_LIVE stays: a server that $TMUX names
# later is one that a test has started. Without tmux the guard is left out, so that a
# test which asks for tmux learns that it is missing.
() {
  local guard="$__TEST_LIB/guard"
  whence -p tmux >/dev/null && path=("$guard" "${(@)path:#$guard}")
  export TMUX_GUARD_LIVE="${TMUX_GUARD_LIVE-${${TMUX:-}%%,*}}"
}
typeset -g __STAND_IN="$__TEST_LIB/stand_in.sh"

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

# Remove the temporary directory if this process has made it. Its children also run the exit
# hooks: subshells, and the child of zpty, where ZSH_SUBSHELL is the same as here.
_remove_own_tmp_dir() {
  [[ "${__TMP_DIR_OWNER:-}" == "$sysparams[pid]" ]] || return 0
  trap '' HUP INT TERM # also for rm, which a signal to the process group would stop
  # A tmux server may still use a socket in there. When the directory is gone, its programs
  # would talk to the live server instead.
  local -a sockets=("$__OWN_TMP_DIR"/**/*(DN=))
  if (( ${#sockets} )); then
    print -r -- "Not removed, because of a socket in it: $__OWN_TMP_DIR"
  else
    command -p rm -rf -- "$__OWN_TMP_DIR" # -p: the file may have changed PATH
  fi
}

# A failed check fails the test file, whatever its last command returned: many files end
# in `exit 0`. An EXIT trap of the file does not get in the way of this, and still finds the
# temporary directory. Subshells inherit the counters, but their exit status answers another
# question. This is one function because zsh calls only the first one after an `exit` inside
# a function.
(( ${+__TEST_SUBSHELL} )) || typeset -gi __TEST_SUBSHELL=$ZSH_SUBSHELL
_exit_with_failures() {
  local rc=$?
  (( ZSH_SUBSHELL == __TEST_SUBSHELL )) || return 0
  _remove_own_tmp_dir
  (( ${FAILED:-0} > 0 )) && [[ "$rc" == (0|77) ]] && exit 1
  return 0
}
typeset -ga zshexit_functions
zshexit_functions=("${(@)zshexit_functions:#_exit_with_failures}" _exit_with_failures)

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

# Record a failure. The message is printed with its later lines indented, followed by the
# line of the test file that failed.
fail() {
  local frame file location="" newline=$'\n'
  # The first caller outside this directory is the test itself. A frame has the path that was given
  # to `source`, which can be relative, so only the names of the file and its directory count.
  for frame in "${funcfiletrace[@]}"; do
    file="${frame%:*}"
    [[ "${file:h:t}" == lib && -e "$__TEST_LIB/${file:t}" ]] && continue
    location="$frame"
    break
  done

  echo -en "  ${RED}✗ FAILED${NC}: "
  # Later lines are indented like the location: those are the lines that the runner shows.
  print -r -- "${${1:-Test failed}//$newline/$newline    }"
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

# True when the Neovim plugins are installed. Most CI jobs do not install them, so a test that
# starts the whole configuration skips when this returns non-zero: without its plugins, Neovim
# prints "Plugin X is not installed" and stops in the middle of autocommands.
#
# With REQUIRE_NVIM_PLUGINS=1, missing plugins fail the test file. A CI job that installs them
# sets this, because it would pass without having tested anything if they were not found.
nvim_plugins_synced() {
  local lazy_root="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
  # The configuration clones lazy.nvim itself when it starts, so that one alone does not count.
  # The other two stand for the rest: the first plugin that is loaded, and one for completion.
  [[ -d "$lazy_root/lazy.nvim" && -d "$lazy_root/tokyonight.nvim" && -d "$lazy_root/blink.cmp" ]] \
    && return
  [[ "${REQUIRE_NVIM_PLUGINS:-0}" == 1 ]] || return 1
  fail "The Neovim plugins are not installed in $lazy_root, but REQUIRE_NVIM_PLUGINS is set"
  exit 1
}

# Skip the test because a plugin is not installed, or fail it with REQUIRE_NVIM_PLUGINS=1: where
# every plugin has to be there, a skip would hide that one has a new name or is gone.
# Usage: missing_plugin <plugin>
missing_plugin() {
  if [[ "${REQUIRE_NVIM_PLUGINS:-0}" == 1 ]]; then
    fail "$1 is not installed, but REQUIRE_NVIM_PLUGINS is set"
  else
    skip "$1 is not installed"
  fi
}

# Skip the whole file, for example when it needs a tool that is not installed.
# Usage: skip_file <reason>
skip_file() {
  skip "$1"
  exit 77
}

# Test suite functions for organization
describe() {
  echo -e "\n${CYAN}━━━ $1 ━━━${NC}"
}

it() {
  test_case "$1"
  return 0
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

# Replace a program: make an executable that runs the shell commands (bash) from standard input.
# Put its directory in front of PATH. The commands are in <path>.sh. To change them, write to that
# file or call this again: <path> itself is a link to a program that all stand-ins share.
# Usage: stand_in <path> <<<'echo "git $*" >>"$RECORD"'
stand_in() {
  # A copy of stand_in.sh, so that no write through a link can reach the checkout. The runner
  # makes one for all tests of a run, because macOS checks each new program at its first start.
  local program="${TEST_STAND_IN:-}"
  if [[ ! -x "$program" ]]; then
    program="$TEST_TMP_DIR/.stand_in"
    [[ -x "$program" ]] || command -p install -m 555 "$__STAND_IN" "$program"
  fi
  # Start it once now and not while a test waits for it: macOS can take seconds for that check.
  if [[ ! -e "$program.checked" ]]; then
    : >|"$program.sh" && "$program" </dev/null && : >|"$program.checked"
  fi
  { cat >|"$1.sh" && ln -sfn "$program" "$1" && [[ -x "$1" ]] } && return
  # The test must not go on and start the real program.
  fail "Cannot create the stand-in $1"
  exit 1
}

# Fill a directory with links to the programs of the system and to zsh, but not to the named
# commands. With this directory as PATH, code runs as if those were not installed. tmux is always
# left out: on Linux it is one of the system's programs, and a link to it would bypass the guard.
# Usage: system_tools_without <directory> <command>...
system_tools_without() {
  local bin="$1" name
  mkdir -p "$bin" || return
  # GNU ln complains about names that are in both directories, which can be the same one.
  ln -sf /usr/bin/* /bin/* "$bin/" 2>/dev/null
  ln -sf "$(whence -p zsh)" "$bin/zsh"
  for name in tmux "${@:2}"; do rm -f "$bin/$name"; done
}

# Print one line for each entry below a directory: links with their target, files with a checksum.
# Two of these texts show whether something has changed there.
# Usage: snapshot_dir <directory>
snapshot_dir() {
  local entry
  # An empty name would stand for the whole disk.
  [[ -d "$1" ]] || { print -r -- "not a directory: $1"; return 1; }
  for entry in "$1"/**/*(DN); do
    if [[ -L "$entry" ]]; then
      print -r -- "$entry -> $(readlink "$entry")"
    elif [[ -f "$entry" ]]; then
      print -r -- "$entry $(cksum <"$entry")"
    else
      print -r -- "$entry"
    fi
  done
}

# Keep theme switches away from the user's live setup. Call this before running
# `theme` or switch-theme.sh. A temporary XDG_CONFIG_HOME alone is not enough:
# the switcher also reloads the running tmux server, recolors the terminal, and
# makes every kitty that pgrep finds read its configuration again.
sandbox_theme() {
  export HOME="$TEST_TMP_DIR/theme_home"
  export XDG_CONFIG_HOME="$HOME/.config"
  export XDG_CACHE_HOME="$HOME/.cache"
  export TMUX_TMPDIR="$HOME"  # no server here, so there is nothing to reload
  export THEME_TTY=/dev/null
  # The switcher reads these. The runner exports DEBUG and VERBOSE for its options -d and -v.
  unset TMUX TMUX_PANE DEBUG VERBOSE THEME_LIGHT THEME_DARK
  mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$HOME/stand-ins"
  stand_in "$HOME/stand-ins/pgrep" <<<'exit 1'
  path=("$HOME/stand-ins" "${(@)path:#$HOME/stand-ins}")
}

# Assertion helpers
#
# Every assertion takes an optional message as its last argument. A failure
# prints that message and then the values that were compared.

# Fail with the caller's message, if there is one, and the detail.
# Usage: _assertion_failed <message> <detail>
_assertion_failed() {
  local newline=$'\n'
  fail "${1:+$1$newline}$2"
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
    _assertion_failed "${3:-}" "expected to contain: $2"$'\n'"actual: $(_excerpt "$1")"
  fi
}

assert_not_contains() {
  if [[ -z "$2" ]]; then
    _assertion_failed "${3:-}" "The text to look for is empty"
  elif [[ "$1" == *"$2"* ]]; then
    _assertion_failed "${3:-}" "expected not to contain: $2"$'\n'"actual: $(_excerpt "$1")"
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
