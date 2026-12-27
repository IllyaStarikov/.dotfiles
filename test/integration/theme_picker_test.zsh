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
source "$TEST_DIR/lib/tmux_sandbox.zsh"

describe "Theme picker inside tmux"

for tool in tmux fzf jq; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    skip "$tool is not installed"
    exit 77
  fi
done

new_tmux_sandbox
trap stop_tmux_sandbox EXIT
sandbox_theme
unset THEME_TTY # the picker has to reach its own pane
readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"
WORK="$(mktemp -d "$TEST_TMP_DIR/theme_picker.XXXXXX")" || exit 1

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

# Start a new server with a shell in its only pane.
start_pane() {
  sandbox_tmux kill-server 2>/dev/null
  rm -f "$WORK"/{reply,picked}
  sandbox_tmux -f /dev/null new-session -d -s picker -x 120 -y 40 \
    "exec 9>${(q)TMUX_SANDBOX}/alive
    exec env PATH=${(q)PATH} SHELL=${(q)commands[zsh]} PS1='ready> ' zsh -f"
  sandbox_tmux set-option -g allow-passthrough on
  wait_until pane_shows "ready>" || fail "The shell in the pane did not start"
}

# Start a pane in which a theme is in use, for the picker to go back to.
start_pane_with_theme() {
  start_pane
  finish_in_pane "zsh ${(q)SWITCHER} tokyonight_day"
  INITIAL_STATUS_STYLE="$(sandbox_tmux show-options -gv status-style)"
}

pane_shows() {
  [[ "$(sandbox_tmux capture-pane -p -t picker)" == *"$1"* ]]
}

run_in_pane() {
  sandbox_tmux send-keys -t picker "$1" Enter
}

# Open the picker, wait for its first live preview, and press a key. The rest of the arguments
# is a command that succeeds once the preview is there.
# Usage: pick_with_key <key> <command> [arguments...]
pick_with_key() {
  run_in_pane "zsh ${(q)SWITCHER} --pick; echo done >${(q)WORK}/picked"
  wait_until "${@[2,-1]}" || fail "The picker did not preview a theme"
  sandbox_tmux send-keys -t picker "$1"
  wait_until test -f "$WORK/picked" || fail "The picker did not end"
}

# The preview colors the pane first and the tmux status line afterwards.
status_line_changed() {
  [[ "$(sandbox_tmux show-options -gv status-style)" != "$INITIAL_STATUS_STYLE" ]]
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

# Set reply to every option that a theme could change for the whole server.
read_tmux_options() {
  reply=("${(@f)$(sandbox_tmux show-options -g; sandbox_tmux show-options -gw)}")
}

test_selected_theme_leaves_no_override() {
  start_pane_with_theme
  pick_with_key Enter status_line_changed
  local saved="$(<"$XDG_CONFIG_HOME/theme/current-theme.sh")"
  assert_contains "$saved" "MACOS_THEME="
  assert_not_contains "$saved" "tokyonight_day" "Enter should switch the theme"
  assert_no_overrides "The picked theme is stuck on the pane"
}

test_cancelled_picker_leaves_no_override() {
  start_pane_with_theme
  pick_with_key Escape status_line_changed
  pane_shows "Cancelled - restored previous theme" || fail "Escape should say what it did"
  assert_contains "$(<"$XDG_CONFIG_HOME/theme/current-theme.sh")" "tokyonight_day" \
    "Escape should keep the theme"
  assert_equals "$(sandbox_tmux show-options -gv status-style)" "$INITIAL_STATUS_STYLE" \
    "Escape should restore the status line"
  assert_no_overrides "The previewed theme is stuck on the pane"
}

# Nothing can undo a theme of the whole server when there is none to load in its place: not
# before the first switch, and not after the theme in use was removed.
test_cancelled_picker_without_a_theme_leaves_tmux_alone() {
  local saved state_file="$XDG_CONFIG_HOME/theme/current-theme.sh"
  local -a before changed reply
  for saved in "" 'export MACOS_THEME="nord_removed"'; do
    start_pane
    mkdir -p "${state_file:h}"
    rm -f "$state_file"
    [[ -z "$saved" ]] || print -r -- "$saved" >"$state_file"
    read_tmux_options
    before=("${reply[@]}")
    assert_greater_than "${#before}" 50 "Options of the server"
    pick_with_key Escape pane_shows "Normal colors"
    wait_until pane_shows "Cancelled" || fail "Escape should say what it did"
    ! pane_shows "restored" || fail "Saved '$saved': there is no theme that it could restore"
    read_tmux_options
    changed=("${(@)reply:|before}")
    assert_empty "${(F)changed}" "Saved '$saved': the previewed theme is still in tmux"
    assert_no_overrides "Saved '$saved': the previewed theme is stuck on the pane"
  done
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
stop_tmux_sandbox
rm -rf "$WORK"
run_tests
