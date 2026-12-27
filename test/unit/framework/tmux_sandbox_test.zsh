#!/usr/bin/env zsh
# Self-tests for test/lib/tmux_sandbox.zsh: its functions act on the servers and the
# directory of the sandbox, and on nothing at all when there is no sandbox.
#
# TMUX_SANDBOX is a plain variable. When it is empty, a glob below it starts at the root of
# the file system and finds the sockets of every server of this user. The functions are
# tested with recorders in place of tmux and rm, so code that goes too far does no harm.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"

describe "tmux sandbox: only its own servers and directory"

setup_test
new_tmux_sandbox
trap stop_tmux_sandbox EXIT

readonly RECORD="$TEST_TMP_DIR/record"
typeset -rx FAKES="$TEST_TMP_DIR/fakes"
mkdir -p "$FAKES"
for tool in tmux rm; do
  print -r -- "#!/bin/sh
echo \"$tool \$*\" >>${(q)RECORD}" >"$FAKES/$tool"
  chmod +x "$FAKES/$tool"
done

# Usage: call.zsh <with|without> <call> <code...>
# A shell with a sandbox of its own, or without one. For each piece of code it runs that code,
# which changes the variables, then the call, and puts the variables back. Its sandbox is
# inside the one of the test file and is removed with that.
cat >"$TEST_TMP_DIR/call.zsh" <<'SCRIPT'
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"
zmodload zsh/net/socket
path=("$FAKES" $path)
if [[ "$1" == with ]]; then
  new_tmux_sandbox
  zsocket -l "$TMUX_SOCKET" # looks like the socket of a server
  made="$TMUX_SANDBOX" socket="$TMUX_SOCKET"
fi
for code in "${@[3,-1]}"; do
  eval "$code"
  eval "$2"
  echo "status $? after: $code"
  [[ -z "$made" ]] || { TMUX_SANDBOX="$made" TMUX_SOCKET="$socket"; cd /; }
done
trap - HUP INT TERM
SCRIPT

# Usage: call <with|without> <call> <code...>
# Sets REPLY to the output, and CALLED to the commands that ran. A search of the whole file
# system takes minutes, so the shell is stopped after 20 seconds.
call() {
  local pid
  local -i end=$((SECONDS + 20))
  : >"$RECORD"
  TMUX_TMPDIR="$TMUX_SANDBOX" zsh -f "$TEST_TMP_DIR/call.zsh" "$@" >"$TEST_TMP_DIR/output" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if (( SECONDS > end )); then
      kill -KILL "$pid"
      echo "stopped after 20 seconds" >>"$TEST_TMP_DIR/output"
      break
    fi
    sleep 0.05
  done
  wait "$pid" 2>/dev/null
  REPLY="$(<"$TEST_TMP_DIR/output")"
  CALLED="$(<"$RECORD")"
}

# A directory that looks like a sandbox, but was not made by new_tmux_sandbox. Its socket is
# like one that a server left behind: nobody listens.
zmodload zsh/net/socket
readonly OTHER="$TMUX_SANDBOX/other"
mkdir -p "$OTHER/tmux-$UID"
zsocket -l "$OTHER/tmux-$UID/default"
exec {REPLY}>&-

# Code after which TMUX_SANDBOX is not the sandbox of the shell
readonly NO_SANDBOX=(
  "TMUX_SANDBOX=${(q)OTHER}"
  "TMUX_SANDBOX=${(q)OTHER}/gone"
  'TMUX_SANDBOX=.; cd "$made"'
  'TMUX_SANDBOX=""'
  'unset TMUX_SANDBOX'
  'TMUX_SANDBOX=/'
  '/bin/rm "$made/alive"' # stays like this, so it has to be the last one
)

# Usage: assert_refused <call> <expected status> <code...>
assert_refused() {
  local function="$1" code
  local -i expected="$2"
  shift 2
  call with "$function" "$@"
  for code in "$@"; do
    assert_contains "$REPLY" "status $expected after: $code"
  done
  assert_empty "$CALLED" "Commands that ran"
}

test_servers_of_the_sandbox_are_stopped() {
  call with kill_sandbox_servers :
  assert_contains "$REPLY" "status 0"
  assert_match "$CALLED" "^tmux -S $TMUX_SANDBOX/tmux\.[^/]*/tmux-$UID/default kill-server\$"
}

test_stopping_removes_the_directory() {
  call with 'stop_tmux_sandbox 5; echo "now <$TMUX_SANDBOX$TMUX_SOCKET>"' :
  assert_contains "$REPLY" "now <>"
  assert_match "$CALLED" "rm -rf $TMUX_SANDBOX/tmux\.[^/]*\$"
}

