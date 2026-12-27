#!/usr/bin/env zsh
# Integration tests for theme switching: what a switch does to the config
# directory as a whole and to a running tmux server.

export TEST_DIR="${TEST_DIR:-${0:A:h}/..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"

describe "Theme switching integration tests"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq is not installed"
  exit 77
fi

setup_test
new_tmux_sandbox
trap stop_tmux_sandbox EXIT
sandbox_theme

readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"

# No kitty is running as far as the switcher can tell.
mkdir -p "$TEST_TMP_DIR/stubs"
print -r -- $'#!/bin/sh\nexit 1' >"$TEST_TMP_DIR/stubs/pgrep"
chmod +x "$TEST_TMP_DIR/stubs/pgrep"
path=("$TEST_TMP_DIR/stubs" $path)

# Run the switcher. Sets REPLY to its output and STATUS to its exit code.
switch_theme() {
  STATUS=0
  REPLY="$("$SWITCHER" "$@" 2>&1 </dev/null)" || STATUS=$?
}

# Print a checksum and the path of every config file.
config_state() {
  (cd "$XDG_CONFIG_HOME" && find . -type f -exec cksum {} + | sort -k3)
}

test_running_tmux_server_is_reloaded() {
  command -v tmux >/dev/null 2>&1 || { skip "tmux is not installed"; return; }
  local -x TMUX_TMPDIR="$TMUX_SANDBOX" # where the switcher finds a running server
  local theme background
  sandbox_tmux -f /dev/null new-session -d -s theme || { fail "tmux did not start"; return; }
  for theme in tokyonight_storm catppuccin_latte; do
    switch_theme "$theme"
    assert_equals "$STATUS" 0 "$REPLY"
    background="$(jq -r '.bg | ascii_downcase' \
      "$DOTFILES_DIR/src/theme/${theme%%_*}/${theme#*_}/colors.json")"
    assert_contains "$(sandbox_tmux show-options -gv window-style)" "bg=$background" "$theme"
  done
}

# --local --tmux is for one session: the options of the server, which the other sessions use,
# stay as they are. So does the path that tmux.conf has set for the scripts of the status bar.
test_local_tmux_theme_changes_one_session() {
  command -v tmux >/dev/null 2>&1 || { skip "tmux is not installed"; return; }
  local -x TMUX_TMPDIR="$TMUX_SANDBOX"
  local dark="$DOTFILES_DIR/src/theme/github/dark/colors.json" before style
  sandbox_tmux -f /dev/null new-session -d -s local || { fail "tmux did not start"; return; }
  sandbox_tmux source-file "$DOTFILES_DIR/src/theme/catppuccin/latte/tmux.conf"
  sandbox_tmux set-option -g @dotfiles /elsewhere/dotfiles
  before="$(sandbox_tmux show-options -g; sandbox_tmux show-options -gw)"
  local -x TMUX="$(sandbox_tmux display-message -p -t local \
    '#{socket_path},#{pid},#{s/.//:session_id}')"
  switch_theme --local --tmux github_dark
  assert_equals "$STATUS" 0 "$REPLY"
  assert_empty "$(diff <(print -r -- "$before") \
    <(sandbox_tmux show-options -g; sandbox_tmux show-options -gw))" "Options of the server"
  style="bg=$(jq -r '.bg | ascii_downcase' "$dark")"
  assert_contains "$(sandbox_tmux show-options -t local -v status-style)" "$style" "Session"
  assert_contains "$(sandbox_tmux show-options -t local -wv window-status-current-style)" \
    "$style" "Window"
  assert_equals "$(sandbox_tmux display-message -p -t local '#{@dotfiles}')" /elsewhere/dotfiles
}

# Every file that a switch writes, and all of them have to differ between themes.
test_switch_replaces_every_file() {
  switch_theme tokyonight_storm
  assert_equals "$STATUS" 0 "$REPLY"
  local before="$(config_state)"
  switch_theme catppuccin_latte
  assert_equals "$STATUS" 0 "$REPLY"
  assert_equals "$(config_state | awk '{ print $3 }')" "./alacritty/theme.toml
./kitty/theme.conf
./starship.toml
./theme/current-theme.sh
./tmux/theme.conf
./wezterm/theme.lua" "Files written"
  assert_empty "$(comm -12 <(print -r -- "$before" | sort) <(config_state | sort))" \
    "Files still from the previous theme"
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
  # One from a switch that was killed
  mkdir -p "$XDG_CONFIG_HOME/kitty"
  echo "foreground" >"$XDG_CONFIG_HOME/kitty/theme.conf.tmp"
  switch_theme tokyonight_moon
  assert_equals "$STATUS" 0 "$REPLY"
  assert_empty "$(find "$XDG_CONFIG_HOME" -name '*.tmp*')"
  assert_equals "$(ls -A "$XDG_CACHE_HOME/theme")" $'theme-switch.lock\ntheme-switch.log'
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
stop_tmux_sandbox
cleanup_test
run_tests
