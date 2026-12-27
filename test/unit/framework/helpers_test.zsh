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

# The way to accept one of several texts. `assert_contains a || assert_contains b`
# counts a failure although b matches.
probe test_helpers 'assert_match "usage: x" "Usage|usage"'
check "assert_match accepts any of several alternatives" accepted
probe test_helpers 'assert_match "options: x" "Usage|usage"'
check "and fails once when none is there" eval 'rejected && says "Usage|usage"'

# `wc -l` pads its count with blanks on macOS.
probe test_helpers 'assert_greater_than "       4" 0'
check "a blank-padded number is a number" accepted

describe "Failures explain themselves"

probe test_helpers 'assert_contains "the haystack" needle "custom message"'
check "assert_contains shows the needle" says needle
check "assert_contains shows the haystack" says "the haystack"
check "assert_contains shows the caller's message" says $'custom message\n    expected'
check "the failing line is named" says "probe_test.zsh:2"

# Where in the test a shared helper was called says more than the line of the helper.
probe test_helpers "source ${(q)TEST_DIR}/lib/nvim_full.zsh" 'expect_fact "a fact" key value'
check "also when a function of another file in lib/ has failed" \
  eval 'says "probe_test.zsh:3" && ! says "nvim_full.zsh:"'
probe test_helpers 'source "$TEST_DIR/unit/../lib/nvim_embed.zsh"' \
  'REQUIRE_NVIM_PLUGINS=1 nvim_embed_setup none'
check "however that file is named" eval 'says "probe_test.zsh:3" && ! says "nvim_embed.zsh:"'
mkdir "$WORK/lib"
print 'assert_equals a b' >"$WORK/lib/own_test.zsh"
probe test_helpers "source ${(q)WORK}/lib/own_test.zsh"
check "a test in another directory of that name is no helper" says "lib/own_test.zsh:1"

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
  "assert_file_contains $WORK/text absent" "assert_executable $WORK/none" \
  "assert_not_equals a a" "assert_match a b" "assert_not_empty ''" "assert_empty a" \
  "assert_greater_than 1 2" "assert_less_than 2 1" "assert_success 1" "assert_failure 0"; do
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

describe "The exit status of a file that is run directly"

# lines of the file | exit status
endings=(
  'fail boom; pass; exit 0|1'
  'fail boom; true|1'
  'done_testing() { exit 0; }; fail boom; done_testing|1'
  'trap : EXIT; fail boom; exit 0|1'
  'fail boom; skip_file "no tool"|1'
  'fail boom; exit 3|3'
  'pass; exit 0|0'
  'pass; false|1'
  'pass; skip_file "no tool"|77'
)
for entry in "${endings[@]}"; do
  probe test_helpers "${entry%|*}"
  check "${entry/|/ -> }" test "$PROBE_RC" -eq "${entry##*|}"
done

probe framework 'source "$TEST_DIR/lib/test_helpers.zsh"' 'fail boom; exit 0'
check "the same when the helpers are loaded twice" test "$PROBE_RC" -eq 1

rm -rf "$WORK/tmp"
probe framework 'assert_empty "$(print -r -- "$TEST_TMP_DIR"/*(ND))"'
check "framework.zsh puts nothing into the directory of the test either" accepted

# A subshell inherits the counters of the file, but its own exit status is about
# something else.
probe test_helpers 'fail boom; (exit 0) && print "the subshell succeeded"'
check "a subshell keeps its exit status" says "the subshell succeeded"

describe "A file that is started directly"

# A checkout of its own, because the point is what a test leaves in there.
readonly CHECKOUT="$WORK/a checkout"
mkdir -p "$CHECKOUT/test/unit" "$CHECKOUT/src" "$WORK/tmpdir"
cp -R "$TEST_DIR/lib" "$CHECKOUT/test/lib"
cp -R "$DOTFILES_DIR/src/lib" "$CHECKOUT/src/lib"

