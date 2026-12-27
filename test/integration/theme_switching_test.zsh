#!/usr/bin/env zsh
# Integration tests for theme switching: what a switch does to the config
# directory as a whole and to a running tmux server.

export TEST_DIR="${TEST_DIR:-${0:A:h}/..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Theme switching integration tests"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq is not installed"
  exit 77
fi

setup_test
sandbox_theme

readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"

# No kitty is running as far as the switcher can tell.
mkdir -p "$TEST_TMP_DIR/stubs"
print -r -- $'#!/bin/sh\nexit 1' >"$TEST_TMP_DIR/stubs/pgrep"
chmod +x "$TEST_TMP_DIR/stubs/pgrep"
path=("$TEST_TMP_DIR/stubs" $path)

# tmux socket paths are limited to ~104 bytes, so keep this one short.
readonly SERVER_DIR="$(mktemp -d /tmp/theme-sw.XXXXXX)"

stop_server() {
  # Name the socket: tmux falls back to /tmp, the live server, once TMUX_TMPDIR is gone.
  tmux -S "$SERVER_DIR/tmux-$UID/default" kill-server 2>/dev/null
  rm -rf "$SERVER_DIR"
}
trap stop_server EXIT
# A signal ends the shell without running the EXIT trap unless it is trapped.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Run the switcher. Sets REPLY to its output and STATUS to its exit code.
switch_theme() {
  STATUS=0
  REPLY="$("$SWITCHER" "$@" 2>&1 </dev/null)" || STATUS=$?
}

config_state() {
  find "$XDG_CONFIG_HOME" -type f -exec cksum {} + | sort -k3
}

test_running_tmux_server_is_reloaded() {
  command -v tmux >/dev/null 2>&1 || { skip "tmux is not installed"; return; }
  local -x TMUX_TMPDIR="$SERVER_DIR"
  local theme background
  tmux -f /dev/null new-session -d -s theme || { fail "tmux did not start"; return; }
  for theme in tokyonight_storm catppuccin_latte; do
    switch_theme "$theme"
    assert_equals "$STATUS" 0 "$REPLY"
    background="$(jq -r '.bg | ascii_downcase' \
      "$DOTFILES_DIR/src/theme/${theme%%_*}/${theme#*_}/colors.json")"
    assert_contains "$(tmux show-options -gv window-style)" "bg=$background" "$theme"
  done
}

test_repeated_switch_changes_nothing() {
  switch_theme tokyonight_storm
  assert_equals "$STATUS" 0 "$REPLY"
  local before="$(config_state)"
  switch_theme tokyonight_storm
  assert_equals "$STATUS" 0 "$REPLY"
  assert_equals "$(config_state)" "$before" "The second switch wrote something else"
}

test_switching_back_restores_every_file() {
  switch_theme tokyonight_storm
  local before="$(config_state)"
  switch_theme tokyonight_day
  assert_not_equals "$(config_state)" "$before" "The switch did nothing"
  switch_theme tokyonight_storm
  assert_equals "$(config_state)" "$before" "Files are left over from the other theme"
}

test_no_temporary_files_are_left() {
  switch_theme tokyonight_moon
  assert_equals "$STATUS" 0 "$REPLY"
  assert_empty "$(find "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" \
    \( -name '*.tmp.*' -o -name '*.lock' -o -name 'backup.*' \))"
}

test_failed_switch_keeps_the_previous_theme() {
  switch_theme tokyonight_storm
  local before="$(config_state)"
  # A copy that fails for one app must undo the others as well.
  print -r -- '#!/bin/sh
case "$1" in */nord/default/kitty.conf) exit 1 ;; esac
exec /bin/cp "$@"' >"$TEST_TMP_DIR/stubs/cp"
  chmod +x "$TEST_TMP_DIR/stubs/cp"
  switch_theme nord_default
  rm "$TEST_TMP_DIR/stubs/cp"
  assert_failure "$STATUS" "The failure was not reported"
  assert_equals "$(config_state)" "$before" "The configs are from two themes"
}

run_test_functions
cleanup_test
run_tests
