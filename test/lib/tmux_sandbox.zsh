#!/usr/bin/env zsh
# Private tmux servers for a test file, and a safe end for them.
#
#   source "$TEST_DIR/lib/tmux_sandbox.zsh"    # after test_helpers.zsh
#   new_tmux_sandbox                           # sets TMUX_SANDBOX and TMUX_SOCKET
#   trap stop_tmux_sandbox EXIT                # for a test that is stopped halfway
#   sandbox_tmux -f /dev/null new-session -d   # always names TMUX_SOCKET
#   TMUX_TMPDIR="$TMUX_SANDBOX" some_script    # plain tmux in there finds it too
#   stop_tmux_sandbox                          # before run_tests
#
# tmux falls back to /tmp, where the live server is, when TMUX_TMPDIR names a
# directory that is gone. So the directory must outlive every process that was
# told its name, also when the test is stopped while such a process runs. Each
# process that is started after new_tmux_sandbox inherits an open pipe, and the
# directory is removed only when the last of them has ended.
#
# tmux closes that pipe for the programs in its panes. A pane that runs more
# than a shell should open it again: "exec 9>$TMUX_SANDBOX/alive; ..."

zmodload zsh/system

# Create the directory for the sockets. It is private to this shell: subshells
# and other children never remove it.
#
# Usage: new_tmux_sandbox [room]
# A test that runs tests with sandboxes of their own needs room for their paths:
# the number of characters between the directory that TMUX_TMPDIR names here and
# the one that it names for the innermost of them.
new_tmux_sandbox() {
  # Stay below the directory of the runner, or of the test that runs this one,
  # which look there for servers this shell could not stop because it was killed.
  # The limit leaves room for the rest of a socket path, of 104 bytes at most.
  local parent="${TMUX_TMPDIR:-/tmp}"
  [[ -d "$parent" ]] && (( ${#parent} + ${1:-0} <= 70 )) || parent=/tmp

  TMUX_SANDBOX="$(mktemp -d "$parent/tmux.XXXXXX")" || exit 1
  TMUX_SANDBOX_OWNER="$sysparams[pid]"
  TMUX_SOCKET="$TMUX_SANDBOX/tmux-$UID/default"
  mkdir -m 700 "${TMUX_SOCKET:h}" && mkfifo "$TMUX_SANDBOX/alive" || exit 1
  exec {TMUX_SANDBOX_PIPE}<>"$TMUX_SANDBOX/alive"

  # A signal ends the shell without running the EXIT trap unless it is trapped.
  # timeout(1) sends TERM twice, and only the first one counts. A trap must not
  # replace itself with `trap ""` for that: when the second signal is handled
  # inside the first one, zsh 5.9 goes on with a trap that is gone, and crashes.
  TMUX_SANDBOX_SIGNALS=0
  trap '(( TMUX_SANDBOX_SIGNALS++ )) || exit 129' HUP
  trap '(( TMUX_SANDBOX_SIGNALS++ )) || exit 130' INT
  trap '(( TMUX_SANDBOX_SIGNALS++ )) || exit 143' TERM
}

# True when TMUX_SANDBOX names a directory that new_tmux_sandbox has made. Ask
# before using the variable: with an empty one, "$TMUX_SANDBOX"/** is the whole
# file system, with the sockets of every server of this user in it.
is_tmux_sandbox() {
  [[ "${TMUX_SANDBOX:-}" == /?* && -p "$TMUX_SANDBOX/alive" ]]
}

# True in the shell that called new_tmux_sandbox. Its traps also run in some
# child processes, which must leave everything alone.
owns_tmux_sandbox() {
  is_tmux_sandbox && [[ "$sysparams[pid]" == "${TMUX_SANDBOX_OWNER:-}" ]]
}

# Run a tmux command on the server of this test.
sandbox_tmux() {
  if ! is_tmux_sandbox || [[ "${TMUX_SOCKET:-}" != "$TMUX_SANDBOX"/?* ]]; then
    echo "sandbox_tmux: there is no sandbox, call new_tmux_sandbox first" >&2
    return 1
  fi
  tmux -S "$TMUX_SOCKET" "$@"
}

# Wait until every process started since new_tmux_sandbox has ended, servers
# included. Returns 1 when that takes longer than the given number of seconds,
# and in a shell that has no sandbox of its own.
wait_for_sandbox_processes() {
  owns_tmux_sandbox || return 1
  local pipe rc REPLY
  # Reading ends when nobody has the pipe open for writing any more.
  exec {pipe}<"$TMUX_SANDBOX/alive"
  exec {TMUX_SANDBOX_PIPE}>&-
  sysread -i "$pipe" -t "$1"
  rc=$?
  exec {TMUX_SANDBOX_PIPE}<>"$TMUX_SANDBOX/alive"
  exec {pipe}<&-
  (( rc == 5 )) # end of file
}

# Stop every server in the sandbox, also those of tests that this one started.
# Returns 1 in a shell that has no sandbox of its own.
kill_sandbox_servers() {
  owns_tmux_sandbox || return 1
  local socket
  for socket in "$TMUX_SANDBOX"/**/tmux-$UID/*(N=); do
    tmux -S "$socket" kill-server 2>/dev/null
  done
  return 0
}

# Stop the servers and remove the sandbox. A process that is still running after
# the given number of seconds (default 10) is a failure, and the directory stays.
stop_tmux_sandbox() {
  owns_tmux_sandbox || return 0
  trap '' HUP INT TERM
  kill_sandbox_servers
  if wait_for_sandbox_processes "${1:-10}"; then
    exec {TMUX_SANDBOX_PIPE}>&-
    rm -rf "$TMUX_SANDBOX"
  else
    # One of them may have started a server after the others were stopped.
    kill_sandbox_servers
    fail "Processes of this test are still running, so $TMUX_SANDBOX was not removed"
  fi
  TMUX_SANDBOX="" TMUX_SOCKET=""
  trap - HUP INT TERM
}
