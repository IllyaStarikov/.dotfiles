#!/usr/bin/env zsh
# The theme tests that start tmux servers keep them in directories of their own
# below /tmp. A run that is stopped halfway, by the runner's time limit or with
# Ctrl-C, must take its servers and those directories with it.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Theme tests clean up when they are stopped"

for tool in tmux fzf jq; do
  command -v "$tool" >/dev/null 2>&1 || skip_file "$tool is not installed"
done

setup_test
readonly REAL_TMUX="$(command -v tmux)"
readonly LOG="$TEST_TMP_DIR/tmux.log"
STOPPED_PID=""

# Records where each tmux server lives, then runs the real tmux.
mkdir -p "$TEST_TMP_DIR/bin"
cat >"$TEST_TMP_DIR/bin/tmux" <<SCRIPT
#!/bin/sh
echo "\$TMUX_TMPDIR" >>${(q)LOG}
exec ${(q)REAL_TMUX} "\$@"
SCRIPT
chmod +x "$TEST_TMP_DIR/bin/tmux"

# Stop what a failed check left behind.
stop_leftovers() {
  local dir
  [[ -n "$STOPPED_PID" ]] && kill -KILL "$STOPPED_PID" 2>/dev/null
  for dir in $(server_dirs); do
    # The directory is gone when the test cleaned up. tmux then ignores TMUX_TMPDIR
    # and uses /tmp, the live server, so the socket has to be named.
    "$REAL_TMUX" -S "$dir/tmux-$UID/default" kill-server 2>/dev/null
    rm -rf "$dir"
  done
  rm -f "$LOG"
}
trap stop_leftovers EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Wait up to 15 seconds until a command succeeds.
wait_until() {
  local -i tries=0
  until "$@"; do
    (( ++tries > 150 )) && return 1
    sleep 0.1
  done
}

# The directories below /tmp that the stopped test used for tmux.
server_dirs() {
  [[ -f "$LOG" ]] && grep '^/tmp/theme-' "$LOG" | sort -u
}

# Set SERVER to the process id of a running server of the stopped test.
find_server() {
  local dir
  for dir in $(server_dirs); do
    SERVER="$("$REAL_TMUX" -S "$dir/tmux-$UID/default" display-message -p '#{pid}' \
      2>/dev/null)" && [[ -n "$SERVER" ]] && return 0
  done
  return 1
}

nothing_is_left() {
  local dir
  kill -0 "$SERVER" 2>/dev/null && return 1
  for dir in $(server_dirs); do
    [[ -e "$dir" ]] && return 1
  done
  return 0
}

# Usage: assert_cleans_up <test file> <signal>
assert_cleans_up() {
  local file="$1" signal="$2" SERVER=""
  rm -f "$LOG"
  mkdir -p "$TEST_TMP_DIR/run"
  env -u TMUX -u TMUX_PANE PATH="$TEST_TMP_DIR/bin:$PATH" HOME="$TEST_TMP_DIR/run" \
    TEST_TMP_DIR="$TEST_TMP_DIR/run" zsh "$TEST_DIR/$file" >/dev/null 2>&1 </dev/null &
  STOPPED_PID=$!
  wait_until find_server || fail "$file started no tmux server"
  kill -"$signal" "$STOPPED_PID"
  wait "$STOPPED_PID"
  assert_failure $? "$file did not stop"
  STOPPED_PID=""
  wait_until nothing_is_left || fail "$file left on $signal: $(server_dirs | tr '\n' ' ')"
  stop_leftovers
}

test_isolation_test_cleans_up() {
  assert_cleans_up unit/config/theme_isolation_test.zsh TERM
}

# HUP is what the isolation test's own children get when it is stopped.
test_switching_test_cleans_up() {
  assert_cleans_up integration/theme_switching_test.zsh TERM
  assert_cleans_up integration/theme_switching_test.zsh HUP
}

test_picker_test_cleans_up() {
  assert_cleans_up integration/theme_picker_test.zsh TERM
  assert_cleans_up integration/theme_picker_test.zsh HUP
}

run_test_functions
run_tests
