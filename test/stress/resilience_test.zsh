#!/usr/bin/env zsh
# The theme switcher after a switch that was killed, and with several switches at the
# same time. unit/config/theme_test.zsh tests everything else about it.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

describe "Resilience of the theme switcher"

command -v jq >/dev/null || skip_file "jq is not installed"
setup_test
sandbox_theme

readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"
readonly STATE="$XDG_CONFIG_HOME/theme/current-theme.sh"
readonly HANGING="$TEST_TMP_DIR/hanging" # PID of the tmux that keeps a switch from ending

# No kitty is running, and neither is tmux, unless HANG is set: then a switch gets as far
# as telling tmux about the new theme, and no further.
mkdir -p "$TEST_TMP_DIR/stubs"
print -r -- $'#!/bin/sh\nexit 1' >"$TEST_TMP_DIR/stubs/pgrep"
print -r -- "#!/bin/sh
[ -n \"\$HANG\" ] || exit 1
echo \$\$ >${(q)HANGING}.new && mv ${(q)HANGING}.new ${(q)HANGING}
exec sleep 60" >"$TEST_TMP_DIR/stubs/tmux"
chmod +x "$TEST_TMP_DIR/stubs"/*
path=("$TEST_TMP_DIR/stubs" $path)

# Switch to a theme and check that every application has it.
assert_switches_to() {
  local output
  output="$("$SWITCHER" "$1" 2>&1 </dev/null)"
  assert_success $? "Switch to $1: $output" || return
  assert_equals "$(saved_theme)" "$1" "Saved theme" || return
  assert_every_app_has "$1"
}

saved_theme() {
  (unset MACOS_THEME; source "$STATE" && print -r -- "$MACOS_THEME")
}

assert_every_app_has() {
  local pair
  for pair in alacritty.toml:alacritty/theme.toml kitty.conf:kitty/theme.conf \
    tmux.conf:tmux/theme.conf wezterm.lua:wezterm/theme.lua starship.toml:starship.toml; do
    cmp -s "$DOTFILES_DIR/src/theme/${1/_//}/${pair%%:*}" "$XDG_CONFIG_HOME/${pair#*:}" \
      || fail "${pair#*:} is not the one of $1"
  done
}

test_after_a_killed_switch() {
  local pid
  rm -f "$HANGING"
  HANG=1 "$SWITCHER" nord_default >"$TEST_TMP_DIR/killed.log" 2>&1 </dev/null &
  pid=$!
  repeat 600; do
    [[ -s "$HANGING" ]] && break
    sleep 0.05
  done
  kill -KILL "$pid"
  wait "$pid" 2>/dev/null
  if [[ -s "$HANGING" ]]; then
    assert_switches_to tokyonight_moon
    kill "$(<"$HANGING")"
  else
    fail "The switch did not get to tmux: $(<"$TEST_TMP_DIR/killed.log")"
  fi
}

test_switches_at_the_same_time() {
  local -A pids
  local theme
  rm -rf "$XDG_CACHE_HOME" # and with it whatever the test above left behind
  for theme in catppuccin_latte github_dark nord_default tokyonight_day tokyonight_night; do
    "$SWITCHER" "$theme" >"$TEST_TMP_DIR/$theme.log" 2>&1 </dev/null &
    pids[$theme]="$!"
  done
  for theme in ${(k)pids}; do
    wait "$pids[$theme]" || fail "Switch to $theme: $(<"$TEST_TMP_DIR/$theme.log")"
  done
  # Whichever was the last one, its theme must be everywhere.
  theme="$(saved_theme)"
  [[ -n "$pids[$theme]" ]] || fail "The saved theme is '$theme'"
  assert_every_app_has "$theme"
  assert_switches_to tokyonight_moon
}

run_test_functions
cleanup_test
run_tests
