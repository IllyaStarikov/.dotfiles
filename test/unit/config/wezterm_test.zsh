#!/usr/bin/env zsh
# Unit tests for the WezTerm configuration

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

WEZTERM_CONFIG="$DOTFILES_DIR/src/wezterm/wezterm.lua"

# Run a wezterm command that only prints what a config file amounts to.
# Usage: wezterm_with <config file> <argument>...
wezterm_with() {
  local config="$1" home="$TEST_TMP_DIR/wezterm_home"
  shift
  mkdir -p "$home/run"
  HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_CACHE_HOME="$home/.cache" \
    XDG_DATA_HOME="$home/.local/share" XDG_RUNTIME_DIR="$home/run" \
    wezterm --config-file "$config" "$@" 2>/dev/null
}

# Print the key assignments WezTerm ends up with for a config file.
wezterm_keys() { wezterm_with "$1" show-keys --lua; }

require_wezterm() {
  command -v wezterm >/dev/null 2>&1 && return 0
  skip "wezterm is not installed"
  return 1
}

# WezTerm falls back to its default config when it cannot load the file, and still exits
# 0. Only the bindings show which config it used.
test_wezterm_loads_the_config() {
  require_wezterm || return 0
  local keys="$(wezterm_keys "$WEZTERM_CONFIG")"
  assert_contains "$keys" "key = 'D', mods = 'SUPER', action = act.SplitVertical"
  assert_contains "$keys" "key = 'd', mods = 'SUPER', action = act.SplitHorizontal"
  assert_contains "$keys" "key = 'h', mods = 'ALT|SUPER', action = act.ActivatePaneDirection 'Left'"
}

# Guards the test above: it relies on the bindings vanishing when the config is rejected.
test_a_rejected_config_loses_the_bindings() {
  require_wezterm || return 0
  local broken="$TEST_TMP_DIR/broken.lua"
  sed 's/^return config$/config.no_such_option = true\n&/' "$WEZTERM_CONFIG" >"$broken"
  assert_contains "$(<"$broken")" no_such_option
  local keys="$(wezterm_keys "$broken")"
  assert_not_empty "$keys"
  assert_not_contains "$keys" "key = 'D', mods = 'SUPER', action = act.SplitVertical"
}

# macOS reports Cmd+Shift+] as "}", which WezTerm binds to its own tabs by default.
test_shifted_brackets_switch_tmux_windows() {
  require_wezterm || return 0
  local keys="$(wezterm_keys "$WEZTERM_CONFIG")" mods
  for mods in SUPER 'SHIFT|SUPER'; do
    assert_contains "$keys" "key = '}', mods = '$mods', action = act.SendString '\\u{1}n'"
    assert_contains "$keys" "key = '{', mods = '$mods', action = act.SendString '\\u{1}p'"
  done
  assert_contains "$keys" "key = ']', mods = 'SUPER', action = act.ActivateTabRelative(1)"
}

# Each text style has a font list of its own, and an emoji missing from it comes from the
# font built into WezTerm.
test_every_text_style_uses_the_system_emoji() {
  require_wezterm || return 0
  if [[ "$OSTYPE" != darwin* ]]; then
    skip "Apple Color Emoji is only on macOS"
    return
  fi
  assert_contains "$(wezterm_with "$WEZTERM_CONFIG" ls-fonts --text 🌑)" "Apple Color Emoji"
  local style
  local -a styles=("${(@ps:When Intensity=:)$(wezterm_with "$WEZTERM_CONFIG" ls-fonts)}")
  assert_greater_than ${#styles} 5 "the primary font and at least five styles"
  for style in "${styles[@]}"; do
    assert_contains "$style" "Apple Color Emoji" "${style%%$'\n'*}"
  done
}

# Print the font features the config sets, one tag per line.
wezterm_font_features() {
  local probe="$TEST_TMP_DIR/features.lua"
  cat >"$probe" <<LUA
local config = dofile("$WEZTERM_CONFIG")
local file = assert(io.open("$TEST_TMP_DIR/features", "w"))
for _, feature in ipairs(config.harfbuzz_features) do
  file:write((feature:gsub("=.*", "")), "\n")
end
file:close()
return config
LUA
  rm -f "$TEST_TMP_DIR/features"
  wezterm_with "$probe" show-keys >/dev/null
  cat "$TEST_TMP_DIR/features"
}

# WezTerm says nothing about a feature that the font does not have.
test_font_has_every_feature_the_config_sets() {
  require_wezterm || return 0
  if ! python3 -c 'import fontTools' 2>/dev/null; then
    skip "fontTools is not installed"
    return
  fi
  local font="$(wezterm_with "$WEZTERM_CONFIG" ls-fonts --text a \
    | sed -n 's|^ *\(/.*JetBrainsMono.*\.ttf\).*|\1|p' | head -1)"
  if [[ -z "$font" ]]; then
    skip "JetBrainsMono Nerd Font is not installed"
    return
  fi
  local features="$(wezterm_font_features)"
  assert_not_empty "$features"
  assert_empty "$(python3 - "$font" ${(f)features} <<'PY'
import sys
from fontTools.ttLib import TTFont

records = TTFont(sys.argv[1])["GSUB"].table.FeatureList.FeatureRecord
print(*sorted(set(sys.argv[2:]) - {record.FeatureTag for record in records}))
PY
)" "features that $font lacks"
}

# theme.lua is written by the theme switcher.
test_readme_names_existing_config_files() {
  local name
  local -a names=(${(fu)"$(grep -oE '[A-Za-z0-9_-]+\.lua' "$DOTFILES_DIR/src/wezterm/README.md")"})
  assert_contains "$names" wezterm.lua
  for name in ${names:#theme.lua}; do
    assert_file_exists "$DOTFILES_DIR/src/wezterm/$name"
  done
}

test_lua_files_compile() {
  if ! command -v luac >/dev/null 2>&1; then
    skip "luac is not installed"
    return
  fi
  local file errors
  for file in "$WEZTERM_CONFIG" "$DOTFILES_DIR"/src/theme/*/*/wezterm.lua; do
    errors="$(luac -p "$file" 2>&1)" || fail "$errors"
  done
}

run_test_functions
run_tests