# Usage: start_directly [NAME=value]... -- <line>...
# Starts a test file with these lines by its relative path in the checkout. It writes each
# variable that the runner would set to a file of that name in $WORK. Sets PROBE_RC, PROBE_OUT,
# USED_TMP_DIR to the TEST_TMP_DIR of the file, and STRAY to what is new in the checkout.
start_directly() {
  local -a vars before
  while [[ "$1" != -- ]]; do
    vars+=("$1")
    shift
  done
  {
    print -r -- 'source "$(dirname "$0")/../lib/test_helpers.zsh"'
    for name in TEST_DIR DOTFILES_DIR TEST_TMP_DIR; do
      print -r -- "print -r -- \"\$(printenv $name)\" >${(q)WORK}/$name"
    done
    print -rl -- "${@:2}"
  } >"$CHECKOUT/test/unit/a_test.zsh"
  rm -f "$WORK"/{TEST_DIR,DOTFILES_DIR,TEST_TMP_DIR}
  before=("$CHECKOUT"/**/*(DN))
  PROBE_OUT="$(cd "$CHECKOUT" && env -i PATH="$PATH" HOME="$WORK/home" TMPDIR="$WORK/tmpdir" \
    "${vars[@]}" zsh test/unit/a_test.zsh 2>&1 </dev/null)"
  PROBE_RC=$?
  USED_TMP_DIR="$(<"$WORK/TEST_TMP_DIR")"
  STRAY=("$CHECKOUT"/**/*(DN))
  STRAY=("${(@)STRAY:|before}")
  COUNTS="used $USED_TMP_DIR, new in the checkout: $STRAY"
}

start_directly -- 'print stray >stray; ln -s /nowhere/stray_link; [[ -L stray_link ]]'
check "a relative name does not lead to the checkout" \
  eval '(( PROBE_RC == 0 && ${#STRAY} == 0 ))'
rm -rf -- "${STRAY[@]}"
check "the variables of the runner have defaults" eval \
  '[[ "$(<$WORK/TEST_DIR)|$(<$WORK/DOTFILES_DIR)" == "${CHECKOUT:A}/test|${CHECKOUT:A}" ]]'
check "TEST_TMP_DIR is a new directory, which is removed at the end" \
  eval '[[ "$USED_TMP_DIR" == "${WORK:A}"/tmpdir/?* && ! -e "$USED_TMP_DIR" ]]'

for ending in 'trap "[[ -d \$TEST_TMP_DIR ]] || print too early" EXIT; exit 0|0' \
  'path=(); exit 0|0' 'fail boom; exit 0|1' 'skip_file "no tool"|77' \
  'fail boom; skip_file "no tool"|1'; do
  # zsh runs its exit hooks in a subshell, and in the child of zpty, which is not a subshell.
  start_directly -- '(exit 0)' 'zmodload zsh/zpty; zpty child "exit 0"' \
    'while zpty -r child; do :; done; zpty -d child' \
    '[[ -d "$TEST_TMP_DIR" ]] || print too early' "${ending%|*}"
  check "it is removed once, at the very end, after ${ending%|*}" \
    eval '(( PROBE_RC == ${ending##*|} )) && ! says "too early" && [[ ! -e "$USED_TMP_DIR" ]]'
done

# zsh runs no exit hooks when a signal ends it.
for signal in HUP:129 INT:130 TERM:143; do
  start_directly -- "kill -${signal%:*} \$\$" 'print "still running"'
  check "SIG${signal%:*} ends the file with status ${signal#*:}, and it is removed as well" \
    eval '(( PROBE_RC == ${signal#*:} )) && ! says "still running" && [[ ! -e "$USED_TMP_DIR" ]]'
done

