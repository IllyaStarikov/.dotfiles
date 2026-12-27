#!/usr/bin/env zsh
# Self-tests for test/lib/test_helpers.zsh and test/lib/framework.zsh.
#
# Every probe runs in a child zsh with its own temp dir and is judged by its
# output and counters. The checks use plain conditions and this file sets its
# own exit status, because the helpers are the code under test.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

readonly WORK="$(mktemp -d "$TEST_TMP_DIR/helpers.XXXXXX")"
readonly PROBE="$WORK/probe_test.zsh"
typeset -i BROKEN=0 PROBE_RC=0
PROBE_OUT="" COUNTS=""

mkdir -p "$WORK/home" "$WORK/tmp"

# Usage: probe <test_helpers|framework> <line>...
# Runs the lines as a test file. Sets PROBE_RC (status of the last line),
# PROBE_OUT and COUNTS ("passed failed skipped").
probe() {
  {
    print -r -- "source ${(q)TEST_DIR}/lib/$1.zsh"
    print -rl -- "${@:2}"
    print -r -- 'rc=$?'
    print -r -- "print -r -- \"\$PASSED \$FAILED \$SKIPPED\" >${(q)WORK}/counts"
    print -r -- 'exit $rc'
  } >"$PROBE"
  rm -f "$WORK/counts"
  PROBE_OUT="$(env -i PATH="$PATH" HOME="$WORK/home" TEST_TMP_DIR="$WORK/tmp" \
    TEST_DIR="$TEST_DIR" DOTFILES_DIR="$DOTFILES_DIR" zsh "$PROBE" 2>&1 </dev/null)"
  PROBE_RC=$?
  COUNTS="$(cat "$WORK/counts" 2>/dev/null)"
}

# Usage: check <description> <command>...
check() {
  test_case "$1"
  if "${@:2}"; then
    pass
  else
    (( BROKEN += 1 ))
    fail "exit status $PROBE_RC, counts '$COUNTS', output:"$'\n'"$PROBE_OUT"
  fi
}

counts() { [[ "$COUNTS" == "$*" ]]; }
says() { [[ "$PROBE_OUT" == *"$1"* ]]; }
accepted() { (( PROBE_RC == 0 )) && counts 0 0 0; }
rejected() { (( PROBE_RC != 0 )) && counts 0 1 0; }

