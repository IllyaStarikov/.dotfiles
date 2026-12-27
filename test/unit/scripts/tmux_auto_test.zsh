#!/usr/bin/env zsh
# Behavioral tests for tmux-auto: the tmux commands it issues, against a stub, and
# the session a client really ends up in, against private tmux servers.

source "$(dirname "$0")/../../lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"

SCRIPT_PATH="$DOTFILES_DIR/src/scripts/tmux-auto"

WORK="$(mktemp -d "$TEST_TMP_DIR/tmux-auto.XXXXXX")"
WORK="${WORK:A}"
# An empty HOME keeps the owner's zshenv from putting other directories ahead of
# the stub in PATH. Without TMUX the script behaves as in a plain terminal.
export HOME="$WORK/home" ZDOTDIR="$WORK/home"
export GIT_CEILING_DIRECTORIES="$WORK"
unset TMUX TMUX_PANE
mkdir -p "$HOME" "$WORK/bin"

export CALLS="$WORK/calls"
cat >"$WORK/bin/tmux" <<'STUB'
#!/bin/sh
echo "tmux $*" >>"$CALLS"
[ "$1" != has-session ] || exit "${STUB_HAS_SESSION:-0}"
STUB
chmod +x "$WORK/bin/tmux"

# Run tmux-auto in a new directory with the stub tmux. Sets OUT, RC and CALLED.
# Usage: run_in <directory> [argument...]
run_in() {
  mkdir -p "$WORK/$1"
  : >"$CALLS"
  OUT="$(cd "$WORK/$1" && shift && PATH="$WORK/bin:$PATH" "$SCRIPT_PATH" "$@" 2>&1)"
  RC=$?
  CALLED="$(<"$CALLS")"
}

test_rejects_extra_args() {
  run_in extra one two
  assert_equals "$RC" 2
  assert_contains "$OUT" "too many arguments"
  assert_empty "$CALLED"
}

test_help() {
  local flag
  for flag in -h --help; do
    run_in help $flag
    assert_equals "$RC" 0 "$flag"
    assert_contains "$OUT" "Usage: tmux-auto [path]"
    assert_empty "$CALLED"
  done
}

test_missing_directory() {
  run_in missing nowhere
  assert_equals "$RC" 1
  assert_empty "$CALLED"
}

test_session_is_named_after_the_directory() {
  run_in myproject
  assert_equals "$CALLED" "tmux new-session -A -s myproject"
}

test_session_name_has_no_dots_or_colons() {
  run_in .foo.bar:baz
  assert_equals "$CALLED" "tmux new-session -A -s foo_bar-baz"
}

test_path_argument() {
  mkdir -p "$WORK/widget"
  run_in elsewhere ../widget
  assert_equals "$CALLED" "tmux new-session -A -s widget"
}

test_session_is_named_after_the_repository() {
  command -v git >/dev/null || return 77
  git init -q "$WORK/repo"
  run_in repo/src/deep
  assert_equals "$CALLED" "tmux new-session -A -s repo"
}

test_inside_tmux_creates_then_switches() {
  local -x TMUX=/nowhere,1,0 STUB_HAS_SESSION=1
  run_in inner
  assert_equals "$RC" 0
  assert_equals "$CALLED" "tmux has-session -t =inner
tmux new-session -d -s inner -c $WORK/inner
tmux switch-client -t =inner"
}

test_inside_tmux_switches_to_an_existing_session() {
  local -x TMUX=/nowhere,1,0
  run_in inner
  assert_equals "$CALLED" "tmux has-session -t =inner
tmux switch-client -t =inner"
}

# Wait up to 5 seconds until the client of the inner server is in session $1.
wait_for_client() {
  local tries
  for tries in {1..100}; do
    CLIENT="$(inner list-clients -F '#{client_session}' 2>/dev/null)"
    [[ "$CLIENT" == "$1" ]] && return 0
    sleep 0.05
  done
  return 0
}

# A pane of the outer server is the terminal in which a client of the inner server
# runs. The sandbox stops its servers in the order of their socket names, and "client"
# comes before "default": without the inner server, a client that has only just been
# started would start another one.
test_the_client_lands_in_the_exact_session() {
  if ! command -v tmux >/dev/null; then
    skip "tmux is not installed"
    return
  fi
  new_tmux_sandbox
  local -x SHELL=/bin/sh TERM="${TERM:-xterm}"
  [[ "$TERM" == dumb ]] && TERM=xterm
  outer() { tmux -S "${TMUX_SOCKET:h}/client" -f /dev/null "$@"; }
  inner() { TMUX_TMPDIR="$TMUX_SANDBOX" sandbox_tmux "$@"; }
  # For the panes with tmux-auto: the sandbox must outlive whatever looks for a server in it.
  local keep_sandbox="exec 9>'$TMUX_SANDBOX/alive'"

  mkdir -p "$WORK/foo" "$WORK/bar"
  # Names that a prefix match would accept for foo and bar.
  inner new-session -d -s foobar
  inner new-session -d -s barbell
  outer new-session -d -c "$WORK/foo" \
    "$keep_sandbox; env -u TMUX -u TMUX_PANE TMUX_TMPDIR='$TMUX_SANDBOX' '$SCRIPT_PATH'"
  wait_for_client foo
  assert_equals "$CLIENT" foo "from a plain terminal"

  inner new-window -t "=foo:" -c "$WORK/bar" \
    "$keep_sandbox; '$SCRIPT_PATH' 2>'$WORK/inside.err'"
  wait_for_client bar
  assert_equals "$CLIENT" bar "from inside tmux: $(cat "$WORK/inside.err" 2>/dev/null)"
  assert_equals "$(inner display-message -p -t "=bar:" '#{pane_current_path}')" "$WORK/bar"
  stop_tmux_sandbox
}

trap stop_tmux_sandbox EXIT
describe "tmux-auto"
run_test_functions
rm -rf "$WORK"
run_tests
