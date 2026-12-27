#!/usr/bin/env zsh
# What the generated tmux themes do in a running tmux server: the styles they set, the
# option they must leave alone, and how a message looks on the screen of a client.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"

describe "Theme in tmux"

for tool in jq tmux; do
  command -v "$tool" >/dev/null 2>&1 || skip_file "$tool is not installed"
done

setup_test
new_tmux_sandbox
trap stop_tmux_sandbox EXIT
export HOME="$TEST_TMP_DIR/home"
mkdir -p "$HOME"
unset TMUX TMUX_PANE

typeset -A color # name in colors.json -> #rrggbb

# Start a server with tmux's own defaults for the calling test, with a window that waits.
start_server() {
  TMUX_SOCKET="$TMUX_SANDBOX/tmux-$UID/$1"
  sandbox_tmux -u -f /dev/null new-session -d -s "$1" -n window -x 80 -y 12 cat \
    || fail "tmux did not start"
}

# Load a theme, given as family/variant, into that server and its palette into color.
load_theme() {
  local output
  color=("${(@f)"$(jq -r 'del(.name) | to_entries[] | .key, (.value | ascii_downcase)' \
    "$DOTFILES_DIR/src/theme/$1/colors.json")"}")
  output="$(sandbox_tmux source-file "$DOTFILES_DIR/src/theme/$1/tmux.conf" 2>&1)" \
    || fail "$1 does not load"
  assert_empty "$output" "$1 prints something"
}

# Assert that a window option has a value.
assert_window_option() {
  assert_equals "$(sandbox_tmux show-options -gwv "$1" 2>&1)" "$2" "$1"
}

# tmux underlines the current window unless the theme says otherwise.
test_current_window_has_the_style_of_the_theme() {
  local theme
  start_server current
  for theme in tokyonight/storm catppuccin/latte; do
    load_theme "$theme"
    assert_window_option window-status-current-style "fg=$color[accent],bg=$color[bg],bold"
  done
}

test_menus_and_popups_have_the_colors_of_the_theme() {
  local theme
  start_server menus
  sandbox_tmux show-options -gwv menu-style >/dev/null 2>&1 \
    || { skip "this tmux has no styles for menus"; return; }
  for theme in tokyonight/storm catppuccin/latte; do
    load_theme "$theme"
    assert_window_option menu-style "fg=$color[fg],bg=$color[surface]"
    assert_window_option menu-selected-style "fg=$color[bg],bg=$color[accent]"
    assert_window_option menu-border-style "fg=$color[blue],bg=$color[surface]"
    assert_window_option popup-style "fg=$color[fg],bg=$color[surface]"
    assert_window_option popup-border-style "fg=$color[blue],bg=$color[surface]"
  done
}

# tmux.conf sets @dotfiles to $DOTFILES, and the status bar runs scripts from there.
test_dotfiles_path_is_kept() {
  start_server path
  load_theme tokyonight/storm
  assert_equals "$(sandbox_tmux show-options -gv @dotfiles)" "$HOME/.dotfiles" "Default"
  sandbox_tmux set-option -g @dotfiles /elsewhere/dotfiles
  load_theme catppuccin/latte
  assert_equals "$(sandbox_tmux show-options -gv @dotfiles)" /elsewhere/dotfiles
}

# Print the first line of the client's screen that contains a text, once there is one.
wait_for_line() {
  local line
  local -F deadline=$((EPOCHREALTIME + 15))
  while (( EPOCHREALTIME < deadline )); do
    line="$(tmux -S "$1" capture-pane -p | grep -m 1 -F -- "$2")" \
      && { print -r -- "$line"; return; }
    sleep 0.05
  done
  return 1
}

# tmux draws a message on top of the status bar and leaves the rest of that visible, unless
# the style fills the line. The client runs in a window of a second server, which can tell
# what is on its screen.
test_message_replaces_the_status_bar() {
  local screen inner client line
  start_server message
  load_theme tokyonight/storm
  inner="$TMUX_SOCKET"
  screen="${inner:h}/screen"
  tmux -S "$screen" -u -f /dev/null new-session -d -x 80 -y 12 \
    "exec 9>${(q)TMUX_SANDBOX}/alive; exec tmux -S ${(q)inner} -u attach" \
    || { fail "tmux did not start"; return; }
  wait_for_line "$screen" " 0 window" >/dev/null || {
    fail "The status bar did not show: $(tmux -S "$screen" capture-pane -p 2>&1)"
    return
  }
  client="$(sandbox_tmux list-clients -F '#{client_name}')"
  sandbox_tmux display-message -c "$client" -d 60000 "hello from tmux"
  line="$(wait_for_line "$screen" "hello from tmux")" || fail "The message did not show"
  assert_equals "${line%%[[:space:]]#}" "hello from tmux" "The line of the message"
}

setopt extendedglob
zmodload zsh/datetime
run_test_functions
stop_tmux_sandbox
cleanup_test
run_tests