# True when the probe printed exactly this many lines containing the text.
prints_times() { (( ${#${(M)${(f)PROBE_OUT}:#*$2*}} == $1 )); }

describe "Assertions accept what is true and reject what is false"

: >"$WORK/plain"
: >"$WORK/runnable"
print -r -- "hello world" >"$WORK/text"
chmod +x "$WORK/runnable"
ln -s plain "$WORK/link"

# assertion | arguments that hold | arguments that do not
assertions=(
  "assert_file_exists|$WORK/plain|$WORK/none"
  "assert_directory_exists|$WORK|$WORK/plain"
  "assert_symlink_exists|$WORK/link|$WORK/plain"
  "assert_file_executable|$WORK/runnable|$WORK/plain"
  "assert_executable|$WORK/runnable|$WORK/plain"
  "assert_command_exists|zsh|no-such-command"
  "assert_file_contains|$WORK/text wor|$WORK/text absent"
  "assert_equals|a a|a b"
  "assert_not_equals|a b|a a"
  "assert_contains|abc b|abc x"
  "assert_not_contains|abc x|abc b"
  "assert_match|abc ^a|abc ^b"
  "assert_empty|''|a"
  "assert_not_empty|a|''"
  "assert_greater_than|2 1|1 2"
  "assert_less_than|-1 2|2 1"
  "assert_success|0|1"
  "assert_failure|1|0"
)
for entry in "${assertions[@]}"; do
  parts=("${(@s:|:)entry}")
  probe test_helpers "$parts[1] $parts[2]"
  check "$parts[1] $parts[2]" accepted
  probe test_helpers "$parts[1] $parts[3]"
  check "$parts[1] $parts[3] fails" rejected
done

test_case "every assertion is covered above"
missing=()
for name in ${(ok)functions[(I)assert_*]}; do
  # die.zsh, loaded by the helpers, has assertions of its own.
  [[ "${functions_source[$name]:-}" == */test_helpers.zsh ]] || continue
  (( ${assertions[(I)$name|*]} )) || missing+=("$name")
done
if (( ${#missing} )); then
  (( BROKEN += 1 ))
  fail "not covered: $missing"
else
  pass
fi

describe "Vacuous input fails"

for call in 'assert_contains abc ""' 'assert_not_contains abc ""' 'assert_success ""' \
  'assert_success ok' 'assert_less_than "" 5' 'assert_less_than abc 5' \
  'assert_greater_than 5 ""' 'assert_failure ""'; do
  probe test_helpers "$call"
  check "$call" rejected
done

# `wc -l` pads its count with blanks on macOS.
probe test_helpers 'assert_greater_than "       4" 0'
check "a blank-padded number is a number" accepted

describe "Failures explain themselves"

probe test_helpers 'assert_contains "the haystack" needle "custom message"'
check "assert_contains shows the needle" says needle
check "assert_contains shows the haystack" says "the haystack"
check "assert_contains shows the caller's message" says $'custom message\n    expected'
check "the failing line is named" says "probe_test.zsh:2"

probe test_helpers 'assert_not_contains "the haystack" hay "custom message"'
check "assert_not_contains shows both sides and the message" \
  eval 'says "the haystack" && says "not to contain: hay" && says "custom message"'

probe test_helpers 'assert_contains "a\tb\\n" needle'
check "text is shown without interpreting escapes" says 'a\tb\n'

probe test_helpers 'assert_contains "$(printf "%0400d" 0)" needle'
check "long text is cut" eval '[[ "$PROBE_OUT" != *${(l:301::0:)}* ]]'

probe test_helpers 'assert_equals got want "custom message"'
check "assert_equals shows both values and the message" \
  eval 'says got && says want && says "custom message"'

for call in "assert_file_exists $WORK/none" "assert_directory_exists $WORK/none" \
  "assert_symlink_exists $WORK/none" "assert_file_executable $WORK/none" \
  "assert_command_exists no-such-command" "assert_file_contains $WORK/text absent" \
  "assert_executable $WORK/none" "assert_not_equals a a" "assert_match a b" \
  "assert_not_empty ''" "assert_empty a" "assert_greater_than 1 2" "assert_less_than 2 1" \
  "assert_success 1" "assert_failure 0"; do
  probe test_helpers "$call 'custom message'"
  check "${call%% *} shows the caller's message" says "custom message"
done

describe "run_test_functions records one result per function"

for lib in test_helpers framework; do
  probe $lib 'test_a() { true; }' 'test_b() { false; }' run_test_functions
  check "$lib: runs every test function" counts 1 1 0
done

probe test_helpers 'test_a() { skip "no tool"; return 0; }' run_test_functions
check "skip, then success, is one skip" counts 0 0 1
check "and is not printed as passed" prints_times 0 PASSED

probe test_helpers 'test_a() { skip "no tool"; return 77; }' run_test_functions
check "skip, then return 77, is one skip" counts 0 0 1

probe test_helpers 'test_a() { return 77; }' run_test_functions
check "return 77 is a skip" counts 0 0 1

probe test_helpers 'test_a() { fail boom; true; }' run_test_functions
check "fail, then success, is one failure" counts 0 1 0
check "and is not printed as passed" prints_times 0 PASSED

probe test_helpers 'test_a() { fail boom; return 1; }' run_test_functions
check "fail, then return 1, is one failure" counts 0 1 0

probe test_helpers 'test_a() { assert_equals 1 2; assert_equals 1 1; }' run_test_functions
check "a failed assertion before a passing one is one failure" counts 0 1 0

probe test_helpers 'test_a() { fail boom; return 77; }' run_test_functions
check "a failure is not hidden by return 77" counts 0 1 0

probe test_helpers 'test_a() { skip "no tool"; return 1; }' run_test_functions
check "a failure is not hidden by a skip" counts 0 1 1

probe test_helpers 'test_a() { pass; }' run_test_functions
check "a function that calls pass is counted once" counts 1 0 0

describe "run_tests"

probe test_helpers pass run_tests
check "succeeds when a check passed" eval '(( PROBE_RC == 0 )) && counts 1 0 0'

probe test_helpers 'fail boom' run_tests
check "fails when a check failed" eval '(( PROBE_RC != 0 )) && counts 0 1 0'

probe test_helpers 'test_a() { true; }' run_tests
check "fails when nothing was checked" rejected

describe "skip_file"

probe test_helpers 'skip_file "no tool"' 'fail "still running"'
check "ends the file with status 77" eval '(( PROBE_RC == 77 ))'
check "and gives the reason" says "no tool"

describe "The helpers stay away from other processes"

# A test may run next to other tests and to the programs of the user.
test_case "nothing in test/lib stops processes by name"
if found="$(grep -nE '\b(pkill|killall)\b|tmux kill-se' "$TEST_DIR"/lib/*.zsh)"; then
  (( BROKEN += 1 ))
  fail "$found"
else
  pass
fi

describe "Test files run the tests they define"

# A test_* function that is defined and never called looks like coverage and
# checks nothing.
for file in "$TEST_DIR"/**/*_test.zsh(N.); do
  grep -q '^[[:space:]]*run_test_functions' "$file" && continue
  uncalled=()
  for name in ${(f)"$(sed -nE 's/^(test_[A-Za-z0-9_]+)\(\).*/\1/p' "$file")"}; do
    (( $(grep -cw -- "$name" "$file") > 1 )) || uncalled+=("$name")
  done
  (( ${#uncalled} )) || continue
  (( BROKEN += 1 ))
  test_case "${file#$TEST_DIR/}"
  fail "defined but never called: $uncalled"
done

rm -rf "$WORK"
exit $(( BROKEN > 0 ))
