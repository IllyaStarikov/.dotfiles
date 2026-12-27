#!/usr/bin/env zsh
# Functional tests for src/tmux.conf: a client attached to a private tmux server types
# and clicks, and the tests look at what tmux did.

TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"

if ! command -v tmux >/dev/null 2>&1; then
  skip "tmux is not installed"
  exit 77
fi
zmodload zsh/zpty zsh/datetime

new_tmux_sandbox
trap stop_tmux_sandbox EXIT
unset TMUX TMUX_PANE EDITOR VISUAL TERMINFO

COPIED="$TMUX_SANDBOX/copied"     # what the clipboard command received
RECEIVED="$TMUX_SANDBOX/received" # what the program in the pane received
CLIENT_OUTPUT=""                  # what the outer terminal received
CLIENT_TERM=xterm-256color        # what the outer terminal calls itself

tm() {
  HOME="$TMUX_SANDBOX" XDG_CONFIG_HOME="$TMUX_SANDBOX/.config" TMUX_TMPDIR="$TMUX_SANDBOX" \
    SHELL=/bin/sh PATH="$TMUX_SANDBOX/bin:$PATH" TERM="$CLIENT_TERM" sandbox_tmux -u "$@"
}

# Wait until a command succeeds, while reading what tmux draws on the client. The limit is for a
# busy machine, where one look at tmux can take more than a second.
# Usage: wait_until <command> [argument...]
wait_until() {
  local chunk
  local -F deadline=$((EPOCHREALTIME + 20))
  while true; do
    while zpty -rt client chunk 2>/dev/null; do CLIENT_OUTPUT+="$chunk"; done
    "$@" && return 0
    (( EPOCHREALTIME < deadline )) || return 1
    sleep 0.02
  done
}

type_keys() { zpty -wn client "$1"; }

# Click the first line of the screen in column 8, as a terminal reports it. tmux counts clicks
# that are less than 300 ms apart, which only one write ensures on a busy machine.
click() {
  local i clicks=""
  for i in {1..$1}; do clicks+=$'\e[<0;8;1M\e[<0;8;1m'; done
  type_keys "$clicks"
}

client_attached() { [[ -n "$(tm list-clients 2>/dev/null)" ]]; }
pane_shows() { [[ "$(tm capture-pane -p)" == *"$1"* ]]; }
pane_count_is() { [[ "$(tm list-panes | wc -l)" -eq "$1" ]]; }
format_is() { [[ "$(tm display -p "$1")" == "$2" ]]; }
received() { [[ -f "$RECEIVED" && "$(<"$RECEIVED")" == *"$1"* ]]; }
copied() { [[ -f "$COPIED" && "$(<"$COPIED")" == "$1" ]]; }
client_got() { [[ "$CLIENT_OUTPUT" == *"$1"* ]]; }

# Start a server with the repo's config and attach a client. The program in the pane is
# started after the config is loaded, as it is in a real session.
# Usage: start_tmux <shell command for the pane>
start_tmux() {
  rm -f "$COPIED" "$RECEIVED"
  CLIENT_OUTPUT=""
  tm -f /dev/null new-session -d -s keeper cat
  tm source-file "$DOTFILES_DIR/src/tmux.conf" || return 1
  tm set -g status off \; set -g default-command cat # no status scripts, no shell startup
  # The tests type without a pause. Before 3.7, tmux takes that for a paste and leaves out the
  # key bindings; later versions do so only when the terminal has no bracketed paste.
  tm set -g assume-paste-time 0
  tm new-session -d -s main "$1; exec cat"
  zpty -b client tm attach -t main
  wait_until client_attached || fail "no client attached to tmux"
}

stop_tmux() {
  tm kill-server 2>/dev/null
  zpty -d client 2>/dev/null
  return 0
}

test_prefix_keys_split_and_select_panes() {
  start_tmux true
  type_keys $'\x01|'
  wait_until pane_count_is 2 || fail "prefix | did not split the window"
  assert_equals "$(tm display -p '#{pane_at_left}#{pane_at_right}')" 01 \
    "prefix | should put the new pane on the right"
  type_keys $'\x01h'
  wait_until format_is '#{pane_at_left}' 1 || fail "prefix h did not select the left pane"
  type_keys $'\x01-'
  wait_until pane_count_is 3 || fail "prefix - did not split the pane"
  assert_equals "$(tm display -p '#{pane_at_top}#{pane_at_bottom}')" 01 \
    "prefix - should put the new pane below"
  stop_tmux
}

