#!/usr/bin/env zsh
# Unit tests for the theme switcher, the theme validator and the theme data.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
zmodload zsh/system

describe "Theme switching system"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq is not installed"
  exit 77
fi

setup_test
sandbox_theme

readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"
readonly STUBS="$TEST_TMP_DIR/stubs"

# No kitty is running, and the OS appearance is whatever APPEARANCE says.
mkdir -p "$STUBS"
print -r -- $'#!/bin/sh\nexit 1' >"$STUBS/pgrep"
print -r -- $'#!/bin/sh\n[ "$APPEARANCE" = dark ] && echo Dark' >"$STUBS/defaults"
print -r -- $'#!/bin/sh\necho "prefer-$APPEARANCE"' >"$STUBS/gsettings"
chmod +x "$STUBS"/*
path=("$STUBS" $path)

# Run the switcher. Sets REPLY to its output and STATUS to its exit code.
switch_theme() {
  STATUS=0
  REPLY="$("$SWITCHER" "$@" 2>&1 </dev/null)" || STATUS=$?
}

saved_theme() {
  (unset MACOS_THEME; source "$XDG_CONFIG_HOME/theme/current-theme.sh"; print -r -- "$MACOS_THEME")
}

config_state() {
  find "$XDG_CONFIG_HOME" -type f -exec cksum {} + | sort -k3
}

# Assert that the last switch succeeded and that every app has the given theme.
assert_switched_to() {
  local theme="$1" source_dir="$DOTFILES_DIR/src/theme/${1%%_*}/${1#*_}" pair
  assert_equals "$STATUS" 0 "Switch to $theme failed: $REPLY"
  assert_equals "$(saved_theme)" "$theme" "Saved theme"
  for pair in alacritty.toml:alacritty/theme.toml kitty.conf:kitty/theme.conf \
    tmux.conf:tmux/theme.conf wezterm.lua:wezterm/theme.lua starship.toml:starship.toml; do
    cmp -s "$source_dir/${pair%%:*}" "$XDG_CONFIG_HOME/${pair#*:}" \
      || fail "${pair#*:} is not the $theme file"
  done
}

test_switches_every_app() {
  switch_theme tokyonight_night
  assert_switched_to tokyonight_night
}

test_shortcut() {
  switch_theme day
  assert_switched_to tokyonight_day
}

test_two_word_name() {
  switch_theme catppuccin mocha
  assert_switched_to catppuccin_mocha
}

test_auto_follows_the_appearance() {
  local -x APPEARANCE
  APPEARANCE=light
  switch_theme auto
  assert_contains "$REPLY" "Auto-detected theme: tokyonight_day"
  assert_switched_to tokyonight_day
  APPEARANCE=dark
  switch_theme --auto
  assert_switched_to tokyonight_storm
}

test_default_themes_can_be_overridden() {
  local -x THEME_DARK=catppuccin_mocha THEME_LIGHT=github_light
  switch_theme dark
  assert_switched_to catppuccin_mocha
  switch_theme light
  assert_switched_to github_light
  # A shortcut works as a default as well.
  THEME_DARK=night
  switch_theme dark
  assert_switched_to tokyonight_night
}

test_default_themes_come_from_the_configuration() {
  local name
  for name in light dark; do
    switch_theme --shell "$name"
    assert_contains "$REPLY" \
      "MACOS_THEME=\"$(jq -r ".defaults.$name" "$DOTFILES_DIR/config/themes.json")\""
  done
}

test_auto_uses_the_configured_defaults() {
  local copy="$TEST_TMP_DIR/defaults" name
  local -x APPEARANCE
  mkdir -p "$copy/src/theme/nord" "$copy/src/theme/github" "$copy/config"
  cp "$SWITCHER" "$copy/src/theme/"
  cp -R "$DOTFILES_DIR/src/theme/nord/default" "$copy/src/theme/nord/"
  cp -R "$DOTFILES_DIR/src/theme/github/light" "$copy/src/theme/github/"
  jq '.defaults = {light: "github_light", dark: "nord_default"}' \
    "$DOTFILES_DIR/config/themes.json" >"$copy/config/themes.json"
  for APPEARANCE name in light github_light dark nord_default; do
    "$copy/src/theme/switch-theme.sh" --auto >/dev/null 2>&1 </dev/null \
      || fail "--auto failed for $APPEARANCE"
    assert_equals "$(saved_theme)" "$name" "$APPEARANCE"
  done
}

test_unknown_theme_changes_nothing() {
  switch_theme tokyonight_storm
  local before="$(config_state)"
  switch_theme no_such_theme
  assert_failure "$STATUS"
  assert_contains "$REPLY" "'no_such_theme' not found"
  assert_equals "$(config_state)" "$before" "Configs changed"
}

test_local_colors_the_terminal_only() {
  local before="$(config_state)" fifo="$TEST_TMP_DIR/terminal" fd sent
  local -a arguments
  mkfifo "$fifo"
  exec {fd}<>"$fifo" # keeps the pipe open between the switcher's writes
  for arguments in tokyonight_night night "tokyonight night"; do
    THEME_TTY="$fifo" switch_theme --local ${=arguments}
    assert_equals "$STATUS" 0 "--local $arguments: $REPLY"
    sent=""
    sysread -i $fd -t 0 sent
    assert_contains "$sent" $'\e]11;rgb:1a/1b/26\a' "--local $arguments: background"
    assert_contains "$sent" $'\e]4;15;rgb:c0/ca/f5\a' "--local $arguments: last color"
  done
  exec {fd}>&-
  assert_equals "$(config_state)" "$before" "--local must not change the saved theme"
}

test_help_and_list() {
  switch_theme --help
  assert_equals "$STATUS" 0
  assert_contains "$REPLY" "Usage: switch-theme.sh"
  switch_theme --list catppuccin
  assert_equals "$STATUS" 0
  assert_contains "$REPLY" "catppuccin_mocha (dark)"
  assert_contains "$REPLY" "catppuccin_latte (light)"
  assert_not_contains "$REPLY" "tokyonight"
}

test_validator_accepts_the_committed_themes() {
  local output rc=0
  output="$("$DOTFILES_DIR/src/theme/validate-themes.sh" 2>&1)" || rc=$?
  assert_equals "$rc" 0 "$output"
  assert_contains "$output" "No orphaned directories"
}

test_validator_reports_a_missing_file() {
  local copy="$TEST_TMP_DIR/copy" output rc=0
  mkdir -p "$copy/src" "$copy/config"
  cp -R "$DOTFILES_DIR/src/theme" "$DOTFILES_DIR/src/lib" "$copy/src/"
  cp "$DOTFILES_DIR/config/themes.json" "$copy/config/"
  rm "$copy/src/theme/nord/default/tmux.conf"
  output="$("$copy/src/theme/validate-themes.sh" 2>&1)" || rc=$?
  assert_equals "$rc" 1
  assert_contains "$output" "nord_default"
  assert_contains "$output" "- tmux.conf"
}

# tmux only accepts lowercase hex colors in every place the theme uses them.
test_tmux_colors_are_lowercase() {
  assert_empty "$(grep -lE '#[0-9a-fA-F]*[A-F]' "$DOTFILES_DIR"/src/theme/*/*/tmux.conf)"
}

test_palettes_have_the_same_keys() {
  local reference="$DOTFILES_DIR/src/theme/tokyonight/storm/colors.json" file
  local keys="$(jq -c keys "$reference")"
  assert_contains "$keys" '"bg"'
  for file in "$DOTFILES_DIR"/src/theme/*/*/colors.json; do
    assert_equals "$(jq -c keys "$file")" "$keys" "$file"
  done
}

run_test_functions
cleanup_test
run_tests
