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
zmodload zsh/zpty

readonly WORK="$(mktemp -d "$TEST_TMP_DIR/runner.XXXXXX")"
readonly FIXTURE="$WORK/a repo" # a checkout can be in a directory with a space in its name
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

# Like run_runner, but on a terminal. Usage: run_on_terminal [NAME=value]... [-- arguments]
# With SEEN set, a test can wait for the file $REAL_HOME/seen: it is created when the
# output contains that text. The exit status is not known.
run_on_terminal() {
  local -a vars=(PATH="$PATH" HOME="$WORK/home" TEST_TMP_DIR="$WORK/nested")
  local chunk
  while (( $# )) && [[ "$1" != -- ]]; do
    vars+=("$1")
    shift
  done
  (( $# )) && shift
  RUN_OUT="" RUN_RC=-1
  rm -f "$WORK/home/seen"
  zpty terminal "env -i ${(j: :)${(@q)vars}} zsh ${(q)FIXTURE}/test/runner.zsh ${(j: :)${(@q)@}}"
  while zpty -r terminal chunk; do
    RUN_OUT+="$chunk"
    [[ -n "${SEEN:-}" && "$RUN_OUT" == *"$SEEN"* ]] && : >"$WORK/home/seen"
  done
  zpty -d terminal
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
colored() { says $'\e['; }
# Usage: stopped <file with a process id>. True when that process ends within 5 s. It is waited
# for because the id is in use until the system has removed the process.
stopped() {
  local pid="$(<"$1")"
  [[ "$pid" == <2-> ]] || return 1
  repeat 50; do kill -0 "$pid" 2>/dev/null || return 0; sleep 0.1; done
  kill -KILL "$pid" # the check has failed, so this file has to stop it
  return 1
}
plain() { silent_about $'\e'; }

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
check "and counts it once" says "Total:       10"$'\n'

run_runner -- --full
check "--full runs the workflow tests once, with the unit tests" selects \
  unit/nvim/init_zsh_test.zsh unit/nvim/keys_test.zsh unit/config/workflows_test.zsh \
  functional/nvim_test.zsh functional/git_test.zsh integration/setup_one_test.zsh \
  integration/setup_two_test.zsh integration/theme_test.zsh
check "and counts them once" says "Total:       8"$'\n'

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
check "a mistyped option" rejects "Unknown option: --quik"

run_runner -- --unit --exclude
check "--exclude without a value" rejects --exclude
leftovers=("$WORK"/nested/dotfiles_test.*(N))
check "a usage error leaves no directory behind" test "${#leftovers}" -eq 0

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

mv "$FIXTURE/test/lib/test_helpers.zsh" "$WORK/helpers.zsh"
run_runner -- unit/a_pass
check "without the helpers no test runs" eval 'exits 1 && ran'
check "and the missing file is named" says "lib/test_helpers.zsh"
mv "$WORK/helpers.zsh" "$FIXTURE/test/lib/test_helpers.zsh"

describe "Time limits"

# A process on a terminal of its own is not in the process group of the test. It ends after some
# minutes, for the case that this file is killed or the runner does not stop it.
escaping=('print "trap \"\" HUP TERM" >"$TEST_TMP_DIR/child.zsh"'
  'print "print \$\$ >$REAL_HOME/child" >>"$TEST_TMP_DIR/child.zsh"'
  'print "repeat 900; do sleep 0.2; done" >>"$TEST_TMP_DIR/child.zsh"'
  'zmodload zsh/zpty zsh/zselect' 'zpty child "zsh $TEST_TMP_DIR/child.zsh"' 'zselect -t 6000')
if command -v timeout >/dev/null || command -v gtimeout >/dev/null; then
  rm -rf "$FIXTURE/test/unit"
  add_test unit/quick_test.zsh pass
  add_test unit/slow_test.zsh 'sleep 4' pass
  add_test unit/hang_test.zsh 'sleep 60'
  add_test unit/terminal_test.zsh "${escaping[@]}"
  run_runner TEST_TIMEOUT=7 -- -j 4 --junit
  check "a test over its time limit fails the run" exits 1
  check "it is reported with the limit and the way to change it" \
    says "hang_test - TIMEOUT (killed after 7s; TEST_TIMEOUT sets another limit)"
  again='Run it again:  TEST_TIMEOUT=14 */runner.zsh unit/hang_test.zsh -v'
  check "running it again as shown gives it more time" eval '[[ "$RUN_OUT" == *${~again}* ]]'
  check "it is in the JUnit report" \
    grep -q ">TIMEOUT after 7s</failure>" "$FIXTURE/test/test-results.xml"
  check "a process that left its process group is stopped as well" \
    eval '[[ -s "$WORK/home/child" ]] && stopped "$WORK/home/child"'
  check "a slow test that ends in time passes" eval '[[ "$RUN_OUT" == *"slow_test ("<4-6>s\)* ]]'
  slow="${${RUN_OUT#*Slow Tests}%%$'\n\n'*}"
  check "the summary names it, with its time and limit" \
    eval '[[ "$slow" == *"slow_test: "<4-6>"s of 7s"* ]]'
  check "but no quick test and none that was killed" \
    eval '[[ "$slow" != *(quick|hang|terminal)_test* ]]'
  rm -f "$FIXTURE/test/test-results.xml"

  add_test unit/left_test.zsh 'sleep 300 &' 'print -r -- "$!" >"$REAL_HOME/left"' pass
  run_runner -- unit/left
  check "a program that a test leaves running is stopped" \
    eval 'exits 0 && stopped "$WORK/home/left"'
  check "with a warning that names both" \
    eval '[[ "$RUN_OUT" == *"left_test left processes running: "*sleep* ]]'
  add_test unit/left_test.zsh 'sleep 300 &' 'print -r -- "$!" >"$REAL_HOME/left"' 'fail "boom"'
  run_runner -- unit/left
  check "also after a failure" eval 'exits 1 && stopped "$WORK/home/left"'
  add_test unit/left_test.zsh 'sleep 300 &' 'kill "$!"' pass
  run_runner -- unit/left
  check "one that the test has stopped itself is not mentioned" \
    eval 'exits 0 && silent_about "left processes"'
else
  test_case "a test over its time limit"
  skip "neither timeout nor gtimeout is installed"
fi

# `timeout` also sends SIGCONT, and for a process that got one, zsh on macOS now and then returns
# 19 from `wait`. This one always does: it ends a test at the limit, but not before the process
# that the test has left behind is there, and exits with 19.
mkdir "$WORK/continued"
stand_in "$WORK/continued/gtimeout" <<EOF
limit=\$2
shift 2
"\$@" &
sleep "\$limit"
for i in {1..300}; do [ -s ${(q)WORK}/home/child ] && break; sleep 0.1; done
kill -KILL \$!
exit 19
EOF
rm -f "$WORK/home/child"
add_test unit/terminal_test.zsh "${escaping[@]}"
run_runner "PATH=$WORK/continued:$PATH" TEST_TIMEOUT=1 -- unit/terminal
check "a test that was killed is reported so when its status is the one of SIGCONT" \
  says "terminal_test - TIMEOUT (killed after 1s;"
check "and what it left behind is stopped" \
  eval '[[ -s "$WORK/home/child" ]] && stopped "$WORK/home/child"'

# As a test file does that ends with the status of a `timeout` of its own
add_test unit/inner_test.zsh 'exit 124'
run_runner -- unit/inner
check "a test that ends in time with status 124 was not killed" \
  eval 'exits 1 && says "inner_test - EXIT 124" && silent_about TIMEOUT'

run_runner -- unit/quick
check "without a slow test the summary does not mention any" silent_about "Slow Tests"
for value in 0 2m soon; do
  run_runner TEST_TIMEOUT=$value -- unit/quick
  check "TEST_TIMEOUT=$value is a usage error" rejects "TEST_TIMEOUT"
done

describe "--bail"

rm -rf "$FIXTURE/test/unit"
add_test unit/a_test.zsh pass
add_test functional/b_test.zsh pass
run_runner -- --bail -v
check "runs every category when all tests pass" selects unit/a_test.zsh functional/b_test.zsh

add_test unit/a_test.zsh 'fail "boom"'
add_test unit/c_test.zsh pass
run_runner -- --bail -j 1
check "stops after the first failure" ran unit/a_test.zsh
check "and fails" exits 1

run_runner -- --bail -j 4
check "with several jobs, only the first failure is counted" says "Total:       1"
check "and fails" exits 1

describe "Output of a failed test"

rm -rf "$FIXTURE"/test/{unit,functional}
passes=()
for i in {1..15}; do passes+=("test_case 'case $i'" pass); done

add_test unit/late_test.zsh "${passes[@]}" 'test_case "the broken case"' \
  'fail "THE REASON <a> & b"'
run_runner -- unit/late
check "shows a failure that comes after many passing checks" says "THE REASON <a> & b"
check "names the failing case" says "the broken case"
check "does not show the start of the output" silent_about "case 1"$'\n'
again=("${(@Q)${(z)$(sed -n 's/^Run it again:  //p' <<<"$RUN_OUT")}}")
check "says how to run the test again" eval \
  '[[ "${(F)again}" == "$FIXTURE/test/runner.zsh"$'\''\n'\''unit/late_test.zsh$'\''\n'\''-v ]]'

add_test unit/early_test.zsh 'test_case "the broken case"' \
  'assert_equals got want "THE REASON"' "${passes[@]}"
run_runner -- unit/early
check "shows a failure that comes before many passing checks" says "THE REASON"
check "with its case" says "the broken case"
check "and the compared values" says "Expected 'want' but got 'got'"

# The runner shows the indented lines that follow a failed check. A value of several lines
# has to be indented as well, or a log of CI ends in the middle of what was compared.
add_test unit/early_test.zsh 'test_case "the broken case"' \
  "assert_equals \$'one\\ntwo' \$'one\\nthree\\nfour' 'THE REASON'" "${passes[@]}"
run_runner -- unit/early
check "and every line of a value that has several" says \
  $'THE REASON\n    Expected \'one\n    three\n    four\' but got \'one\n    two\''

add_test unit/bare_test.zsh 'for i in {1..25}; do print "line $i"; done' 'exit 1'
run_runner -- unit/bare
check "shows the end of the output when no check failed" says "line 25"
check "but not its start" silent_about "line 1"$'\n'
kept="$(sed -n 's/^Full output: //p' <<<"$RUN_OUT")"
check "keeps the full output and prints its path" grep -qx "line 1" "$kept"

describe "The environment of a test"

rm -rf "$FIXTURE/test/unit" "$WORK/nested"
mkdir -p "$WORK/nested"
print keep >"$WORK/nested/keep"
add_test unit/a_test.zsh 'touch "$TEST_TMP_DIR/leftover" "$HOME/leftover"' pass
add_test unit/b_test.zsh \
  'found=("$TEST_TMP_DIR"/*(N) "$HOME"/*(N))' '(( ${#found} == 0 )) && pass || fail "$found"'
run_runner -- -j 1
check "files of one test are not visible to the next" exits 0
check "a directory given as TEST_TMP_DIR keeps its files" test -f "$WORK/nested/keep"
leftovers=("$WORK"/nested/dotfiles_test.*(N))
check "nothing is left behind after a passing run" test "${#leftovers}" -eq 0

# The runner is usually started in the checkout. A name that is relative by mistake must not
# end up there, and neither must the link that `ln -s` makes when its second argument is missing.
rm -rf "$FIXTURE/test/unit"
add_test unit/a_test.zsh 'print stray >stray; mkdir -p lib/stray; ln -s /nowhere/stray_link' \
  '[[ -L stray_link ]] || fail "no link"' \
  'assert_equals "$PWD" "$TEST_TMP_DIR"' 'assert_equals "$(pwd -P)" "$TEST_TMP_DIR"'
checkout=("$FIXTURE"/**/*(DN))
for args in "-j 1" "-j 4" "-v"; do
  run_runner -- ${(z)args}
  check "with $args, a test starts in its TEST_TMP_DIR" exits 0
  stray=("$FIXTURE"/**/*(DN))
  stray=("${(@)stray:|checkout}")
  check "and a relative name leads there, not to the directory of the runner" \
    eval '(( ${#stray} == 0 ))'
  rm -rf -- "${stray[@]}"
done

real_data="$WORK/home/.local/share"
mkdir -p "$WORK/home/.config" "$FIXTURE/src/neovim" \
  "$real_data"/nvim/{lazy/one.nvim/lua,lazy/blink.cmp/target/release} \
  "$real_data"/nvim/{mason/packages/tool,mason/registries/r,site/parser}
ln -s "$FIXTURE/src/neovim" "$WORK/home/.config/nvim"
print locked >"$FIXTURE/src/neovim/lazy-lock.json"
print init >"$FIXTURE/src/neovim/init.lua"
print plugin >"$real_data/nvim/lazy/one.nvim/lua/one.lua"
print v1.0.0 >"$real_data/nvim/lazy/blink.cmp/target/release/version"
print registry >"$real_data/nvim/mason/registries/r/registry.json"
print parser >"$real_data/nvim/site/parser/one.so"

rm -rf "$FIXTURE/test/unit"
add_test unit/a_test.zsh \
  'rm -rf "$HOME/.config/nvim"' 'touch "$HOME/written"' \
  '[[ "$HOME" == "${TEST_TMP_DIR:h}"/* ]] || fail "HOME is $HOME"' \
  '[[ "$XDG_CONFIG_HOME:$XDG_CACHE_HOME:$XDG_STATE_HOME:$XDG_DATA_HOME" ==' \
  '  "$HOME/.config:$HOME/.cache:$HOME/.local/state:$HOME/.local/share" ]] || fail XDG' \
  "assert_equals \"\$REAL_HOME\" ${(q)WORK}/home"
run_runner -- unit/a_test.zsh
check "HOME and the XDG directories are private" exits 0
check "a test that deletes ~/.config/nvim leaves the real link alone" \
  test -L "$WORK/home/.config/nvim"
check "a test that writes to HOME leaves the real one alone" test ! -e "$WORK/home/written"

add_test unit/a_test.zsh setup_test \
  'assert_file_contains "$HOME/.config/nvim/init.lua" init' \
  'assert_file_contains "$XDG_DATA_HOME/nvim/lazy/one.nvim/lua/one.lua" plugin' \
  'assert_file_contains "$XDG_DATA_HOME/nvim/site/parser/one.so" parser' \
  'assert_directory_exists "$XDG_DATA_HOME/nvim/mason/packages/tool"' \
  '[[ ! -L "$XDG_DATA_HOME/nvim/lazy/one.nvim" ]] || fail "lazy.nvim ignores linked plugins"' \
  'print changed >"$XDG_CONFIG_HOME/nvim/lazy-lock.json"' \
  'print changed >"$XDG_DATA_HOME/nvim/mason/registries/r/registry.json"' \
  'assert_file_contains "$XDG_DATA_HOME/nvim/lazy/blink.cmp/target/release/version" v1.0.0' \
  'print v0.0.0 >"$XDG_DATA_HOME/nvim/lazy/blink.cmp/target/release/version"' \
  'mkdir "$XDG_DATA_HOME/nvim/lazy/two.nvim"' 'touch "$XDG_DATA_HOME/nvim/site/parser/two.so"' \
  'touch "$XDG_DATA_HOME/nvim/lazy/one.nvim/new"'
run_runner -- unit/a_test.zsh
check "tests see the checkout's Neovim configuration and the installed plugins" exits 0
check "the lock file of the checkout is out of reach" \
  grep -qx locked "$FIXTURE/src/neovim/lazy-lock.json"
check "so is Mason's registry" grep -qx registry "$real_data/nvim/mason/registries/r/registry.json"
check "so is the library that blink.cmp has downloaded" \
  grep -qx v1.0.0 "$real_data/nvim/lazy/blink.cmp/target/release/version"
added=("$real_data"/nvim/{lazy/two.nvim,site/parser/two.so,lazy/one.nvim/new}(N))
check "new plugins and parsers are not added to the installed ones" test "${#added}" -eq 0
check "removing the test's home keeps the installed plugins" \
  test -f "$real_data/nvim/lazy/one.nvim/lua/one.lua"

add_test unit/a_test.zsh 'cd "$XDG_CONFIG_HOME/nvim"' 'rm init.lua' 'touch new.lua' \
  'print changed >lazy-lock.json' pass
add_test unit/b_test.zsh 'cd "$XDG_CONFIG_HOME/nvim"' \
  'assert_equals "$(print *) $(<lazy-lock.json)" "init.lua lazy-lock.json locked"' true
run_runner -- -j 1 unit/a_test unit/b_test
check "a test that changes its Neovim configuration does not change that of the next one" exits 0
rm "$FIXTURE/test/unit/b_test.zsh"

# macOS checks a new program when it is started for the first time, which takes a while.
for name in a b; do
  add_test unit/${name}_test.zsh 'program="$TEST_TMP_DIR/gadget"' \
    'stand_in "$program" <<<"echo x"; assert_equals "$("$program")" x' \
    'print -r -- "${program:A}" >>"$REAL_HOME/programs"'
done
print -r -- 'echo "${0##*/}" >>"$REAL_HOME/starts"' >>"$FIXTURE/test/lib/stand_in.sh"
run_runner -- unit/a_test unit/b_test
programs=("${(@f)$(cat "$WORK/home/programs")}")
check "all stand-ins of a run share one program, which is not in the checkout" eval \
  'exits 0 && [[ "$programs[1]" == "${WORK:A}/nested/"* && "$programs[1]" == "$programs[2]" ]]'
starts=(${(f)"$(cat "$WORK/home/starts")"})
check "it is started once before the first test uses it, not in every test ($starts)" \
  test "$starts" = "stand_in gadget gadget"
cp "$TEST_DIR/lib/stand_in.sh" "$FIXTURE/test/lib/"
# A test that forgets that its stand-in is a link would change the program for all later ones.
add_test unit/a_test.zsh 'stand_in ./gadget <<<"echo x"' '{ print broken >./gadget } 2>/dev/null' \
  'assert_equals "$(./gadget)" x'
run_runner -- -j 1 unit/a_test unit/b_test
check "a test that writes to a stand-in does not change those of the next one" exits 0
rm "$FIXTURE/test/unit/b_test.zsh"

# Whoever starts the runner, and wherever, a test gets the same environment. Otherwise it passes
# on one machine and fails on another, and it can reach the accounts and programs of the user.
outside=(TMUX=/x,1,0 KITTY_LISTEN_ON=unix:/x NVIM=/x ZDOTDIR=/x GIT_DIR=/x TERM=xterm NO_COLOR=1
  WEZTERM_CONFIG_FILE=/x SOME_API_KEY=x MACOS_THEME=x MACHINE_TYPE=x FZF_DEFAULT_OPTS=x
  https_proxy=http://x)
names=(${outside%%=*})
add_test unit/a_test.zsh "for name in $names; do" \
  '  printenv "$name" >/dev/null && fail "$name is set"' 'done' \
  '[[ "$TMUX_TMPDIR" == "${TEST_TMP_DIR:h}" ]] || fail "TMUX_TMPDIR is $TMUX_TMPDIR"' true
run_runner "${outside[@]}" TMUX_TMPDIR=/x -- unit/a_test.zsh
check "programs, accounts and settings of the user are out of reach" exits 0

passed_on=(USER=somebody LOGNAME=somebody SHELL=/bin/x TMPDIR="$WORK" LANG=C LC_CTYPE=C
  CI=true CI_MODE=1 GITHUB_ACTIONS=true REQUIRE_NVIM_PLUGINS=1 NETWORK_TESTS=1 https_proxy=http://x)
add_test unit/a_test.zsh "for setting in ${(j: :)${(@q)passed_on}}; do" \
  '  assert_equals "${setting%%=*}=$(printenv "${setting%%=*}")" "$setting"' 'done' true
run_runner "${passed_on[@]}" -- unit/a_test.zsh
check "what the tests need of it is passed on" exits 0

# src/neovim/init.lua asks only whether the CI variables are set, whatever their value is.
names=(${${passed_on%%=*}:#(USER|LOGNAME)})
add_test unit/a_test.zsh "for name in $names; do" \
  '  printenv "$name" >/dev/null && fail "$name is set"' 'done' true
run_runner -- unit/a_test.zsh
check "and what is not set stays unset" exits 0

# On the terminal of the user, a test could read what they type. It would also be a program in the
# background there, and the system stops such a program when it changes the settings of the
# terminal, as `read -d` does: the test would hang until its time limit.
add_test unit/a_test.zsh 'print -n "a\0" | IFS= read -rd "" x' 'assert_equals "$x" a' \
  '{ : </dev/tty } 2>/dev/null && fail "has a terminal"' true
for args in "" "-v"; do
  run_on_terminal NO_COLOR=1 TEST_TIMEOUT=10 -- ${=args}
  check "a test has no terminal when the runner is started in one${args:+ with $args}" \
    says "Passed:      1"
done
# Neither of the two programs that can take it away has to be installed.
add_test unit/a_test.zsh pass
system_tools_without "$WORK/tools" setsid perl
run_runner "PATH=$WORK/tools" -- unit/a_test.zsh
check "without setsid and perl a test runs as well" exits 0

# sort, comm and the (o) of zsh follow the collation of the locale, and glibc, macOS and the
# Rust coreutils of Ubuntu each order the same lines differently. A test compares such output
# with a fixed text, so it gets the order of bytes. LC_ALL would overrule that.
add_test unit/a_test.zsh \
  'assert_equals "${LC_ALL-unset} $LC_CTYPE $LC_COLLATE" "unset en_US.UTF-8 C"' \
  'assert_equals "$(print -l "a show" "a --version" B | sort | tr "\n" ,)" "B,a --version,a show,"' \
  'words=(b A "a b" a-c); assert_equals "${(j:,:)${(@o)words}}" "A,a b,a-c,b"'
run_runner LC_ALL=en_US.UTF-8 LC_CTYPE=C -- unit/a_test.zsh
check "tests sort by bytes, and LC_ALL only sets the character set" exits 0
add_test unit/a_test.zsh 'assert_equals "${LC_ALL-unset} ${LC_CTYPE-unset} $LC_COLLATE" "unset unset C"'
run_runner -- unit/a_test.zsh
check "without a locale they sort by bytes too" exits 0

# zshrc clones the plugins that it misses, so tests get the installed ones or no zinit.
add_test unit/a_test.zsh 'print -r -- "zinit: ${ZINIT_HOME-unset} $DOTFILES_SKIP_ZINIT_INSTALL"' \
  '[[ "${ZINIT_HOME-$HOME}" == "$HOME"* ]] || fail "outside HOME"' \
  '[[ -z "${ZINIT_HOME:-}" || -f "$ZINIT_HOME/zinit.zsh" ]] || fail "not installed"' true
run_runner ZINIT_HOME="$real_data/zinit/zinit.git" -- -v unit/a_test.zsh
check "without an installed zinit there is no ZINIT_HOME" eval 'exits 0 && says "zinit: unset 1"'
mkdir -p "$real_data/zinit/zinit.git"
: >"$real_data/zinit/zinit.git/zinit.zsh"
run_runner ZINIT_HOME="$real_data/zinit/zinit.git" -- unit/a_test.zsh
check "with one, ZINIT_HOME is in the home of the test" exits 0

if command -v git >/dev/null; then
  add_test unit/a_test.zsh 'cd "$TEST_TMP_DIR" && git init -q && git commit -q --allow-empty -m x' \
    'assert_equals "$(git log -1 --format="%an <%ae>") $(git branch --show-current)" \' \
    '  "Test User <test@example.com> main"'
  print '[user]\n  name = Someone\n  signingkey = none\n[commit]\n  gpgsign = true' \
    >"$WORK/home/.gitconfig"
  run_runner -- unit/a_test.zsh
  check "git has an identity and does not read the user's configuration" exits 0
fi

describe "tmux"

# A recorder in place of the real tmux: nothing here can reach a server.
readonly RECORDED="$WORK/tmux.log"
mkdir -p "$WORK/recorder"
stand_in "$WORK/recorder/tmux" <<<"echo \"\$@\" >>${(q)RECORDED}"

# Usage: run_recorded [NAME=value]... Runs unit/a_test.zsh with the recorder as tmux.
run_recorded() {
  rm -f "$RECORDED"
  : >"$RECORDED"
  run_runner "PATH=$WORK/recorder:$PATH" "$@" -- unit/a_test.zsh
}

# A test file with a framework of its own does not get the guard from the helpers.
cp "$FIXTURE/test/lib/test_helpers.zsh" "$WORK/helpers.zsh"
print 'test_case() { :; }' >"$FIXTURE/test/lib/test_helpers.zsh"
add_test unit/a_test.zsh '[[ "$(whence -p tmux)" == "$TEST_DIR/lib/guard/tmux" ]]'
run_recorded
check "a test that does not use the helpers gets the guard as well" exits 0

add_test unit/a_test.zsh 'mkdir "$TEST_TMP_DIR/gone" && rmdir "$TEST_TMP_DIR/gone"' \
  'export TMUX_TMPDIR="$TEST_TMP_DIR/gone"' '! tmux kill-server'
run_recorded
check "its kill-server without a server of its own is refused" exits 0
check "and never reaches tmux" test ! -s "$RECORDED"

# Tests ask `command -v tmux` whether they have to be skipped.
base_path=/usr/bin:/bin:/usr/sbin:/sbin
if PATH="$base_path" whence -p tmux >/dev/null; then
  test_case "a test can see that tmux is not installed"
  skip "tmux is next to the tools that the runner needs"
else
  add_test unit/a_test.zsh '! command -v tmux'
  run_runner "PATH=$base_path" -- unit/a_test.zsh
  check "a test can see that tmux is not installed" exits 0
fi

add_test unit/a_test.zsh '[[ -z "${TMUX:-}" ]] && ! tmux -S /run/owner/main kill-server'
run_recorded TMUX=/run/owner/main,1,0
check "the guard knows the server that the runner was started in" exits 0
check "and that server is out of reach" test ! -s "$RECORDED"
cp "$WORK/helpers.zsh" "$FIXTURE/test/lib/test_helpers.zsh"

# Socket paths have a length limit, so the socket is made from its own directory.
mkdir -p "$WORK/tmux-1"
(cd "$WORK/tmux-1" && zmodload zsh/net/socket && zsocket -l main)
add_test unit/a_test.zsh 'ln -s "$REAL_HOME/../tmux-1" "$TEST_TMP_DIR/tmux-1"' \
  '[[ -S "$TEST_TMP_DIR/tmux-1/main" ]] && pass || fail "no socket"'
run_recorded
check "a link to the directory of another server does not stop that server" \
  eval 'exits 0 && [[ ! -s "$RECORDED" ]]'

add_test unit/a_test.zsh 'mkdir "$TEST_TMP_DIR/tmux-1" && cd "$TEST_TMP_DIR/tmux-1"' \
  'zmodload zsh/net/socket && zsocket -l main && pass || fail "no socket"' \
  "pwd -P >${(q)WORK}/socket_dir"
run_recorded
check "the server of a test is stopped through its own socket" \
  eval '[[ "$(<$RECORDED)" == "-S $(<$WORK/socket_dir)/main kill-server" ]]'

test_case "a real server left by a test is stopped"
socket="${WORK:A}/nested/dotfiles_test.XXXXXX/1/tmux-$UID/default"
if ! command -v tmux >/dev/null; then
  skip "tmux is not installed"
elif (( ${#socket} > 103 )); then
  skip "the temporary directory has too long a path for a socket"
else
  for entry in "tmux|pass" "tmux|fail boom" 'tmux -S "$TEST_TMP_DIR/s"|pass'; do
    rm -f "$WORK/tmux_pid"
    add_test unit/a_test.zsh "${entry%|*} -f /dev/null new-session -d 'sleep 60'" \
      "${entry%|*} display-message -p '#{pid}' >${(q)WORK}/tmux_pid" "${entry#*|}"
    run_runner -- unit/a_test.zsh
    check "a real server left by a test is stopped, with ${entry%|*} and then ${entry#*|}" \
      eval '[[ -s "$WORK/tmux_pid" ]] && stopped "$WORK/tmux_pid"'
  done
fi

describe "Variables and options"

rm -rf "$FIXTURE/test/unit"
add_test unit/a_test.zsh 'print "V=${VERBOSE-unset} D=${DEBUG-unset}"' pass
for args in "-d|V=1 D=1" "-v|V=1 D=0" "DEBUG=1 -- -v|V=1 D=1" "DEBUG=true -- -v|V=1 D=1" \
  "DEBUG=0 -- -v|V=1 D=0" "VERBOSE=1|V=1 D=0" "VERBOSE=2 -- -v|V=2 D=0" \
  "VERBOSE=2 -- -v -j 2|V=2 D=0"; do
  words=(${(s: :)args%%|*})
  [[ "${words[1]}" == -* ]] && words=(-- "${words[@]}")
  run_runner "${words[@]}"
  check "${args%%|*} reaches the tests as ${args#*|}" says "${args#*|}"
done

run_runner
check "the output of a passing test is hidden by default" silent_about "V="
for setting in NO_COLOR=1 NO_COLOR=yes CI=1 CI=true GITHUB_ACTIONS=true CI_MODE=1; do
  run_runner $setting
  check "$setting gives plain output" says "[PASS] a_test"
done
run_runner CI=false
check "CI=false is not CI mode" silent_about "[PASS]"

# The limit only has to stop a file that hangs, so it is the same everywhere. A test can see it,
# to end what hangs in time for a report of its own, as test/lib/nvim_full.zsh does.
names=(unit/config/plain stress/a unit/config/theme_isolation unit/framework/runner)
for name in $names; do
  add_test ${name}_test.zsh "print -r -- \"$name has \$TEST_TIMEOUT s\"" pass
done
for entry in "CI=|120 120 300 300" "CI=1|120 120 300 300" "TEST_TIMEOUT=20|20 20 20 20"; do
  limits=(${=entry#*|})
  run_runner "${entry%%|*}" -- -d --unit --stress
  for name in $names; do
    check "${entry%%|*} gives ${name}_test $limits[1] s" \
      says "${name}_test.zsh (limit: $limits[1] s)"
    check "and the test knows it" says "$name has $limits[1] s"
    shift limits
  done
done
rm -rf "$FIXTURE"/test/unit/{config,framework}

# A CI job that has installed the plugins sets the variable.
add_test unit/needs_plugins_test.zsh 'nvim_plugins_synced || skip_file "no plugins"' pass
run_runner -- unit/needs_plugins
check "a test that needs the Neovim plugins is skipped without them" says "SKIPPED (no plugins)"
run_runner REQUIRE_NVIM_PLUGINS=1 -- unit/needs_plugins
check "and fails with REQUIRE_NVIM_PLUGINS=1" \
  eval 'exits 1 && says "FAILED: The Neovim plugins are not installed"'
rm "$FIXTURE/test/unit/needs_plugins_test.zsh"

run_runner -- --unit
check "the header names the categories that run" says $'\nCategories: unit\n'
run_runner -- --unit --stress
check "all of them" says $'\nCategories: unit, stress\n'
rm -rf "$FIXTURE/test/stress"

describe "Colors and the progress bar"

add_test unit/b_test.zsh 'fail "boom"'
run_runner
check "a pipe gets no progress bar" eval 'silent_about $'\''\r'\'' && silent_about █'
check "and no colors, also not in the output of a failed test" eval 'plain && says boom'
check "but the same symbols as a terminal" says "[✓] a_test"
run_runner -- -v
check "nor with -v" eval 'plain && says "V=1"'
run_runner -- --help
check "nor in the help" plain
check "the help names the command that was typed" says "Usage: $FIXTURE/test/runner.zsh [OPTIONS]"

run_on_terminal
check "a terminal gets a progress bar" eval 'says █ && says "] 100% (2/2)"'
check "and colors" eval 'colored && silent_about "\\033" && says ✓'
run_on_terminal NO_COLOR=1
check "NO_COLOR=1 turns off both" eval 'plain && silent_about █ && says "[PASS] a_test"'
run_on_terminal -- --no-color
check "--no-color as well" eval 'plain && silent_about █ && says "[PASS] a_test"'
for args in "NO_COLOR=1 -- -v" "-- -v --no-color"; do
  run_on_terminal ${(z)args}
  check "nor does the output of a test have any while it runs, with $args" \
    eval 'plain && says "V=1" && says boom'
done
run_on_terminal -- --help
check "the help has colors on a terminal" eval 'colored && silent_about "\\033"'
run_on_terminal NO_COLOR=1 -- --help
check "but not with NO_COLOR=1" eval 'plain && says "Usage:"'

rm "$FIXTURE/test/unit/b_test.zsh"
add_test unit/a_test.zsh 'print "is shown"' \
  'for i in {1..100}; do [[ -e "$REAL_HOME/seen" ]] && break; sleep 0.1; done' \
  '[[ -e "$REAL_HOME/seen" ]] && pass || fail "not shown yet"'
SEEN="is shown" run_on_terminal NO_COLOR=1 -- -v
check "with -v, a terminal shows the output while the test runs" says "Passed:      1"

describe "The JUnit report"

readonly REPORT="$FIXTURE/test/test-results.xml"
add_test unit/a_test.zsh pass
odd_text=$'\e[31mred\e[K TEXT\e[0m \e]0;title\a<a href="x"> & ]]> a|b\x01\xff end'
add_test 'unit/b&c_test.zsh' "print -r -- ${(q)odd_text}" 'exit 1'
add_test unit/d_test.zsh 'skip_file "no <gadget> & \"widget\""'
run_runner
check "is not written unless it is asked for" test ! -e "$REPORT"
run_on_terminal -- --junit
if command -v python3 >/dev/null; then
  RUN_OUT+=$'\n'"$(python3 - "$REPORT" 2>&1 <<'EOF'
import sys
from xml.etree import ElementTree

root = ElementTree.parse(sys.argv[1]).getroot()
print("counts:", *(root.get(name) for name in ("tests", "failures", "skipped")))
for case in root.iter("testcase"):
    print("case:", case.get("name"), *(f"{e.tag}: {e.text or e.get('message')}" for e in case))
EOF
)"
  check "has the counts" says "counts: 3 1 1"
  check "lists a passing test" says $'\ncase: a_test\n'
  check "has the output of a failed test without control characters" \
    says $'\ncase: b&c_test failure: Exit code 1: red TEXT <a href="x"> & ]]> a|b end\n'
  check "has the reason of a skipped test" says 'case: d_test skipped: no <gadget> & "widget"'
else
  test_case "is valid XML"
  skip "python3 is not installed"
fi
rm -f "$REPORT"

describe "The test that downloads plugins"

# The real file, with recorders in place of the programs it would start.
mkdir -p "$FIXTURE/test/functional" "$WORK/downloader"
cp "$TEST_DIR/functional/optional_plugin_test.zsh" "$FIXTURE/test/functional/"
print '{}' >"$FIXTURE/src/neovim/lazy-lock.json"
for name in nvim git; do
  stand_in "$WORK/downloader/$name" <<<"echo $name >>${(q)WORK}/downloads"
done
readonly NETWORK_TEST=functional/optional_plugin_test.zsh
for args in "" --functional --full --all "$NETWORK_TEST"; do
  rm -f "$WORK/downloads"
  run_runner "PATH=$WORK/downloader:$PATH" -- ${(z)args}
  check "does nothing for '$args'" test ! -e "$WORK/downloads"
  check "and is reported as skipped, with the way to run it" \
    eval 'says "optional_plugin_test - SKIPPED" && says "set NETWORK_TESTS=1"'
done
run_runner "PATH=$WORK/downloader:$PATH" NETWORK_TESTS=1 -- "$NETWORK_TEST"
check "runs with NETWORK_TESTS=1" test -s "$WORK/downloads"

describe "Running several tests at the same time"

# Each test waits until all of them have started, which only works in parallel.
rm -rf "$FIXTURE"/test/{unit,functional}
together=('touch "$REAL_HOME/started.$$"'
  'for i in {1..100}; do started=("$REAL_HOME"/started.*(N))'
  '  (( ${#started} >= 3 )) && break; sleep 0.1; done'
  '(( ${#started} >= 3 )) && pass || fail "only ${#started} running"')
for name in a b c; do add_test unit/${name}_test.zsh "${together[@]}"; done
run_runner -- -j 3
check "-j 3 runs three tests together" exits 0
rm -f "$WORK"/home/started.*
run_runner -- --parallel
check "--parallel uses the processor cores" \
  eval 'exits 0 || (( $(getconf _NPROCESSORS_ONLN) < 3 ))'
rm -f "$WORK"/home/started.*

# Each test takes a lock and holds it for a moment.
alone=('mkdir "$REAL_HOME/lock" || fail "not alone"' 'sleep 0.1' 'rmdir "$REAL_HOME/lock"')
for name in performance/a performance/b stress/c stress/d; do
  add_test ${name}_test.zsh "${alone[@]}"
done
run_runner -- --performance --stress -j 4
check "performance and stress tests always run alone" exits 0
rm -rf "$FIXTURE"/test/{performance,stress}

for name in a b c; do add_test unit/${name}_test.zsh "${alone[@]}"; done
run_runner -- --unit
check "one test runs at a time by default" exits 0
rm -f "$FIXTURE"/test/unit/c_test.zsh

add_test unit/a_test.zsh 'sleep 0.5' 'print "output of a"' pass
add_test unit/b_test.zsh 'print "output of b"' 'fail "boom"'
add_test unit/c_test.zsh 'print "output of c"' 'skip_file "no gadget"'
add_test unit/d_test.zsh pass 'skip "no widget"'
results() {
  print -rl -- ${(M)${(f)RUN_OUT}:#(*(PASS|FAIL|SKIPPED)*|*(Passed|Failed|Skipped|Total):*)}
}
run_runner NO_COLOR=1 -- -j 1
serial="$(results | sed -E 's/[0-9:]{8}|\([0-9]+s/T/g')"
check "skip_file skips the file with its reason" says "c_test - SKIPPED (no gadget)"
check "it is not counted as passed" says "Passed:      2"
check "a file with skipped checks says so" says "s, 1 skipped)"
run_runner NO_COLOR=1 -- -j 4
check "gives the same results in the same order as one job" \
  test "$(results | sed -E 's/[0-9:]{8}|\([0-9]+s/T/g')" = "$serial"
check "and fails like it" exits 1
run_runner NO_COLOR=1 -- -j 4 -v
check "verbose output of a test is printed whole, in order" \
  eval '[[ "$RUN_OUT" == *"output of a"*"a_test ("*"output of b"*"b_test - "*"output of c"* ]]'

for args in "-j" "-j 0" "-j many" "--jobs -v"; do
  run_runner -- ${(z)args}
  check "'$args' is a usage error" rejects "needs a number"
done

describe "Interrupting a run"

# Usage: interrupt_run <signal>. Sets RUN_RC, RUN_OUT, RUN_SECONDS and SURVIVOR.
interrupt_run() {
  local runner i
  rm -rf "$WORK/nested" "$WORK/home/running"
  : >"$RAN_LOG"
  env -i PATH="$PATH" HOME="$WORK/home" TEST_TMP_DIR="$WORK/nested" \
    zsh "$FIXTURE/test/runner.zsh" -j 2 >"$WORK/interrupted.log" 2>&1 </dev/null &
  runner=$!
  for i in {1..100}; do
    [[ -s "$WORK/home/running" ]] && grep -q "a_test (" "$WORK/interrupted.log" && break
    sleep 0.1
  done
  RUN_SECONDS=$SECONDS
  kill -$1 $runner
  wait $runner
  RUN_RC=$?
  RUN_SECONDS=$((SECONDS - RUN_SECONDS))
  RUN_OUT="$(<$WORK/interrupted.log)"
  SURVIVOR="$(<$WORK/home/running)"
}

rm -rf "$FIXTURE/test/unit"
add_test unit/a_test.zsh pass
add_test unit/b_test.zsh 'print $$ >"$REAL_HOME/running"' 'sleep 45'
add_test unit/c_test.zsh 'sleep 45'
add_test unit/d_test.zsh pass
for signal in INT:130 TERM:143; do
  interrupt_run ${signal%:*}
  check "SIG${signal%:*} ends the run with status ${signal#*:}" exits ${signal#*:}
  check "stops the running tests" eval '[[ -n "$SURVIVOR" ]] && ! kill -0 "$SURVIVOR" 2>/dev/null'
  check "does not wait for them to finish" test "$RUN_SECONDS" -lt 30
  leftovers=("$WORK"/nested/dotfiles_test.*(N))
  check "removes the temporary directory" test "${#leftovers}" -eq 0
  check "shows the results so far" \
    eval 'says "Passed:      1" && says Interrupted && silent_about "All tests passed"'
  check "does not start the remaining tests" eval '[[ "$(<$RAN_LOG)" != *unit/d_test* ]]'
done

rm -rf "$WORK"
exit $(( BROKEN > 0 ))