test_vi_keys_copy_to_the_clipboard() {
  start_tmux "echo 'alpha beta gamma'"
  wait_until pane_shows gamma || fail "the pane did not show its text"
  type_keys $'\x01['
  wait_until format_is '#{pane_in_mode}' 1 || fail "prefix [ did not start copy mode"
  type_keys 'gg0wvey'
  wait_until copied beta || fail "v and y did not copy the word to the clipboard"
  stop_tmux
}

# OSC 52 is the only copy that reaches the local clipboard over SSH.
test_double_click_copies_a_word_and_emits_osc52() {
  start_tmux "echo 'alpha beta gamma'"
  wait_until pane_shows gamma || fail "the pane did not show its text"
  click 2
  wait_until copied beta || fail "a double-click did not copy the word"
  wait_until client_got $'\e]52;;YmV0YQ==' \
    || fail "a double-click did not send the word to the terminal as OSC 52"
  stop_tmux
}

test_clicks_in_a_mouse_program_do_not_copy() {
  start_tmux "stty raw -echo; printf '\033[?1000h\033[?1006hready'; exec cat >'$RECEIVED'"
  wait_until pane_shows ready || fail "the pane did not show its text"
  assert_equals "$(tm display -p '#{mouse_any_flag}')" 1 "the program should own the mouse"
  # A third click is handled at once. A second one waits to see whether a third follows.
  click 3
  type_keys done # handled after the clicks, so the clicks are finished when it arrives
  wait_until received done || fail "the program did not receive the keys"
  assert_contains "$(<"$RECEIVED")" $'\e[<0;8;1M' "the program should receive the clicks"
  assert_empty "$(tm list-buffers)" "tmux should not copy"
  stop_tmux
}

# kitty shows hyperlinks, but its terminfo entry does not say so. tmux goes by the name of the
# terminal, so another entry under that name stands in where kitty is not installed.
test_hyperlinks_reach_kitty() {
  if ! command -v infocmp >/dev/null 2>&1 || ! command -v tic >/dev/null 2>&1; then
    skip "infocmp and tic are not installed"
    return
  fi
  infocmp -x xterm-256color | sed 's/^xterm-256color|/xterm-kitty|/' >"$TMUX_SANDBOX/kitty.ti"
  tic -x -o "$TMUX_SANDBOX/.terminfo" "$TMUX_SANDBOX/kitty.ti" || fail "tic failed"
  local CLIENT_TERM=xterm-kitty
  start_tmux "printf '\033]8;;https://example.com\033\\\\linked\033]8;;\033\\\\'"
  wait_until pane_shows linked || fail "the pane did not show its text"
  wait_until client_got ';https://example.com' || fail "kitty did not get the link"
  stop_tmux
}

# A program that asks for extended keys can tell Shift+Enter from Enter.
test_program_receives_extended_keys_it_asked_for() {
  start_tmux "stty raw -echo; printf '\033[>4;2mready'; exec cat >'$RECEIVED'"
  wait_until pane_shows ready || fail "the pane did not show its text"
  type_keys $'\e[27;2;13~done'
  wait_until received done || fail "the program did not receive the keys"
  assert_equals "$(<"$RECEIVED")" $'\e[13;2udone'
  stop_tmux
}

test_other_programs_receive_plain_keys() {
  start_tmux "stty raw -echo; printf ready; exec cat >'$RECEIVED'"
  wait_until pane_shows ready || fail "the pane did not show its text"
  type_keys $'\e[27;2;13~done'
  wait_until received done || fail "the program did not receive the keys"
  assert_equals "$(<"$RECEIVED")" $'\rdone'
  stop_tmux
}

# A terminal in extended mode reports the prefix as an extended key.
test_prefix_works_as_an_extended_key() {
  start_tmux true
  type_keys $'\e[27;5;97~|'
  wait_until pane_count_is 2 || fail "an extended Ctrl+A did not act as the prefix"
  stop_tmux
}

# Stand-ins for the clipboard commands of both platforms.
mkdir "$TMUX_SANDBOX/bin"
for name in pbcopy xclip xsel wl-copy; do
  print -l '#!/bin/sh' "cat >'$COPIED'" >"$TMUX_SANDBOX/bin/$name"
  chmod +x "$TMUX_SANDBOX/bin/$name"
done

run_test_functions
stop_tmux_sandbox
run_tests
