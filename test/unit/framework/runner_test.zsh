#!/usr/bin/env zsh
# Self-tests for test/runner.zsh.
#
# Each case runs a copy of the real runner over a small fixture tree, so test
# selection, counting and exit status are observed from the outside. The checks
# use plain conditions and this file sets its own exit status: the helpers and
# the runner are the code under test and cannot be trusted to report on
# themselves.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

readonly WORK="$(mktemp -d "$TEST_TMP_DIR/runner.XXXXXX")"
readonly FIXTURE="$WORK/repo"
readonly RAN_LOG="$WORK/ran.log"
typeset -i BROKEN=0 RUN_RC=0
RUN_OUT=""

mkdir -p "$FIXTURE/test" "$FIXTURE/src" "$WORK/home"
cp "$TEST_DIR/runner.zsh" "$FIXTURE/test/"
cp -R "$TEST_DIR/lib" "$FIXTURE/test/lib"
cp -R "$DOTFILES_DIR/src/lib" "$FIXTURE/src/lib"

# Usage: add_test <path below test/> <line>...
# Every fixture test records its own path, which shows what really ran.
add_test() {
  local file="$FIXTURE/test/$1"
  mkdir -p "${file:h}"
  {
    print -r -- "print -r -- ${(q)1} >>${(q)RAN_LOG}"
    print -r -- 'source "$TEST_DIR/lib/test_helpers.zsh"'
    print -rl -- "${@:2}"
  } >"$file"
}

