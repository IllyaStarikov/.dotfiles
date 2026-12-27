#!/usr/bin/env zsh
# Running the test suite must not change the theme of the terminal it runs in.
#
# Each suite that executes the theme switcher is run inside a disposable "live"
# setup: its own HOME, tmux server and pseudo-terminal. Afterwards that setup
# must be exactly as it was. The suites run at the same time, each with a setup
# of its own, so one that leaks cannot hide another.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
zmodload zsh/zpty zsh/zselect

describe "Theme isolation: tests leave the live theme alone"

setup_test

readonly SUITES=(
  unit/config/theme_test
  unit/config/theme_contrast_test
  unit/setup/theme_switcher_test
  unit/scripts/comprehensive_scripts_test
  integration/theme_switching_test
  integration/theme_picker_test
)

# tmux socket paths are limited to ~104 bytes, so keep this one short.
readonly LIVE_TMUX_DIR="$(mktemp -d /tmp/theme-iso.XXXXXX)"
typeset -A LIVE_TMUX # suite -> value of $TMUX inside its server
typeset -A OUTPUT    # suite -> everything it wrote to its terminal

cleanup_live() {
  local suite
  for suite in "${(@k)LIVE_TMUX}"; do
    # Name the socket: tmux falls back to /tmp, the live server, once TMUX_TMPDIR is gone.
    env -u TMUX tmux -S "$LIVE_TMUX_DIR/$(id "$suite")/tmux-$UID/default" kill-server 2>/dev/null
  done
  rm -rf "$LIVE_TMUX_DIR"
}
trap cleanup_live EXIT
# A signal ends the shell without running the EXIT trap unless it is trapped.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# The name of a suite in paths and of its pseudo-terminal
id() { print -r -- "${SUITES[(Ie)$1]}"; }

live_home() { print -r -- "$TEST_TMP_DIR/live/$(id "$1")"; }

# Usage: live_tmux <suite> <tmux arguments...>
live_tmux() {
  local suite="$1"
  shift
  env -u TMUX TMUX_TMPDIR="$LIVE_TMUX_DIR/$(id "$suite")" tmux "$@"
}

start_live() {
  local suite="$1" home="$(live_home "$1")" file
  mkdir -p "$home/.config"/{alacritty,kitty,theme,tmux,wezterm} "$home/bin" "$home/tmp" \
    "$LIVE_TMUX_DIR/$(id "$suite")"
  for file in alacritty/theme.toml kitty/theme.conf theme/current-theme.sh \
    tmux/theme.conf wezterm/theme.lua wezterm/current-theme starship.toml; do
    echo "# the user's theme" >"$home/.config/$file"
  done

  # The switcher reloads every kitty on the machine once pgrep has found one.
  # A suite has to put a pgrep of its own in front of this one.
  print -r -- "#!/bin/sh
echo \"pgrep \$*\" >>${(q)home}/kitty.log
exit 1" >"$home/bin/pgrep"
  chmod +x "$home/bin/pgrep"
  : >"$home/kitty.log"

  command -v tmux >/dev/null 2>&1 || return 0
  if live_tmux "$suite" -f /dev/null new-session -d -s live 2>/dev/null; then
    LIVE_TMUX[$suite]="$(live_tmux "$suite" \
      display-message -p -t live '#{socket_path},#{pid},0')"
  fi
}

# Print everything about the live setup that a theme switch would change.
live_state() {
  (cd "$(live_home "$1")/.config" && find . -type f -exec cksum {} + | sort -k3)
  [[ -n "${LIVE_TMUX[$1]:-}" ]] || return 0
  live_tmux "$1" show-options -g
  live_tmux "$1" show-options -t live
}

# Start a suite on a pseudo-terminal, as if from its live setup.
start_suite() {
  local suite="$1" home="$(live_home "$1")"
  zpty -b "$(id "$suite")" "env -u XDG_CONFIG_HOME -u XDG_CACHE_HOME HOME=${(q)home} \
    PATH=${(q)home}/bin:${(q)PATH} TEST_TMP_DIR=${(q)home}/tmp \
    TMUX=${(q)LIVE_TMUX[$suite]:-} TMUX_TMPDIR=${(q)LIVE_TMUX_DIR}/$(id "$suite") \
    TEST_DIR=${(q)TEST_DIR:A} DOTFILES_DIR=${(q)DOTFILES_DIR:A} \
    zsh ${(q)TEST_DIR:A}/${(q)suite}.zsh </dev/null"
}

# Collect the output of all suites until the last one has ended.
wait_for_suites() {
  local -a running=("${SUITES[@]}")
  local suite name chunk ended
  while (( ${#running} )); do
    for suite in "${running[@]}"; do
      name="$(id "$suite")"
      # Look before reading, so that nothing written in between is lost.
      zpty -t "$name" && ended=0 || ended=1
      while zpty -rt "$name" chunk; do OUTPUT[$suite]+="$chunk"; done
      (( ended )) || continue
      zpty -d "$name"
      running=("${(@)running:#$suite}")
    done
    zselect -t 5 # hundredths of a second
  done
}

typeset -A before
for suite in "${SUITES[@]}"; do
  start_live "$suite"
  before[$suite]="$(live_state "$suite")"
done
touch "$TEST_TMP_DIR/started"
for suite in "${SUITES[@]}"; do start_suite "$suite"; done
wait_for_suites

for suite in "${SUITES[@]}"; do
  test_case "$suite runs to its end"
  if [[ "${OUTPUT[$suite]}" == *PASSED*"Test Results"* ]]; then
    pass
  elif [[ "${OUTPUT[$suite]}" == *SKIPPED* ]]; then
    skip "${OUTPUT[$suite]##*SKIPPED}"
  else
    fail "It did not finish: ${OUTPUT[$suite][-300,-1]}"
  fi

  test_case "$suite leaves config files and tmux alone"
  after="$(live_state "$suite")"
  if [[ "${before[$suite]}" == "$after" ]]; then
    pass
  else
    fail "Live setup changed:"
    diff <(print -r -- "${before[$suite]}") <(print -r -- "$after") | head -12
  fi

  test_case "$suite does not look for a running kitty"
  assert_empty "$(<"$(live_home "$suite")/kitty.log")" && pass

  # Colour changes are OSC sequences (ESC ]), the test output itself has none.
  test_case "$suite sends no colour changes to the terminal"
  if [[ "${OUTPUT[$suite]}" == *$'\e]'* ]]; then
    fail "Theme colours were sent to the terminal"
  else
    pass
  fi
done

# A suite that generates themes has to do it in a copy, even when the result
# would be the same: the files are read by every shell and terminal.
test_case "No suite writes into src/theme"
assert_empty "$(find "$DOTFILES_DIR/src/theme" -newer "$TEST_TMP_DIR/started")" && pass

run_tests
