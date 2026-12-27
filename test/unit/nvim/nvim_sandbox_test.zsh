#!/usr/bin/env zsh
# Test: a file that uses test/lib/nvim_sandbox.zsh removes its directory when it is stopped, also
# while Neovim hangs. A stand-in takes the place of Neovim.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

readonly PROBE="$TEST_TMP_DIR/probe.zsh"

# Like Neovim in an endless loop, where it does not get to a signal. It ends in half a minute if
# nothing stops it.
mkdir "$TEST_TMP_DIR/bin"
stand_in "$TEST_TMP_DIR/bin/nvim" <<'SH'
trap "" INT TERM
echo "$$ $NVIM_SANDBOX" >"$TEST_TMP_DIR/hangs"
for _ in {1..300}; do sleep 0.1; done
SH
path=("$TEST_TMP_DIR/bin" $path)

# Write a test file that sets up the sandbox and then has these lines.
# Usage: write_probe <line>...
write_probe() {
  {
    print -r -- 'source "$TEST_DIR/lib/test_helpers.zsh"'
    print -r -- 'source "$TEST_DIR/lib/nvim_sandbox.zsh"'
    print -r -- 'nvim_sandbox_init || exit $?'
    print -r -- 'trap nvim_sandbox_cleanup EXIT'
    print -rl -- "$@"
  } >"$PROBE"
}

# Usage: expect_removed <directory>
expect_removed() {
  assert_match "$1" '/nvim-sandbox\.[^/]+$' || return
  [[ -e "$1" ]] || return 0
  rm -rf "$1"
  fail "$1 is left behind"
}

test_a_file_that_is_stopped_removes_its_directory() {
  local signal expected output rc
  local -a lines
  for signal expected in INT 130 TERM 143; do
    write_probe 'print -r -- "$NVIM_SANDBOX"' '[[ -d "$NVIM_SANDBOX/work" ]] && print made' \
      "kill -$signal \$\$" 'print "still running"'
    output="$(zsh "$PROBE" 2>&1 </dev/null)"
    rc=$?
    lines=("${(@f)output}")
    assert_equals "$rc: ${lines[2,-1]}" "$expected: made" "After SIG$signal"
    expect_removed "${lines[1]}"
  done
}

test_a_file_that_is_stopped_while_neovim_hangs_removes_its_directory() {
  local output="$TEST_TMP_DIR/output" directory
  local -i file nvim
  write_probe 'nvim_sandbox_config </dev/null'

  # As the runner does it: timeout(1) passes the signal on to the file and everything in its process
  # group, and after five seconds it sends SIGKILL.
  timeout --kill-after=5 60 zsh "$PROBE" >"$output" 2>&1 </dev/null &
  file=$!
  repeat 1500; do
    [[ -s "$TEST_TMP_DIR/hangs" ]] && break
    sleep 0.02
  done
  kill -TERM "$file"
  wait "$file"

  if ! read -r nvim directory <"$TEST_TMP_DIR/hangs"; then
    fail "Neovim was not started: $(<"$output")"
    return
  fi
  if (( nvim > 1 )) && kill -KILL "$nvim" 2>/dev/null; then
    fail "Neovim still runs"
  fi
  expect_removed "$directory"
}

# timeout(1) signals a file twice. When both signals arrive while zsh is busy, here with a long
# expansion, it runs the trap for the second one inside the trap for the first one. In a function,
# both of them run to their end. The loop ends by itself, because a background job starts with INT
# ignored: without a trap for it, nothing would stop the file.
test_two_signals_at_once_remove_the_directory() {
  local output="$TEST_TMP_DIR/busy" signal expected directory file rc
  local -i tries
  write_probe 'print -r -- "$NVIM_SANDBOX"' \
    'test_busy() { while (( SECONDS < 10 )); do : {1..1000000}; done; }' 'SECONDS=0; test_busy'
  for signal expected in INT 130 TERM 143; do
    rm -f "$output"
    zsh "$PROBE" >"$output" 2>&1 </dev/null &
    file=$! tries=0
    until [[ -s "$output" ]]; do
      (( ++tries <= 400 )) || { kill -KILL "$file"; fail "The file did not start"; return; }
      sleep 0.05
    done
    kill -$signal "$file"
    kill -$signal "$file" 2>/dev/null
    wait "$file" 2>/dev/null
    rc=$?
    assert_equals "$rc" "$expected" "Exit status after two SIG$signal"
    read -r directory <"$output"
    expect_removed "$directory"
  done
}

# timeout(1) also signals the process group, and so the rm that removes the directory.
test_a_signal_during_the_cleanup_does_not_stop_it() {
  local signal expected output rc
  mkdir "$TEST_TMP_DIR/signaled"
  stand_in "$TEST_TMP_DIR/signaled/rm" <<'SH'
kill -s "$SIGNAL" "$PPID" "$$"
exec /bin/rm "$@"
SH
  write_probe 'print -r -- "$NVIM_SANDBOX"' 'path=("$TEST_TMP_DIR/signaled" $path)' \
    'kill -s "$SIGNAL" $$'
  for signal expected in HUP 129 INT 130 TERM 143; do
    output="$(SIGNAL=$signal zsh "$PROBE" 2>&1 </dev/null)"
    rc=$?
    assert_equals "$rc" "$expected" "Exit status after two SIG$signal"
    expect_removed "$output"
  done
}

run_test_functions
run_tests