# timeout(1) sends its signal twice. When both arrive while zsh is busy, here with a long
# expansion, it runs the trap for the second one inside the trap for the first one.
for signals in "TERM TERM:143" "INT INT:130"; do
  for i in 1 2 3; do
    start_directly -- "(sleep 0.1; for signal in ${signals%:*}; do kill -\$signal \$\$; done) &" \
      'busy() { while (( SECONDS < 20 )); do : {1..1000000}; done; }' busy 'print "still running"'
    (( PROBE_RC == ${signals#*:} )) && [[ ! -e "$USED_TMP_DIR" ]] || break
  done
  check "it is removed also after ${signals%:*} at once" \
    eval '(( PROBE_RC == ${signals#*:} )) && ! says "still running" && [[ ! -e "$USED_TMP_DIR" ]]'
done

# As under the runner. Otherwise a comparison with a fixed text depends on who starts the test.
start_directly LC_ALL=en_US.UTF-8 LC_CTYPE=C -- \
  'assert_equals "${LC_ALL-unset} $LC_CTYPE $LC_COLLATE" "unset en_US.UTF-8 C"'
check "it sorts by bytes, and LC_ALL only sets the character set" test "$PROBE_RC" -eq 0

# timeout(1) also signals the process group, and so the rm that removes the directory. The many
# files give the second signal the time to arrive while rm runs.
test_case "it is removed also when the second signal reaches rm"
if (( ${+commands[timeout]} + ${+commands[gtimeout]} )); then
  cat >"$CHECKOUT/test/unit/a_test.zsh" <<'SCRIPT'
source "${0:A:h:h}/lib/test_helpers.zsh"
print -r -- "$TEST_TMP_DIR"
: >{1..20000}
(
  trap "" TERM
  sleep 0.1
  kill -TERM $$
  while files=(*(N)) && (( ${#files} == 20000 && SECONDS < 20 )); do :; done
  kill -TERM -- -$PPID # the group of timeout, in which this process is
) &
busy() { while (( SECONDS < 20 )); do : {1..1000000}; done; }
busy
SCRIPT
  USED_TMP_DIR="$(env -u TEST_TMP_DIR TMPDIR="$WORK/tmpdir" \
    ${commands[timeout]:-$commands[gtimeout]} --kill-after=5 30 \
    zsh "$CHECKOUT/test/unit/a_test.zsh" 2>/dev/null </dev/null)"
  PROBE_RC=$? PROBE_OUT="" COUNTS="used $USED_TMP_DIR"
  if (( PROBE_RC == 143 )) && [[ "$USED_TMP_DIR" == "${WORK:A}"/tmpdir/?* && ! -e "$USED_TMP_DIR" ]]
  then
    pass
  else
    (( BROKEN += 1 ))
    fail "exit status $PROBE_RC, $COUNTS"
  fi
else
  skip "neither timeout nor gtimeout is installed"
fi

# tmux falls back to /tmp, the live server, when the directory of its socket is gone.
start_directly -- 'zmodload zsh/net/socket; mkdir tmux-1; cd tmux-1; zsocket -l default'
check "it stays when there is a socket in it, which a program may still use" \
  eval '[[ -S "$USED_TMP_DIR/tmux-1/default" ]] && says "$USED_TMP_DIR"'

# What the helpers bring with them is found after the change of directory as well.
mkdir "$WORK/tmux"
stand_in "$WORK/tmux/tmux" <<<'exit 0'
start_directly PATH="$WORK/tmux:$PATH" -- 'print -r -- "tmux is $(whence -p tmux)"' \
  'stand_in "$TEST_TMP_DIR/gadget" <<<"echo found a gadget" && ./gadget'
check "the tmux guard comes first in PATH" says "tmux is ${CHECKOUT:A}/test/lib/guard/tmux"
check "stand_in works" eval '(( PROBE_RC == 0 )) && says "found a gadget"'

start_directly TEST_TMP_DIR="$WORK/given" -- 'print kept >file'
check "a TEST_TMP_DIR that is given is created and used" test -f "$WORK/given/file"
start_directly TEST_DIR=test/unit/.. DOTFILES_DIR=. TEST_TMP_DIR=tmp -- true
check "relative values stay valid" eval '[[ "$(<$WORK/TEST_DIR)|$(<$WORK/DOTFILES_DIR)" == \
  "$CHECKOUT/test|$CHECKOUT" && "$USED_TMP_DIR" == "$CHECKOUT/tmp" ]]'
rm -rf "$CHECKOUT/tmp"

start_directly -- 'cd /' 'source "$TEST_DIR/lib/test_helpers.zsh"' '[[ "$PWD" == / ]]'
check "loading the helpers again does not change the directory" test "$PROBE_RC" -eq 0

describe "stand_in"

mkdir -p "$WORK/bin"
readonly GADGET="${(q)WORK}/bin/gadget" WIDGET="${(q)WORK}/bin/widget"
shared="$(cat "$TEST_DIR/lib/stand_in.sh")"

probe test_helpers "stand_in $GADGET <<<'echo \"\$# arguments: \$*\"; cat; exit 3'" \
  "print input | $GADGET a 'b c'"
check "makes a program from shell commands" \
  eval '(( PROBE_RC == 3 )) && says $'\''2 arguments: a b c\ninput'\'

probe test_helpers "path=(${(q)WORK}/bin /bin)" "stand_in $GADGET <<<'echo found'" 'sh -c gadget'
check "that is found through PATH" says found

# As a setup script does for a program that has another name on Debian
probe test_helpers "stand_in $GADGET <<<'echo found'" "mkdir -p ${(q)WORK}/links" \
  "ln -sf ../bin/gadget ${(q)WORK}/links/fd" "ln -sf $GADGET ${(q)WORK}/links/bat" \
  "path=() ${(q)WORK}/links/fd && path=() ${(q)WORK}/links/bat"
check "and through links that the code under test makes" \
  eval '[[ "$PROBE_OUT" == found$'\''\n'\''found ]]'

probe test_helpers "stand_in $GADGET <<<'echo one'" "stand_in $GADGET <<<'echo two'" "$GADGET"
check "that can be replaced" eval 'says two && ! says one'

# macOS checks a new executable file when it is started for the first time, which takes a second
# or more on a busy machine.
probe test_helpers "stand_in $GADGET <<<'echo one'" "stand_in $WIDGET <<<'echo two'" \
  "[[ $GADGET -ef $WIDGET ]]"
check "without a new executable file for each of them" accepted
check "and without a change to the one that they share" \
  test "$(cat "$TEST_DIR/lib/stand_in.sh")" = "$shared"

# The one that they share is new as well. Its first start must not be while a test waits for it.
print -r -- 'echo "${0##*/}" >>"$HOME/starts"' >>"$CHECKOUT/test/lib/stand_in.sh"
start_directly -- 'stand_in ./one <<<true; stand_in ./two <<<true' './two'
check "which is started once before the first of them" \
  test "$(cat "$WORK/home/starts")" = $'.stand_in\ntwo'
cp "$TEST_DIR/lib/stand_in.sh" "$CHECKOUT/test/lib/"

# A test that forgets that a stand-in is a link, or code under test that writes to it. In a
# checkout of its own, because this one would lose the file.
start_directly -- 'stand_in ./gadget <<<"echo found"' 'print broken >./gadget' './gadget'
check "a write to a stand-in does not reach the checkout" \
  cmp -s "$CHECKOUT/test/lib/stand_in.sh" "$TEST_DIR/lib/stand_in.sh"
check "and does not change the stand-in" says $'\nfound'

# The test would go on with the real program.
for problem in "mkdir gone; cd gone; rmdir ../gone" \
  "TEST_TMP_DIR=${(q)WORK}/home; __STAND_IN=/none"; do
  probe test_helpers "cd ${(q)WORK}/bin; $problem" "stand_in ./gadget <<<'echo one'" \
    'print "still running"'
  check "ends the file when it cannot make the program, after $problem" \
    eval '(( PROBE_RC == 1 )) && says "stand-in ./gadget" && ! says "still running"'
done

describe "system_tools_without"

# Leave the commands out, and print which of four programs are found in the directory.
# Usage: probe_tools <command>...
probe_tools() {
  probe test_helpers "path=(${(q)WORK}/other \$path)" \
    "system_tools_without ${(q)WORK}/tools $*" "path=(${(q)WORK}/tools)" \
    'found=(); for name in cat ls tmux zsh; do whence -p $name >/dev/null && found+=($name); done' \
    'print -r -- "found: $found"'
}
# On Linux, tmux can be one of the system's programs. Here it is on every system.
mkdir -p "$WORK/tools" "$WORK/other"
ln -s ../runnable "$WORK/tools/tmux"
# The system can have a zsh and PATH another one, for example from Homebrew.
ln -s "$(whence -p zsh)" "$WORK/other/zsh"

probe_tools ls
check "links the programs of the system and zsh, but not the named one and tmux" \
  test "$PROBE_OUT" = "found: cat zsh"
check "the zsh is the one from PATH, not the one of the system" \
  test "$(readlink "$WORK/tools/zsh")" = "$WORK/other/zsh"
probe_tools cat zsh
check "leaves out several, also in a directory that it has filled before" \
  test "$PROBE_OUT" = "found: ls"
probe test_helpers 'ln() { print linked; }' 'system_tools_without "" ls'
check "links nothing into / when the name of the directory is empty" \
  eval '(( PROBE_RC == 1 )) && ! says linked'

describe "snapshot_dir"

readonly SHOT="$WORK/shot"
mkdir -p "$SHOT/.hidden"
print one >"$SHOT/.hidden/file"
ln -s nowhere "$SHOT/link"
# Usage: probe_change <command>. Prints how the snapshot before the command compares with the one
# after it.
probe_change() {
  probe test_helpers "cd ${(q)SHOT}" 'before="$(snapshot_dir "$PWD")"' "$1" \
    'after="$(snapshot_dir "$PWD")"' '[[ "$before" == */link* ]] || print "incomplete"' \
    '[[ "$after" == "$before" ]] && print same || print different'
}
probe_change 'touch .hidden/file'
check "is the same for the same contents" test "$PROBE_OUT" = same
for change in 'print two >.hidden/file' 'ln -sfn elsewhere link' 'mkdir .hidden/new' \
  'rm .hidden/file' 'rm link'; do
  probe_change "$change"
  check "is another one after: $change" test "$PROBE_OUT" = different
done
# A script that removes the whole directory must not look like one that changes nothing in it.
probe test_helpers "assert_empty \"\$(snapshot_dir ${(q)WORK}/none)\""
check "is not empty for a directory that does not exist" rejected

describe "sandbox_theme"

# The switcher makes every kitty on the machine read its configuration once pgrep has found one.
stand_in "$WORK/bin/pgrep" <<<"echo \"\$*\" >>${(q)WORK}/pgrep.log"
: >"$WORK/pgrep.log"
probe test_helpers "path=(${(q)WORK}/bin \$path)" 'sh -c "pgrep -x kitty"' \
  'sandbox_theme; ! sh -c "pgrep -x kitty"'
check "hides a running kitty" accepted
check "also from the programs that a test starts" test "$(cat "$WORK/pgrep.log")" = "-x kitty"

if command -v jq >/dev/null; then
  probe test_helpers 'export DEBUG=1 VERBOSE=1 THEME_DARK=catppuccin_mocha' sandbox_theme \
    '"$DOTFILES_DIR/src/theme/switch-theme.sh" dark'
  check "keeps the options of the runner from the switcher" \
    eval '(( PROBE_RC == 0 )) && ! says "DEBUG:" && ! says "$WORK"'
  check "and the default themes of the user" \
    says "$(jq -r .defaults.dark "$DOTFILES_DIR/config/themes.json")"
else
  test_case "keeps the options of the runner from the switcher"
  skip "jq is not installed"
fi

describe "nvim_plugins_synced"

plugins=("$WORK/data/nvim/lazy"/{lazy.nvim,tokyonight.nvim,blink.cmp})
ask='nvim_plugins_synced && print yes || print no'
# The variable for a CI job that has installed the plugins and must not skip their tests
for required in "" 0 1; do
  rm -rf "$WORK/data"
  mkdir -p "${(@)plugins[1,2]}"
  probe test_helpers "export XDG_DATA_HOME=${(q)WORK}/data REQUIRE_NVIM_PLUGINS=$required" "$ask"
  if [[ "$required" == 1 ]]; then
    check "ends the file as failed without the plugins, with REQUIRE_NVIM_PLUGINS=1" \
      eval '(( PROBE_RC == 1 )) && says REQUIRE_NVIM_PLUGINS && [[ "$PROBE_OUT" != *no ]]'
    check "and says where it looked for them" says "$WORK/data/nvim/lazy"
  else
    check "is false without the plugins, with REQUIRE_NVIM_PLUGINS=$required" \
      eval 'accepted && [[ "$PROBE_OUT" == no ]]'
  fi
  mkdir -p "$plugins[3]"
  probe test_helpers "export XDG_DATA_HOME=${(q)WORK}/data REQUIRE_NVIM_PLUGINS=$required" "$ask"
  check "and true with them" eval 'accepted && [[ "$PROBE_OUT" == yes ]]'
done

describe "missing_plugin"

for required in "" 0; do
  probe test_helpers "export REQUIRE_NVIM_PLUGINS=$required" 'missing_plugin one.nvim'
  check "skips the test, with REQUIRE_NVIM_PLUGINS=$required" \
    eval '(( PROBE_RC == 0 )) && counts 0 0 1 && says "one.nvim is not installed"'
done
probe test_helpers 'export REQUIRE_NVIM_PLUGINS=1' 'missing_plugin one.nvim'
check "fails it, with REQUIRE_NVIM_PLUGINS=1" \
  eval 'rejected && says "one.nvim is not installed, but REQUIRE_NVIM_PLUGINS is set"'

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

# Usage: chained_assertions <file>... Prints the lines, continued ones joined, that call
# one assertion when another one did not hold. The first one has then already failed.
chained_assertions() {
  awk '/^[[:space:]]*#/ { next }
    { line = line $0 }
    sub(/\\$/, "", line) { next }
    line ~ /assert_[a-z_]+ .*\|\|[[:space:]]*assert_/ { print FILENAME ": " line }
    { line = "" }' "$@"
}
{
  print -r -- 'assert_equals 1 2 \'
  print -r -- '  || assert_equals 1 1'
} >"$WORK/chain"
test_case "no test joins assertions with ||"
found="$(chained_assertions "$TEST_DIR"/**/*_test.zsh(N.))"
if [[ -n "$found" || -z "$(chained_assertions "$WORK/chain")" ]]; then
  (( BROKEN += 1 ))
  fail "use assert_match with alternatives instead: $found"
else
  pass
fi

describe "Every helper is used"

# Usage: is_called <function of test_helpers.zsh> <file>...
# A call does not reach that function in a file which defines one of the same name.
is_called() {
  local name="$1"
  local -a files=(${(f)"$(grep -LE "^[[:space:]]*$name\(\)" "${@:2}")"})
  (( ${#files} )) \
    && grep -qE "(^|[;&|{(!]|if|then|do|else)[[:space:]]*$name([[:space:];)]|\$)" "${files[@]}"
}

# The other test files and helpers, without comments. This file calls each helper to test it.
callers=("$TEST_DIR"/**/*.zsh(N.))
callers=("${(@)callers:#*/(test_helpers|helpers_test).zsh}")
mkdir "$WORK/callers"
awk -v directory="$WORK/callers" 'FNR == 1 { close(file); file = directory "/" ++files }
  !/^[[:space:]]*#/ { print >file }' "${callers[@]}"
unused=()
for name in ${(ok)functions[(I)[a-z]*]}; do
  [[ "${functions_source[$name]:-}" == */test_helpers.zsh ]] || continue
  is_called "$name" "$WORK"/callers/*(N) || unused+=("$name")
done
test_case "test_helpers.zsh has no function that no test calls"
if (( ${#unused} )); then
  (( BROKEN += 1 ))
  fail "not called: $unused"
else
  pass
fi

# A copy in a test file runs instead of the helper, and the check above counts its calls.
replaced=()
for name in ${(ok)functions[(I)[a-z]*]}; do
  [[ "${functions_source[$name]:-}" == */test_helpers.zsh ]] || continue
  for file in ${(f)"$(grep -lE "^(function )?$name *\(\)" "${callers[@]}")"}; do
    replaced+=("$name in ${file#$TEST_DIR/}")
  done
done
test_case "no test defines a function of test_helpers.zsh again"
if (( ${#replaced} )); then
  (( BROKEN += 1 ))
  fail "use the helper: ${(j:, :)replaced}"
else
  pass
fi

print 'before="$(snapshot_dir "$HOME")"' >"$WORK/caller"
{ print -l 'snapshot_dir() {' '  true' '}'; cat "$WORK/caller" } >"$WORK/own_copy"
test_case "a file with its own copy of a helper is no caller of the shared one"
if is_called snapshot_dir "$WORK/own_copy" \
  || ! is_called snapshot_dir "$WORK/own_copy" "$WORK/caller"; then
  (( BROKEN += 1 ))
  fail "is_called is wrong about one of them"
else
  pass
fi

describe "The documentation matches the code"

# The commands in the examples of lib/README.md, and every assertion that is mentioned
readonly LIB_README="$TEST_DIR/lib/README.md"
documented=(
  ${(f)"$(awk '/^```/ { code = !code; next } code && $1 ~ /^[a-z_]+$/ { print $1 }' "$LIB_README")"}
  ${(f)"$(grep -ohE 'assert_[a-z_]+' "$TEST_DIR/README.md" "$LIB_README")"}
)
unknown=()
for name in ${(u)documented}; do
  whence "$name" >/dev/null || unknown+=("$name")
done
test_case "the documented helpers exist"
if (( ${#unknown} || ${#documented} == 0 )); then
  (( BROKEN += 1 ))
  fail "not defined: $unknown"
else
  pass
fi

undocumented=()
for name in ${(k)functions[(I)assert_*]}; do
  [[ "${functions_source[$name]:-}" == */test_helpers.zsh ]] || continue
  grep -qwF -- "$name" "$LIB_README" || undocumented+=("$name")
done
test_case "lib/README.md lists every assertion"
if (( ${#undocumented} )); then
  (( BROKEN += 1 ))
  fail "missing: $undocumented"
else
  pass
fi

# Compare the section "Files" of a README with test/lib. Each entry starts with the name of a
# file and can end with some of its functions in parentheses.
# Usage: wrong_file_entries <README>
wrong_file_entries() {
  local entry name file
  local -a entries actual=("$TEST_DIR"/lib/**/*(N.))
  local -aU listed
  entries=(${(f)"$(awk '/^#/ { inside = /^## Files$/ }
    !inside || !NF { next }
    /^- / { print entry; entry = "" }
    { entry = entry " " $0 }
    END { print entry }' "$1")"})
  for entry in "${(@M)entries:# - *}"; do
    file="${${entry#*\`}%%\`*}"
    listed+=("$file" ${(f)"$(grep -oE '`[^` ]+\.(zsh|sh|lua)`' <<<"$entry" | tr -d '`')"})
    for name in ${(f)"$(grep -oE '\(`[^)]*\)' <<<"$entry" | grep -oE '[a-z0-9_]+')"}; do
      grep -qE "^$name\(\)" "$TEST_DIR/lib/$file" || print -r -- "$file does not define $name"
    done
  done
  actual=("${(@)${(@)actual#$TEST_DIR/lib/}:#README.md}")
  for name in ${actual:|listed}; do print -r -- "$name is not listed"; done
  for name in ${listed:|actual}; do print -r -- "$name does not exist"; done
}

test_case "lib/README.md lists the files in lib/ and functions that they define"
found="$(wrong_file_entries "$LIB_README")"
# The check itself has to notice each kind of mistake.
sed -e '/^- `zsh_sandbox.zsh`/,/)$/d' -e 's/`calls`/`run_with_timeout`/' \
  -e 's/`guard\/tmux`/`old_name.zsh`/' "$LIB_README" >"$WORK/README.md"
expected="install_sandbox.zsh does not define run_with_timeout
guard/tmux is not listed
zsh_sandbox.zsh is not listed
old_name.zsh does not exist"
if [[ -n "$found" || "$(wrong_file_entries "$WORK/README.md")" != "$expected" ]]; then
  (( BROKEN += 1 ))
  fail "$found; with mistakes: $(wrong_file_entries "$WORK/README.md")"
else
  pass
fi

# A file that is deleted or renamed is easily forgotten in the comment of another one.
test_case "the files that the comments in lib/ name exist"
named=() unknown=()
for name in ${(fu)"$(grep -hE '^ *(#|--)' "$TEST_DIR"/lib/**/*(N.) \
  | grep -oE '[$~A-Za-z0-9_.*<>/-]+')"}; do
  name="${name%.}"
  [[ "$name" == (.github|config|src|test)/?* && "$name" != *[\*\<]* ]] || continue
  named+=("$name")
  [[ -e "$DOTFILES_DIR/$name" ]] || unknown+=("$name")
done
if (( ${#unknown} || ${#named} == 0 )); then
  (( BROKEN += 1 ))
  fail "do not exist: $unknown"
else
  pass
fi

rm -rf "$WORK"
exit $(( BROKEN > 0 ))
