#!/usr/bin/env zsh
# The theme switcher on a new machine: no config directory yet, no saved theme,
# and no arguments, so it has to find out what the desktop looks like.
# unit/config/theme_test.zsh covers switching between named themes.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Theme switcher on a new machine"

command -v jq >/dev/null 2>&1 || skip_file "jq is not installed"

setup_test
sandbox_theme
unset THEME_LIGHT THEME_DARK

readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"
readonly STUBS="$TEST_TMP_DIR/stubs"

# No kitty is running, and the desktop is what SYSTEM and APPEARANCE say. As on
# a real system, only the settings command of that system is of any use.
mkdir -p "$STUBS"
print -r -- $'#!/bin/sh\nexit 1' >"$STUBS/pgrep"
print -r -- $'#!/bin/sh\necho "$SYSTEM"' >"$STUBS/uname"
print -r -- '#!/bin/sh
[ "$SYSTEM $*" = "Darwin read -g AppleInterfaceStyle" ] || exit 1
[ "$APPEARANCE" = dark ] && echo Dark' >"$STUBS/defaults"
print -r -- '#!/bin/sh
[ "$SYSTEM $*" = "Linux get org.gnome.desktop.interface color-scheme" ] || exit 1
[ "$APPEARANCE" = dark ] && echo "'\''prefer-dark'\''" || echo "'\''default'\''"' \
  >"$STUBS/gsettings"
chmod +x "$STUBS"/*
path=("$STUBS" $path)
export SYSTEM=Darwin APPEARANCE=light

# Run the switcher without any config directory. Sets REPLY to its output and
# STATUS to its exit code.
first_switch() {
  rm -rf "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
  STATUS=0
  REPLY="$("$SWITCHER" "$@" 2>&1 </dev/null)" || STATUS=$?
}

# Print a variable of the saved theme.
saved() {
  (unset "$1"; source "$XDG_CONFIG_HOME/theme/current-theme.sh" && print -r -- "${(P)1}")
}

test_without_arguments_it_follows_the_desktop() {
  local variant theme
  for SYSTEM in Darwin Linux; do
    for APPEARANCE in dark light dark; do
      theme="$(jq -r ".defaults.$APPEARANCE" "$DOTFILES_DIR/config/themes.json")"
      first_switch
      assert_equals "$STATUS" 0 "$SYSTEM $APPEARANCE: $REPLY"
      assert_contains "$REPLY" "Auto-detected theme: $theme" "$SYSTEM"
      assert_equals "$(saved MACOS_VARIANT)" "$APPEARANCE" "$SYSTEM"
      assert_equals "$(saved MACOS_THEME)" "$theme" "$SYSTEM"
    done
  done
}

# Without a desktop there is nothing to follow: a server, or a desktop that has
# no such setting. A PATH of links leaves gsettings out where it is installed.
test_without_a_desktop_it_is_dark() {
  local bin="$TEST_TMP_DIR/no_desktop" tool argument
  local dark="$(jq -r .defaults.dark "$DOTFILES_DIR/config/themes.json")"
  local -x SYSTEM=Linux
  mkdir -p "$bin"
  for tool in zsh env basename mkdir chmod cat date mktemp cp mv rm sed grep touch jq; do
    ln -sf "$(whence -p "$tool")" "$bin/$tool"
  done
  ln -sf "$STUBS"/{uname,pgrep} "$bin/"
  # stat has other options on Linux, so the one of this system does not fit.
  print -r -- $'#!/bin/sh\necho 0' >"$bin/stat"
  chmod +x "$bin/stat"
  for argument in --auto ""; do
    PATH="$bin" first_switch $argument
    assert_equals "$STATUS" 0 "'$argument': $REPLY"
    assert_equals "$(saved MACOS_THEME)" "$dark" "'$argument' without gsettings"
  done
  print -r -- $'#!/bin/sh\necho "No such schema" >&2\nexit 1' >"$bin/gsettings"
  chmod +x "$bin/gsettings"
  for argument in --auto ""; do
    PATH="$bin" first_switch $argument
    assert_equals "$STATUS" 0 "'$argument': $REPLY"
    assert_equals "$(saved MACOS_THEME)" "$dark" "'$argument' without the setting"
    assert_not_contains "$REPLY" "No such schema"
  done
}

test_creates_every_config_file() {
  local file
  first_switch dark
  assert_equals "$STATUS" 0 "$REPLY"
  for file in alacritty/theme.toml kitty/theme.conf tmux/theme.conf wezterm/theme.lua \
    starship.toml theme/current-theme.sh; do
    [[ -s "$XDG_CONFIG_HOME/$file" ]] || fail "Missing or empty: $file"
  done
}

test_local_theme_is_not_saved() {
  first_switch --local tokyonight_storm
  assert_equals "$STATUS" 0 "$REPLY"
  [[ ! -e "$XDG_CONFIG_HOME/theme/current-theme.sh" ]] || fail "--local saved the theme"
}

test_unknown_theme_is_an_error() {
  local option
  for option in "" --local; do
    first_switch $option invalid_theme
    assert_failure "$STATUS" "Arguments: $option invalid_theme"
    assert_contains "$REPLY" "Theme 'invalid_theme' not found"
    [[ ! -e "$XDG_CONFIG_HOME/theme/current-theme.sh" ]] || fail "The unknown theme was saved"
  done
}

run_test_functions
cleanup_test
run_tests