# Usage: run_runner [NAME=value]... [-- runner arguments]
# The clean environment keeps CI variables and the outer run's TEST_TMP_DIR out.
# A stand-in file in the nested temp dir's parent proves nothing else is removed.
run_runner() {
  local -a vars
  while (( $# )) && [[ "$1" != -- ]]; do
    vars+=("$1")
    shift
  done
  (( $# )) && shift
  : >"$RAN_LOG"
  RUN_OUT="$(cd "$FIXTURE" && env -i PATH="$PATH" HOME="$WORK/home" \
    TEST_TMP_DIR="$WORK/nested" "${vars[@]}" \
    zsh "$FIXTURE/test/runner.zsh" "$@" 2>&1 </dev/null)"
  RUN_RC=$?
}

# Usage: check <description> <command>...
check() {
  test_case "$1"
  if "${@:2}"; then
    pass
  else
    (( BROKEN += 1 ))
    fail "exit status $RUN_RC, tests run: ${(j:, :)${(f)"$(<$RAN_LOG)"}}"$'\n'"$RUN_OUT"
  fi
}

exits() { (( RUN_RC == $1 )); }
says() { [[ "$RUN_OUT" == *"$1"* ]]; }
silent_about() { [[ "$RUN_OUT" != *"$1"* ]]; }

# True when exactly the named test files ran, each of them once.
ran() {
  local -a actual=(${(fo)"$(<$RAN_LOG)"}) expected=("${(@o)@}")
  [[ "${(F)actual}" == "${(F)expected}" ]]
}

# True for a passing run of exactly the named files.
selects() { exits 0 && ran "$@"; }

# True for a usage error that names the pattern and runs nothing.
rejects() { exits 2 && ran && says "$1" && silent_about "All tests passed"; }

add_test unit/nvim/init_zsh_test.zsh pass
add_test unit/nvim/keys_test.zsh pass
add_test unit/config/workflows_test.zsh pass
add_test functional/nvim_test.zsh pass
add_test functional/git_test.zsh pass
add_test integration/setup_one_test.zsh pass
add_test integration/setup_two_test.zsh pass
add_test integration/theme_test.zsh pass
add_test security_test.zsh pass
add_test e2e/flow_test.zsh pass
add_test e2e/runner.zsh pass
add_test e2e/docker-e2e-test.zsh pass

describe "Selecting tests"

run_runner -- unit/nvim/init_zsh_test.zsh
check "a file path below test/ runs that file" selects unit/nvim/init_zsh_test.zsh
check "the summary counts it" says "Total:       1"

run_runner -- test/unit/nvim/init_zsh_test.zsh
check "a path relative to the current directory works" selects unit/nvim/init_zsh_test.zsh

run_runner -- ./test/unit/nvim
check "a leading ./test/ works" selects unit/nvim/init_zsh_test.zsh unit/nvim/keys_test.zsh

run_runner -- "$FIXTURE/test/functional/git_test.zsh"
check "an absolute path works" selects functional/git_test.zsh

run_runner -- unit/nvim
check "a directory runs everything below it" \
  selects unit/nvim/init_zsh_test.zsh unit/nvim/keys_test.zsh

run_runner -- integration/
check "a category directory with a trailing slash works" selects \
  integration/setup_one_test.zsh integration/setup_two_test.zsh integration/theme_test.zsh

run_runner -- functional/nvim
check "a path prefix runs the files that start with it" selects functional/nvim_test.zsh

run_runner -- integration/setup
check "a path reaches a category outside the default level" \
  selects integration/setup_one_test.zsh integration/setup_two_test.zsh

run_runner -- --unit nvim
check "a word with a category flag stays inside the category" \
  selects unit/nvim/init_zsh_test.zsh unit/nvim/keys_test.zsh

run_runner -- "*_zsh_test.zsh"
check "a glob matches file names" selects unit/nvim/init_zsh_test.zsh

run_runner -- "unit/*/keys*"
check "a glob matches relative paths" selects unit/nvim/keys_test.zsh

run_runner -- functional/git unit/nvim/keys
check "several patterns are combined" selects functional/git_test.zsh unit/nvim/keys_test.zsh

run_runner -- "${FIXTURE:t}"
check "the location of the checkout is not matched" rejects "${FIXTURE:t}"

run_runner -- unit/config/workflows_test.zsh
check "a file in two categories runs once" selects unit/config/workflows_test.zsh

run_runner -- --workflows
check "--workflows runs the workflow tests" selects unit/config/workflows_test.zsh

run_runner -- --e2e
check "--e2e leaves out its own runner and the in-container script" selects e2e/flow_test.zsh

run_runner -- --all
check "--all runs every test file once" selects \
  unit/nvim/init_zsh_test.zsh unit/nvim/keys_test.zsh unit/config/workflows_test.zsh \
  functional/nvim_test.zsh functional/git_test.zsh integration/setup_one_test.zsh \
  integration/setup_two_test.zsh integration/theme_test.zsh security_test.zsh e2e/flow_test.zsh

run_runner -- --unit --exclude 'keys|workflows'
check "--exclude leaves out matching files" selects unit/nvim/init_zsh_test.zsh

run_runner -- --unit --exclude "${FIXTURE:t}"
check "--exclude does not see the location of the checkout" selects \
  unit/nvim/init_zsh_test.zsh unit/nvim/keys_test.zsh unit/config/workflows_test.zsh

describe "Selecting nothing is an error"

run_runner -- no_such_test
check "an unmatched pattern" rejects no_such_test
check "the message explains the accepted forms" says "path"

run_runner -- --all no_such_test
check "an unmatched pattern with --all" rejects no_such_test

run_runner -- --security no_such_test
check "an unmatched pattern in a single-file category" rejects no_such_test

run_runner -- unit/nvim/keys no_such_test
check "one unmatched pattern among several" rejects no_such_test

run_runner -- --unit integration/setup
check "a pattern outside the chosen category" rejects integration/setup

run_runner -- --unit --exclude .
check "everything excluded" rejects "No tests"

run_runner -- --stress
check "an empty category" rejects "No tests"

run_runner -- --quik
check "a mistyped option" rejects --quik

run_runner -- --unit --exclude
check "--exclude without a value" rejects --exclude

describe "Exit status"

rm -rf "$FIXTURE"/test/{unit,functional,integration,e2e,security_test.zsh}
add_test unit/a_pass_test.zsh pass
add_test unit/b_exit_zero_test.zsh 'fail "boom"' 'exit 0'
add_test unit/c_trap_test.zsh 'trap true EXIT' 'fail "boom"' 'exit 0'
add_test unit/d_status_test.zsh pass 'exit 3'
add_test unit/e_skip_file_test.zsh 'print "needs a gadget"' 'exit 77'
add_test unit/f_skip_check_test.zsh pass \
  'test_case "gadget"' 'skip "no gadget"' 'test_case "widget"' 'skip "no widget"'
add_test unit/g_fail_then_skip_test.zsh 'fail "boom"' 'exit 77'
add_test unit/h_subshell_test.zsh pass '(exit 0)' ': $(exit 0)' 'fail "boom"' 'true'

run_runner -- unit/a_pass
check "a passing test" exits 0

run_runner -- unit/b_exit_zero
check "a failed assertion followed by exit 0" exits 1

run_runner -- unit/c_trap
check "a failed assertion in a test with its own EXIT trap" exits 1

run_runner -- unit/d_status
check "a non-zero exit status without a failed assertion" exits 1

run_runner -- unit/g_fail
check "a failed assertion followed by exit 77" exits 1

run_runner -- unit/h_subshell
check "a failed assertion after subshells have exited" exits 1

run_runner -- unit/a_pass unit/e_skip
check "a skipped file next to a passing one" exits 0
check "the skipped file is counted" says "Skipped:     1"
check "the reason is shown" says "needs a gadget"

run_runner -- unit/e_skip
check "only skipped files" exits 1
check "it does not claim success" silent_about "All tests passed"

run_runner -- unit/f_skip
check "skipped checks do not fail a file" exits 0
check "skipped checks are counted" says "Skipped:     0 files, 2 checks"
check "skipped checks are listed with their reason" says "gadget: no gadget"
check "every skipped check is listed" says "widget: no widget"

if command -v timeout >/dev/null || command -v gtimeout >/dev/null; then
  add_test unit/i_hang_test.zsh 'sleep 30'
  run_runner TEST_TIMEOUT=1 -- unit/i_hang
  check "a test over its time limit" exits 1
  check "it is reported as a timeout" says TIMEOUT
else
  test_case "a test over its time limit"
  skip "neither timeout nor gtimeout is installed"
fi

describe "--bail"

rm -rf "$FIXTURE/test/unit"
add_test unit/a_test.zsh pass
add_test functional/b_test.zsh pass
run_runner -- --bail -v
check "runs every category when all tests pass" selects unit/a_test.zsh functional/b_test.zsh

add_test unit/a_test.zsh 'fail "boom"'
add_test unit/c_test.zsh pass
run_runner -- --bail
check "stops after the first failure" ran unit/a_test.zsh
check "and fails" exits 1

rm -rf "$WORK"
exit $(( BROKEN > 0 ))
