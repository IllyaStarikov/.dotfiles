#!/usr/bin/env zsh
# Drives the interactive theme picker in a pane of a private tmux server.
#
# tmux keeps the colors a program sets with plain OSC sequences as overrides of
# that pane, on top of the colors of the terminal. The picker's preview relies
# on that, but an override that outlives the picker would hide every later theme
# switch in that pane. The pane is asked for its overrides with OSC queries.

export TEST_DIR="${TEST_DIR:-${0:A:h}/..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Theme picker inside tmux"

for tool in tmux fzf jq; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    skip "$tool is not installed"
    exit 77
  fi
done

sandbox_theme
unset THEME_TTY # the picker has to reach its own pane
readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"
readonly WORK="$(mktemp -d "$TEST_TMP_DIR/theme_picker.XXXXXX")"
# tmux socket paths are limited to ~104 bytes, so keep this one short.
export TMUX_TMPDIR="$(mktemp -d /tmp/theme-pick.XXXXXX)"

stop_server() {
  # Name the socket: tmux falls back to /tmp, the live server, once TMUX_TMPDIR is gone.
  tmux -S "$TMUX_TMPDIR/tmux-$UID/default" kill-server 2>/dev/null
  rm -rf "$TMUX_TMPDIR" "$WORK"
}
trap stop_server EXIT
# A signal ends the shell without running the EXIT trap unless it is trapped.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# No kitty is running as far as the switcher can tell.
mkdir "$WORK/bin"
print -r -- $'#!/bin/sh\nexit 1' >"$WORK/bin/pgrep"
chmod +x "$WORK/bin/pgrep"

# Runs in the pane. Writes the replies to the color queries into $1. Every
# terminal answers the final device attributes request, so there is always
# something to read until, whether or not the colors were answered.
cat >"$WORK/query" <<'QUERY'
#!/usr/bin/env zsh
saved="$(stty -g </dev/tty)"
stty raw -echo </dev/tty
printf '\e]4;1;?\a\e]4;4;?\a\e]12;?\a\e[c' >/dev/tty
reply=""
while IFS= read -r -t 5 -k 1 key </dev/tty; do
  reply+="$key"
  [[ "$key" == c && "$reply" == *$'\e[?'* ]] && break
done
stty "$saved" </dev/tty
print -r -- "${(V)reply}" >"$1.tmp"
mv "$1.tmp" "$1"
QUERY

# Wait up to 15 seconds until a command succeeds.
wait_until() {
  local -i tries=0
  until "$@" >/dev/null 2>&1; do
    (( ++tries > 150 )) && return 1
    sleep 0.1
  done
}

start_pane() {
  tmux -S "$TMUX_TMPDIR/tmux-$UID/default" kill-server 2>/dev/null
  rm -f "$WORK"/{reply,picked}
  tmux -f /dev/null new-session -d -s picker -x 120 -y 40 \
    "env PATH=${(q)WORK}/bin:${(q)PATH} SHELL=${(q)commands[zsh]} PS1='ready> ' zsh -f"
  tmux set-option -g allow-passthrough on
  wait_until pane_shows "ready>" || fail "The shell in the pane did not start"
  INITIAL_STATUS_STYLE="$(tmux show-options -gv status-style)"
}

pane_shows() {
  [[ "$(tmux capture-pane -p -t picker)" == *"$1"* ]]
}

run_in_pane() {
  tmux send-keys -t picker "$1" Enter
}

# Open the picker, wait for its first live preview, and press a key.
pick_with_key() {
  run_in_pane "zsh ${(q)SWITCHER} --pick; echo done >${(q)WORK}/picked"
  # The preview colors the pane first and the tmux status line afterwards.
  wait_until preview_applied || fail "The picker did not preview a theme"
  tmux send-keys -t picker "$1"
  wait_until test -f "$WORK/picked" || fail "The picker did not end"
}

preview_applied() {
  [[ "$(tmux show-options -gv status-style)" != "$INITIAL_STATUS_STYLE" ]]
}

# Run a command in the pane and wait until it has ended.
finish_in_pane() {
  rm -f "$WORK/finished"
  run_in_pane "$1; echo done >${(q)WORK}/finished"
  wait_until test -f "$WORK/finished" || fail "Did not finish: $1"
}

# Set REPLY to the answers about colors 1 and 4 and the cursor. A color without
# an override is not answered. Foreground and background are left out: the tmux
# theme sets them in window-style, and tmux answers with those.
query_pane() {
  rm -f "$WORK/reply"
  finish_in_pane "zsh ${(q)WORK}/query ${(q)WORK}/reply"
  REPLY="$(<"$WORK/reply")"
  assert_contains "$REPLY" '^[[?' "The pane did not answer"
}

assert_no_overrides() {
  query_pane
  assert_not_contains "$REPLY" "rgb:" "$1"
}

test_selected_theme_leaves_no_override() {
  start_pane
  pick_with_key Enter
  assert_contains "$(<"$XDG_CONFIG_HOME/theme/current-theme.sh")" "MACOS_THEME=" \
    "Enter should switch the theme"
  assert_no_overrides "The picked theme is stuck on the pane"
}

test_cancelled_picker_leaves_no_override() {
  start_pane
  finish_in_pane "zsh ${(q)SWITCHER} tokyonight_day"
  INITIAL_STATUS_STYLE="$(tmux show-options -gv status-style)"
  pick_with_key Escape
  assert_contains "$(<"$XDG_CONFIG_HOME/theme/current-theme.sh")" "tokyonight_day" \
    "Escape should keep the theme"
  assert_equals "$(tmux show-options -gv status-style)" "$INITIAL_STATUS_STYLE" \
    "Escape should restore the status line"
  assert_no_overrides "The previewed theme is stuck on the pane"
}

# A picker that was killed, or any other program, can leave colors behind.
test_switch_replaces_colors_already_set_on_the_pane() {
  local arguments
  for arguments in tokyonight_day "--local --terminal tokyonight_day"; do
    start_pane
    finish_in_pane "printf '\\e]4;1;rgb:12/34/56\\a\\e]12;rgb:12/34/56\\a'"
    query_pane
    assert_contains "$REPLY" "4;1;rgb:1212/3434/5656" "The query should see an override"
    finish_in_pane "zsh ${(q)SWITCHER} $arguments"
    assert_no_overrides "'theme $arguments' does not show in this pane"
  done
}

run_test_functions
run_tests
