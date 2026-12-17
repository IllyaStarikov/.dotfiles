#!/usr/bin/env zsh
# Running the test suite must not change the theme of the terminal it runs in.
#
# Each suite that executes the theme switcher is run inside a disposable "live"
# setup: its own HOME, tmux server and pseudo-terminal. Afterwards that setup
# must be exactly as it was.

export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"

source "$TEST_DIR/lib/test_helpers.zsh"
zmodload zsh/zpty

describe "Theme isolation: tests leave the live theme alone"

setup_test

readonly LIVE_HOME="$TEST_TMP_DIR/live"
# tmux socket paths are limited to ~104 bytes, so keep this one short.
readonly LIVE_TMUX_DIR="$(mktemp -d /tmp/theme-iso.XXXXXX)"
LIVE_TMUX=""

live_tmux() {
  env -u TMUX TMUX_TMPDIR="$LIVE_TMUX_DIR" tmux "$@"
}

cleanup_live() {
  [[ -n "$LIVE_TMUX" ]] && live_tmux kill-server 2>/dev/null
  rm -rf "$LIVE_TMUX_DIR"
  # A new EXIT trap replaces the runner's, so keep its failure escalation.
  [[ ${FAILED:-0} -gt 0 ]] && exit 1
}
trap cleanup_live EXIT

# Start from a clean live setup, so one leaking suite cannot hide another.
reset_live() {
  local file
  rm -rf "$LIVE_HOME"
  mkdir -p "$LIVE_HOME/.config"/{alacritty,kitty,theme,tmux,wezterm}
  for file in alacritty/theme.toml kitty/theme.conf theme/current-theme.sh \
    tmux/theme.conf wezterm/theme.lua wezterm/current-theme starship.toml; do
    echo "# the user's theme" >"$LIVE_HOME/.config/$file"
  done

  command -v tmux >/dev/null 2>&1 || return 0
  [[ -n "$LIVE_TMUX" ]] && live_tmux kill-server 2>/dev/null
  LIVE_TMUX=""
  if live_tmux -f /dev/null new-session -d -s live 2>/dev/null; then
    LIVE_TMUX="$(live_tmux display-message -p -t live '#{socket_path},#{pid},0')"
  fi
}

# Print everything about the live setup that a theme switch would change.
live_state() {
  (cd "$LIVE_HOME/.config" && find . -type f -exec cksum {} + | sort -k3)
  [[ -n "$LIVE_TMUX" ]] && live_tmux show-options -g && live_tmux show-options -t live
  return 0
}

# Run a test file on a pseudo-terminal, as if started from the live setup.
# Sets REPLY to everything written to that terminal.
run_in_live_terminal() {
  local file="$1" chunk tmp="$TEST_TMP_DIR/child"
  mkdir -p "$tmp"
  REPLY=""
  zpty child "env -u XDG_CONFIG_HOME -u XDG_CACHE_HOME HOME=${(q)LIVE_HOME} \
    TMUX=${(q)LIVE_TMUX} TMUX_TMPDIR=${(q)LIVE_TMUX_DIR} TEST_TMP_DIR=${(q)tmp} \
    TEST_DIR=${(q)TEST_DIR:A} DOTFILES_DIR=${(q)DOTFILES_DIR:A} \
    zsh ${(q)file} </dev/null"
  while zpty -r child chunk; do REPLY+="$chunk"; done
  zpty -d child
  rm -rf "$tmp"
}

for suite in unit/config/theme_test unit/setup/theme_switcher_test \
  unit/scripts/comprehensive_scripts_test integration/theme_switching_test; do
  reset_live
  before="$(live_state)"
  run_in_live_terminal "$TEST_DIR/$suite.zsh"
  after="$(live_state)"

  test_case "$suite runs"
  if [[ "$REPLY" == *PASSED* ]]; then
    pass
  else
    fail "No test ran: ${REPLY[1,300]}"
  fi

  test_case "$suite leaves config files and tmux alone"
  if [[ "$before" == "$after" ]]; then
    pass
  else
    fail "Live setup changed:"
    diff <(print -r -- "$before") <(print -r -- "$after") | head -12
  fi

  # Colour changes are OSC sequences (ESC ]), the test output itself has none.
  test_case "$suite sends no colour changes to the terminal"
  if [[ "$REPLY" == *$'\e]'* ]]; then
    fail "Theme colours were sent to the terminal"
  else
    pass
  fi
done
