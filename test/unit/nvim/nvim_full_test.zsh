#!/usr/bin/env zsh
# What test/lib/nvim_full.zsh does when a test goes wrong: a session that hangs ends in time to
# say what it saw, and a file that is stopped removes its directory. Also that a test can let
# Neovim write to the plugins without a change to the installed ones.
#
# An empty configuration takes the place of the real one, so this needs no plugins. As with
# nvim_embed_test.zsh, the file is here because the CI job with the plugins runs this directory.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

readonly PROBE="$TEST_TMP_DIR/session.zsh"
readonly CHECKOUT="$TEST_TMP_DIR/checkout"
readonly DATA="$TEST_TMP_DIR/data"

mkdir -p "$CHECKOUT"/{config,src/neovim} "$DATA/nvim/lazy"/{lazy.nvim,tokyonight.nvim,blink.cmp}
ln -sfn "$TEST_DIR" "$CHECKOUT/test"
ln -sfn "$DOTFILES_DIR/src/lib" "$CHECKOUT/src/lib"
: >"$CHECKOUT/src/neovim/init.lua"
print '{}' >"$CHECKOUT/src/neovim/lazy-lock.json"

mkdir "$TEST_TMP_DIR/bin"
stand_in "$TEST_TMP_DIR/bin/nvim" <<<'echo "limit=$NVIM_FULL_LIMIT"'

# Write a test file that calls nvim_full_setup and then has these lines.
# Usage: write_probe <line>...
write_probe() {
  {
    print -r -- 'source "$TEST_DIR/lib/test_helpers.zsh"'
    print -r -- 'source "$TEST_DIR/lib/nvim_full.zsh"'
    print -r -- 'nvim_full_setup || exit $?'
    print -r -- 'trap nvim_full_cleanup EXIT'
    print -rl -- "$@"
  } >"$PROBE"
}

# Run such a file. The runner gives it <limit> seconds, or its usual time without one, and <age> of
# them are over. Sets OUT and RC.
# Usage: probe <limit> <age> <line>...
probe() {
  write_probe "SECONDS=$2" "${@:3}"
  OUT="$(DOTFILES_DIR="$CHECKOUT" XDG_DATA_HOME="$DATA" TEST_TIMEOUT="$1" \
    zsh "$PROBE" 2>&1 </dev/null)"
  RC=$?
}

# Usage: expect_removed <directory>
expect_removed() {
  assert_match "$1" '/nvim-full\.[^/]+$' || return
  [[ -e "$1" ]] || return 0
  rm -rf "$1"
  fail "$1 is left behind"
}

test_a_session_that_hangs_reports_what_it_saw() {
  if ! command -v nvim >/dev/null; then
    skip "nvim is not installed"
    return
  fi
  probe 60 55 "nvim_full_run <<'LUA'" \
    'child.report("first", child.lua("return 6 * 7"))' 'vim.wait(20000)' LUA
  assert_equals "$RC" 1 "Status"
  assert_contains "$OUT" "first=42"
  assert_contains "$OUT" "Neovim did not answer"
}

test_a_session_ends_before_the_runner_stops_the_file() {
  local -a path=("$TEST_TMP_DIR/bin" $path)
  local limit age left
  # Four fifths of what is left. One more second would not change these results. Without the
  # runner nothing stops the file after 120 seconds.
  for limit age left in "" 4 92 "" 104 12 "" 130 96 60 14 36; do
    probe "$limit" "$age" 'nvim_full_run </dev/null' 'print -r -- "${fact[limit]-}"'
    assert_equals "$OUT" "$left" "After $age of ${limit:-120} seconds"
  done
}

test_a_file_that_is_stopped_removes_its_directory() {
  local -a path=("$TEST_TMP_DIR/bin" $path) lines
  local signal rc
  for signal rc in INT 130 TERM 143; do
    probe "" 0 'print -r -- "$NVIM_FULL"' '[[ -d "$NVIM_FULL_FILES" ]] && print made' \
      "kill -$signal \$\$" 'print "still running"'
    lines=("${(@f)OUT}")
    assert_equals "$RC: ${lines[2,-1]}" "$rc: made" "After SIG$signal"
    expect_removed "${lines[1]}"
  done
}

# timeout(1) signals a file twice. When both signals arrive while zsh is busy, here with a long
# expansion, it runs the trap for the second one inside the trap for the first one. In a function,
# both of them run to their end. The loop ends by itself, because a background job starts with INT
# ignored: without a trap for it, nothing would stop the file.
test_two_signals_at_once_remove_the_directory() {
  local -a path=("$TEST_TMP_DIR/bin" $path)
  local output="$TEST_TMP_DIR/busy" signal expected directory file rc
  local -i tries
  write_probe 'print -r -- "$NVIM_FULL"' \
    'test_busy() { while (( SECONDS < 10 )); do : {1..1000000}; done; }' 'SECONDS=0; test_busy'
  for signal expected in INT 130 TERM 143; do
    rm -f "$output"
    DOTFILES_DIR="$CHECKOUT" XDG_DATA_HOME="$DATA" zsh "$PROBE" >"$output" 2>&1 </dev/null &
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
  local -a path=("$TEST_TMP_DIR/bin" $path)
  local signal expected
  mkdir "$TEST_TMP_DIR/signaled"
  stand_in "$TEST_TMP_DIR/signaled/rm" <<'SH'
kill -s "$SIGNAL" "$PPID" "$$"
exec /bin/rm "$@"
SH
  for signal expected in HUP 129 INT 130 TERM 143; do
    SIGNAL=$signal probe "" 0 'print -r -- "$NVIM_FULL"' \
      'path=("$TEST_TMP_DIR/signaled" $path)' 'kill -s "$SIGNAL" $$'
    assert_equals "$RC" "$expected" "Exit status after two SIG$signal"
    expect_removed "$OUT"
  done
}

test_linked_plugins_can_be_written_to() {
  local installed="$TEST_TMP_DIR/installed" new="$TEST_TMP_DIR/linked" release=target/release
  local -a names
  mkdir -p "$installed"/{blink.cmp/{lua,$release},empty.nvim,other.nvim/lua}
  touch "$installed/other.nvim"/{.stylua.toml,init.lua}
  print -n v9.9.9 >"$installed/blink.cmp/$release/version"

  source "$TEST_DIR/lib/nvim_full.zsh"
  link_nvim_plugins "$installed" "$new" || fail "link_nvim_plugins failed"
  # lazy.nvim takes only directories for plugins.
  names=("$new"/*(N/:t))
  assert_equals "$names" "blink.cmp empty.nvim other.nvim"
  assert_equals "$(readlink "$new/other.nvim/.stylua.toml")" "$installed/other.nvim/.stylua.toml"
  assert_equals "$(readlink "$new/other.nvim/lua")" "$installed/other.nvim/lua"
  assert_equals "$(readlink "$new/blink.cmp/lua")" "$installed/blink.cmp/lua"

  assert_equals "$(cat "$new/blink.cmp/$release/version")" v1.0.0
  print -n v2.0.0 >"$new/blink.cmp/$release/version"
  assert_equals "$(cat "$installed/blink.cmp/$release/version")" v9.9.9
}

run_test_functions
run_tests
