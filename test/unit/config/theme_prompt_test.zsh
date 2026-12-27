#!/usr/bin/env zsh
# Renders parts of the generated prompt configuration with the real starship.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Theme prompt"

if ! command -v starship >/dev/null 2>&1; then
  skip "starship is not installed"
  exit 77
fi

sandbox_theme
export STARSHIP_CONFIG="$DOTFILES_DIR/src/theme/tokyonight/night/starship.toml"
export STARSHIP_CACHE="$HOME/.cache/starship" STARSHIP_SHELL=""
unset STARSHIP_LOG
export TERM=xterm-256color # in a dumb terminal, starship prints a warning and a plain prompt

# Remove color sequences from the text in $1.
plain() {
  print -r -- "$1" | sed $'s/\e\\[[0-9;]*m//g'
}

# The folder name is replaced by an icon, so without one nothing is left.
test_known_folders_have_an_icon() {
  local folder shown
  for folder in Documents Downloads Music Pictures Projects; do
    mkdir -p "$HOME/$folder"
    shown="$(plain "$(cd "$HOME/$folder" && starship module directory)")"
    assert_contains "$shown" "~/" "$folder"
    assert_not_empty "${${shown#*\~/}//[[:space:]]/}" "$folder is shown as '$shown'"
  done
}

test_error_status_is_red_text() {
  local shown
  shown="$(starship module status --status 1)"
  assert_contains "$(plain "$shown")" "ERROR"
  assert_contains "$shown" $'\e[1;31m' "Bold red text"
  assert_not_contains "$shown" "41m" "No red background"
}

# A table for a module that is not in the format, or a module in it that is off, does nothing.
test_modules_in_the_format_are_the_configured_ones() {
  local table module
  local -a unused
  local format="$(sed -n '/^format = """/,/"""$/p' "$STARSHIP_CONFIG")"
  for table in ${(fu)"$(sed -nE 's/^\[+([a-z_]+).*/\1/p' "$STARSHIP_CONFIG")"}; do
    [[ "$format" == *'$'"$table"[^a-z_]* ]] || unused+=("$table")
  done
  assert_empty "$unused" "Tables of modules that are not in the format"
  for module in ${(fu)"$(print -r -- "$format" | sed -nE 's/^\$([a-z_]+).*/\1/p')"}; do
    assert_contains "$(starship print-config "$module")" "disabled = false" "$module is off"
  done
}

test_prompt_renders_without_warnings() {
  local shown warnings="$HOME/warnings"
  shown="$(cd "$HOME" && STARSHIP_LOG=warn starship prompt 2>"$warnings")"
  assert_contains "$(plain "$shown")" "❯"
  # On a Mac whose power source lacks a value, starship logs this and, on the next line, its name.
  assert_empty "$(sed '/Unable to access battery information/{N;d;}' "$warnings")"
}

run_test_functions
run_tests