test_no_server_is_stopped_without_a_sandbox() {
  assert_refused kill_sandbox_servers 1 "${NO_SANDBOX[@]}"
}

test_nothing_is_waited_for_without_a_sandbox() {
  assert_refused "wait_for_sandbox_processes 1" 1 "${NO_SANDBOX[@]}"
}

test_nothing_is_removed_without_a_sandbox() {
  assert_refused "stop_tmux_sandbox 1" 0 "${NO_SANDBOX[@]}"
}

test_no_command_is_sent_without_a_sandbox() {
  assert_refused "sandbox_tmux kill-server" 1 "${NO_SANDBOX[@]}"
  assert_refused "sandbox_tmux kill-server" 1 'TMUX_SOCKET=""' 'unset TMUX_SOCKET' \
    "TMUX_SOCKET=/tmp/tmux-$UID/default"
}

test_nothing_happens_before_there_is_a_sandbox() {
  local function
  for function in "sandbox_tmux kill-server" "wait_for_sandbox_processes 1" \
    "stop_tmux_sandbox 1" kill_sandbox_servers; do
    call without "$function" :
    assert_match "$REPLY" "status [01] after" "$function"
    assert_empty "$CALLED" "$function"
  done
}

# A subshell inherits the variables. It may talk to the server, but not end it.
test_a_subshell_leaves_the_sandbox_alone() {
  call with "(sandbox_tmux info)" :
  assert_match "$CALLED" "^tmux -S $TMUX_SANDBOX/tmux\.[^/]*/tmux-$UID/default info\$"
  call with "(kill_sandbox_servers; wait_for_sandbox_processes 1; stop_tmux_sandbox 1)" :
  assert_empty "$CALLED"
}

# A sandbox is made in a directory whose path has 70 characters at most, less what the test
# wants to have free for the sandboxes inside its own.
test_a_sandbox_leaves_the_room_that_is_asked_for() {
  local parent="$TMUX_SANDBOX/parent"
  local -i free=$((70 - ${#parent}))
  mkdir "$parent"
  sandbox_with_room() (
    TMUX_TMPDIR="$parent"
    new_tmux_sandbox "$1"
    print -r -- "$TMUX_SANDBOX"
    stop_tmux_sandbox
  )
  assert_match "$(sandbox_with_room $free)" "^$parent/tmux\.[^/]*\$"
  assert_match "$(sandbox_with_room $((free + 1)))" "^/tmp/tmux\.[^/]*\$" "One character too few"
}

# timeout(1) signals a test twice. When both signals arrive while zsh is busy, here with a long
# expansion, it runs the trap for the second one inside the trap for the first one. In a
# function, both of them run to their end.
test_two_signals_at_once_remove_the_sandbox() {
  local busy="$TEST_TMP_DIR/busy" pid
  local -i i tries
  cat >"$busy.zsh" <<'SCRIPT'
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"
new_tmux_sandbox
trap stop_tmux_sandbox EXIT
print -r -- "$TMUX_SANDBOX" >"$1"
test_busy() { while true; do : {1..1000000}; done; }
test_busy
SCRIPT
  for i in 1 2 3; do
    rm -f "$busy"
    TMUX_TMPDIR="$TMUX_SANDBOX" zsh -f "$busy.zsh" "$busy" &
    pid=$! tries=0
    until [[ -s "$busy" ]]; do
      (( ++tries <= 400 )) || { kill -KILL "$pid"; fail "The test did not start"; return; }
      sleep 0.05
    done
    kill -TERM "$pid"
    kill -TERM "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    assert_equals $? 143 "Exit status"
    [[ ! -e "$(<"$busy")" ]] || fail "The sandbox is still there"
  done
}

# A test file that is started directly has a TEST_TMP_DIR of its own, which its exit hooks remove.
test_a_signal_after_the_sandbox_still_runs_the_exit_hooks() {
  local ended="$TEST_TMP_DIR/ended"
  mkdir "$ended"
  cat >"$ended.zsh" <<'SCRIPT'
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"
new_tmux_sandbox
stop_tmux_sandbox
kill -TERM $$
SCRIPT
  env -u TEST_TMP_DIR TMPDIR="$ended" TMUX_TMPDIR="$TMUX_SANDBOX" zsh -f "$ended.zsh"
  assert_equals $? 143 "Exit status"
  assert_empty "$(print -r -- "$ended"/*(N))" "Left behind"
}

run_test_functions
stop_tmux_sandbox
cleanup_test
run_tests
