#!/usr/bin/env zsh
# Tests that start tmux servers, those of the themes and of tmux itself, are
# stopped halfway here, as the time limit of the runner does. Nothing may be left
# of them, and until the last of their processes is gone, the directories with
# their sockets have to stay: tmux falls back to /tmp, the live server, when
# TMUX_TMPDIR names a missing one.
#
# Two fences keep the stopped tests away from other servers: the guard that all
# tests have, and a stand-in for tmux that only accepts sockets of this file.

export TEST_DIR="${TEST_DIR:-${0:A:h}/..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"

describe "Tests with tmux servers clean up when they are stopped"

for tool in tmux fzf jq; do
  command -v "$tool" >/dev/null 2>&1 || skip_file "$tool is not installed"
done

setup_test
# The innermost sandbox is that of a suite in the isolation test. If there were no
# room for it below this one, it would be in /tmp, out of reach for this file.
nested="/tmux.XXXXXX/1/tmux.XXXXXX/13"
new_tmux_sandbox ${#nested}
trap stop_tmux_sandbox EXIT

# The guard names a socket in every command and runs the next tmux in PATH, this
# one. It notes the sockets of new servers, and commands that it refuses.
real_tmux=(${$(whence -ap tmux):#*/lib/guard/tmux})
readonly SERVERS="$TEST_TMP_DIR/servers" REFUSED="$TEST_TMP_DIR/refused"
mkdir -p "$TEST_TMP_DIR/bin"
cat >"$TEST_TMP_DIR/bin/tmux" <<SCRIPT
#!/bin/sh
case "\$1 \$2" in
  "-S "${(q)TMUX_SANDBOX}/*|"-S "${(q)TEST_TMP_DIR}/*) ;;
  *) echo "\$*" >>${(q)REFUSED}; exit 1 ;;
esac
case "\$*" in *" new-session "*) echo "\$2" >>${(q)SERVERS} ;; esac
exec ${(q)real_tmux[1]} "\$@"
SCRIPT
chmod +x "$TEST_TMP_DIR/bin/tmux"

# Wait up to a minute until a command succeeds.
wait_until() {
  local -i tries=0
  until "$@"; do
    (( ++tries > 600 )) && return 1
    sleep 0.1
  done
}

# True when one of the noted servers has a socket that matches the pattern.
server_runs() {
  local socket
  for socket in "${(@f)$(<"$SERVERS")}"; do
    [[ "$socket" == ${~1} && -S "$socket" ]] && return 0
  done
  return 1
}

# Usage: assert_cleans_up <test file> <pattern of a socket to wait for>
typeset -i runs=0
assert_cleans_up() {
  local file="$1" run="$TMUX_SANDBOX/$((++runs))" pid
  mkdir -p "$run" "$TEST_TMP_DIR/run"
  : >"$SERVERS"
  env -u TMUX -u TMUX_PANE TMUX_TMPDIR="$run" PATH="$TEST_TMP_DIR/bin:$PATH" \
    HOME="$TEST_TMP_DIR/run" TEST_TMP_DIR="$TEST_TMP_DIR/run" \
    zsh "$TEST_DIR/$file" >"$TEST_TMP_DIR/output" 2>&1 </dev/null &
  pid=$!
  wait_until server_runs "$2" || fail "It started no tmux server: $(<"$TEST_TMP_DIR/output")"

  # timeout(1) signals its child and then the process group of the child.
  kill -TERM "$pid"
  kill -TERM "$pid" 2>/dev/null
  wait "$pid"
  assert_equals $? 143 "Exit status"
  wait_for_sandbox_processes 20 || { fail "Processes are still running"; return; }
  assert_empty "$(find "$run" -mindepth 1)" "Files are left"
  [[ ! -e "$REFUSED" ]] || fail "It tried to reach another server: $(<"$REFUSED")"
}

test_stopped_switching_test_leaves_nothing() {
  assert_cleans_up integration/theme_switching_test.zsh "*"
}

test_stopped_picker_test_leaves_nothing() {
  assert_cleans_up integration/theme_picker_test.zsh "*"
}

# Stopped while a test that it runs has a server of its own.
test_stopped_isolation_test_leaves_nothing() {
  assert_cleans_up unit/config/theme_isolation_test.zsh "$TMUX_SANDBOX/*/tmux.*/*/tmux.*"
}

test_stopped_tmux_config_tests_leave_nothing() {
  assert_cleans_up unit/config/tmux_test.zsh "*"
  assert_cleans_up functional/tmux_test.zsh "*"
}

# Stopped when the terminal and the session in it have a server each. The one of the
# terminal has the socket "client".
test_stopped_tmux_auto_test_leaves_nothing() {
  assert_cleans_up unit/scripts/tmux_auto_test.zsh "*/client"
}

# The process that is still running here is not told to stop.
test_sockets_outlive_the_processes_that_may_use_them() {
  local dir="$TEST_TMP_DIR/slow" pid
  mkdir "$dir"
  cat >"$dir/test.zsh" <<'SCRIPT'
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"
new_tmux_sandbox
trap stop_tmux_sandbox EXIT
TMUX_TMPDIR="$TMUX_SANDBOX" sh -c '
  echo "$TMUX_TMPDIR" >"$1/started"
  until [ -e "$1/stopped" ]; do sleep 0.05; done
  sleep 1
  [ -d "$TMUX_TMPDIR" ] && echo there >"$1/result"' sh "$1" &
wait
SCRIPT
  TMUX_TMPDIR="$TMUX_SANDBOX" zsh "$dir/test.zsh" "$dir" &
  pid=$!
  wait_until test -s "$dir/started" || { fail "The process did not start"; return; }
  kill -TERM "$pid"
  touch "$dir/stopped"
  wait "$pid"
  assert_equals "$(cat "$dir/result" 2>&1)" there "The directory was removed too early"
  [[ ! -e "$(<"$dir/started")" ]] || fail "The directory was not removed"
}

test_sockets_stay_when_a_process_does_not_end() {
  local -x TMUX_TMPDIR="$TMUX_SANDBOX"
  (
    new_tmux_sandbox
    print -r -- "$TMUX_SANDBOX" >"$TEST_TMP_DIR/kept"
    sleep 60 &
    stop_tmux_sandbox 1
    kill $!
  ) >"$TEST_TMP_DIR/output"
  assert_contains "$(<"$TEST_TMP_DIR/output")" "still running"
  assert_directory_exists "$(<"$TEST_TMP_DIR/kept")"
}

run_test_functions
stop_tmux_sandbox
cleanup_test
run_tests
