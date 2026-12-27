#!/usr/bin/env zsh
# Behavioral tests for validate-configs: run it on this repository, and on a
# copy of the files it reads with one of them changed.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

VALIDATE_CONFIGS="$DOTFILES_DIR/src/scripts/validate-configs"
WORK="$(mktemp -d "$TEST_TMP_DIR/validate.XXXXXX")"
COPY="$WORK/copy"
mkdir -p "$WORK/home"

# What validate-configs reads, besides src/lib
CHECKED_FILES=(
  config/standards.json
  src/alacritty.toml
  src/kitty/kitty.conf
  src/language/.clang-format
  src/language/markdownlint.json
  src/language/ruff.toml
  src/language/stylua.toml
  src/neovim/core/backup.lua
  src/neovim/core/performance.lua
  src/neovim/plugins.lua
  src/neovim/ui.lua
  src/scripts/validate-configs
  src/tmux.conf
  src/wezterm/wezterm.lua
)

command -v jq >/dev/null || skip_file "jq is not installed"

# Sets OUT (stdout and stderr, without colors) and RC. $DOTFILES keeps pointing
# at this repository, which must not matter to a copy. zsh reads the script, because macOS
# checks every new executable file when it is started for the first time, and that is slow.
# comprehensive_scripts_test.zsh starts validate-configs itself.
validate() {
  HOME="$WORK/home" ZDOTDIR="$WORK/home" DOTFILES="$DOTFILES_DIR" \
    PATH="${VALIDATE_PATH:-$PATH}" zsh "$1" >"$WORK/out" 2>&1 </dev/null
  RC=$?
  OUT="$(sed $'s/\e\\[[0-9;]*m//g' "$WORK/out")"
}

# Make a fresh copy of the files that validate-configs reads.
fresh_copy() {
  local file
  rm -rf "$COPY"
  for file in $CHECKED_FILES; do
    mkdir -p "$COPY/${file:h}"
    cp "$DOTFILES_DIR/$file" "$COPY/$file" || return
  done
  cp -R "$DOTFILES_DIR/src/lib" "$COPY/src/lib"
}

# Change a file of the copy. Fails when the change has no effect.
# Usage: edit_copy <file> <sed expression>
edit_copy() {
  sed -E "$2" "$COPY/$1" >"$WORK/edited"
  if cmp -s "$WORK/edited" "$COPY/$1"; then
    fail "'$2' did not change $1"
    return 1
  fi
  cat "$WORK/edited" >"$COPY/$1"
}

# Replace a file of the copy with stdin.
write_copy() { cat >"$COPY/$1"; }

# Print the value that each failed check found, one per line, in the order of the checks.
found_values() { print -r -- "$OUT" | sed -nE 's/^ +Found: +//p'; }

# Assert that one check fails after a change, and that it is the expected one.
# Usage: assert_change_fails <file> <sed expression> <text of the failure>
assert_change_fails() {
  fresh_copy && edit_copy "$1" "$2" || return
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 1 "$1 with '$2'"
  assert_match "$OUT" "Failed: +1"$'\n' "$1 with '$2'"
  assert_match "$OUT" "✗  $3" "$1 with '$2'"
}

test_this_repository_matches_the_standards() {
  validate "$VALIDATE_CONFIGS"
  assert_equals "$RC" 0 "$OUT"
  assert_match "$OUT" "Failed: +0"$'\n'
  assert_not_contains "$OUT" "not found"
  assert_contains "$OUT" "All configurations match standards.json"
}

test_an_unchanged_copy_passes() {
  fresh_copy
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 0 "$OUT"
}

test_a_different_value_fails() {
  assert_change_fails src/kitty/kitty.conf 's/^font_size .*/font_size 17/' "Font size"
  assert_change_fails src/kitty/kitty.conf 's/^scrollback_lines .*/scrollback_lines 2000/' \
    "Scrollback"
  assert_change_fails src/language/stylua.toml 's/^column_width = .*/column_width = 80/' \
    "Line length"
  assert_change_fails src/neovim/plugins.lua 's/virtcolumn = "100"/virtcolumn = "80"/' \
    "Virtual column"
  assert_change_fails src/alacritty.toml 's/family = "[^"]*"/family = "Menlo"/' "Font family"
  assert_change_fails src/wezterm/wezterm.lua 's/family = "[^"]*"/family = "Menlo"/' "Font family"
}

test_a_missing_setting_or_file_fails() {
  assert_change_fails src/neovim/plugins.lua '/virtcolumn = /d' "Virtual column: .*not found"
  assert_change_fails src/alacritty.toml '/family = /d' "Font family: .*not found"

  fresh_copy
  rm "$COPY/src/language/ruff.toml"
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 1 "$OUT"
  assert_contains "$OUT" "Line length: file not found"
}

# A comment does not set anything, and the last of two lines wins. Every value here is wrong,
# next to one that is right and does not count.
test_only_the_value_in_effect_counts() {
  fresh_copy
  write_copy src/alacritty.toml <<'EOF'
# size = 18
size = 18
[font]
# size = 18
size = 12.0 # 18
[font.bold]
family = "JetBrainsMono Nerd Font"
[font.normal]
# family = "JetBrainsMono Nerd Font"
family = "Alacritty Font" # not "JetBrainsMono Nerd Font"
[scrolling]
# history = 50000
history = 2001
EOF
  write_copy src/wezterm/wezterm.lua <<'EOF'
local wezterm = require("wezterm")
local config = wezterm.config_builder()
local unused = { family = "JetBrainsMono Nerd Font" }
-- config.font_size = 18
config.font_size = 18
config.font_size = 13.0
-- config.scrollback_lines = 50000
config.scrollback_lines = 2002
config.font = wezterm.font("WezTerm Font", { weight = "Regular" })
config.font_rules = { { italic = true, font = wezterm.font(unused) } }
return config
EOF
  write_copy src/kitty/kitty.conf <<'EOF'
# font_family JetBrains Mono
font_family JetBrains Mono
font_family Kitty Font
bold_font JetBrains Mono
# font_size 18
font_size 18
font_size 14.0
# scrollback_lines 50000
scrollback_lines 50000
scrollback_lines 2003
EOF
  write_copy src/tmux.conf <<'EOF'
# set -g history-limit 50000
set -g history-limit 50000
set -g history-limit 2004 # 50000
EOF
  write_copy src/language/stylua.toml <<'EOF'
# column_width = 100
column_width = 81 # 100
# indent_width = 2
indent_width = 3
[sort_requires]
column_width = 100
EOF
  write_copy src/language/ruff.toml <<'EOF'
# line-length = 100
line-length = 82
[lint.pycodestyle]
max-line-length = 100
line-length = 100
EOF
  write_copy src/language/.clang-format <<'EOF'
# ColumnLimit: 100
# IndentWidth: 2
BasedOnStyle: Google
ColumnLimit: 83 # 100
IndentWidth: 4 # 2
ContinuationIndentWidth: 2
EOF
  print '{"MD013": {"line_length": 84}}' | write_copy src/language/markdownlint.json
  write_copy src/neovim/ui.lua <<'EOF'
-- opt.guifont = "JetBrainsMono Nerd Font:h18"
opt.guifont = "Neovim Font:h18" -- "JetBrainsMono Nerd Font:h18"
EOF
  write_copy src/neovim/plugins.lua <<'EOF'
return { opts = {
  -- virtcolumn = "100",
  virtcolumn = "85", -- "100"
} }
EOF
  write_copy src/neovim/core/performance.lua <<'EOF'
-- opt.maxmempattern = 50000
opt.maxmempattern = 2005 -- 50000
EOF
  write_copy src/neovim/core/backup.lua <<'EOF'
-- opt.undolevels = 50000
opt.undolevels = 2006 -- 50000
EOF
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 1 "$OUT"
  assert_match "$OUT" "Passed: +0"$'\n' "every value is wrong"
  local -a expected=(
    "Alacritty Font" 12.0 2001 "WezTerm Font" 13.0 2002 "Kitty Font" 14.0 2003 2004
    81 3 82 83 4 84 "Neovim Font:h18" 85 2005 2006
  )
  # LuaJIT, which runs the WezTerm config where lua is missing, prints 13.0 as 13.
  assert_equals "$(found_values | sed 's/^13$/13.0/')" "${(F)expected}" "$OUT"
}

# The right values, written differently from this repository's files
test_other_ways_to_write_a_value_pass() {
  local TAB=$'\t'
  fresh_copy
  write_copy src/alacritty.toml <<'EOF'
font.size = 18
scrolling.history=50000 # lines
[ font.bold ]
family = "Menlo"
[ font.normal ] # the first of the faces
  style = "Regular"
  family   =   'JetBrainsMono Nerd Font'
EOF
  write_copy src/wezterm/wezterm.lua <<'EOF'
local wezterm = require("wezterm")
local size, act = 6 * 3, wezterm.action
wezterm.on("update-status", function() end)
return {
  font_rules = { { italic = true, font = wezterm.font({ family = "Menlo" }) } },
  font = wezterm.font_with_fallback({ "JetBrainsMono Nerd Font", { family = "Menlo" } }),
  font_size = size,
  scrollback_lines = 50 * 1000,
  keys = { { key = "n", mods = "CMD", action = act.SpawnTab("DefaultDomain") } },
}
EOF
  write_copy src/kitty/kitty.conf <<EOF
font_family${TAB}style="Regular" family="JetBrains Mono"
  font_size     18
scrollback_lines${TAB}50000
EOF
  print 'set-option -s -g   history-limit "50000"  # lines' | write_copy src/tmux.conf
  print 'column_width=100\nindent_width   = 2' | write_copy src/language/stylua.toml
  print '  line-length=100 # columns' | write_copy src/language/ruff.toml
  print 'BasedOnStyle: "LLVM"\nColumnLimit:   100\nIndentWidth: 2 # spaces' \
    | write_copy src/language/.clang-format
  print 'if gui then vim.o.guifont="JetBrainsMono Nerd Font:h18" end' \
    | write_copy src/neovim/ui.lua
  print 'return { opts = { char = "│", virtcolumn = "100" } }' | write_copy src/neovim/plugins.lua
  print 'vim.opt.maxmempattern=50000' | write_copy src/neovim/core/performance.lua
  print '  vim.go.undolevels = 50000; vim.o.undofile = true' \
    | write_copy src/neovim/core/backup.lua
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 0 "$OUT"
}

# Values that contain the right one
test_a_similar_value_fails() {
  fresh_copy
  local font='JetBrainsMono Nerd Font'
  edit_copy src/alacritty.toml "s/\"$font\"/\"$font Mono\"/"
  edit_copy src/alacritty.toml 's/^size = .*/size = 18.5/'
  edit_copy src/wezterm/wezterm.lua "s/\"$font\"/\"$font Propo\"/"
  edit_copy src/kitty/kitty.conf 's/^(font_family .*)/\1 NL/'
  edit_copy src/tmux.conf 's/^(set -g history-limit) .*/\1 500000/'
  edit_copy src/neovim/ui.lua "s/${font}:h18/&0/"
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 1
  local -a expected=("$font Mono" 18.5 "$font Propo" "JetBrains Mono NL" 500000 "${font}:h180")
  assert_equals "$(found_values)" "${(F)expected}" "$OUT"
}

# WezTerm uses what the config returns, wherever in the file the font is named.
test_wezterm_font_is_the_one_in_effect() {
  local file=src/wezterm/wezterm.lua
  assert_change_fails "$file" 's/^config.font = .*/config.font = wezterm.font("Menlo")/' \
    "Font family"
  assert_equals "$(found_values)" Menlo
  assert_change_fails "$file" '/^config.font = /d' "Font family: .*not found"

  fresh_copy
  edit_copy "$file" 's/^  "Symbols Nerd Font Mono",/  { family = "Symbols Nerd Font Mono" },/'
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 0 "a fallback with attributes: $OUT"
}

test_a_broken_wezterm_config_is_reported() {
  fresh_copy
  print 'local config = {' | write_copy src/wezterm/wezterm.lua
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 1
  assert_match "$OUT" "Failed: +3"$'\n' "the three settings of WezTerm"
  assert_match "$OUT" "wezterm.lua:[0-9]+: .*expected" "the error of Lua"
}

# Fill a directory with links to the system's tools, except for the given ones.
# Usage: system_tools_without <directory> <command>...
system_tools_without() {
  local bin="$1" name
  shift
  mkdir -p "$bin"
  ln -sf /usr/bin/* /bin/* "$bin/" 2>/dev/null
  ln -sf "$(whence -p zsh)" "$bin/zsh"
  for name in "$@"; do rm -f "$bin/$name"; done
}

# Neovim runs the WezTerm config where the lua command is missing.
test_wezterm_config_without_lua() {
  local bin="$WORK/no-lua" VALIDATE_PATH="$WORK/no-lua"
  system_tools_without "$bin" lua nvim
  ln -sf "$(whence -p jq)" "$bin/jq"
  validate "$VALIDATE_CONFIGS"
  assert_equals "$RC" 1 "without lua and nvim"
  assert_match "$OUT" "Failed: +3"$'\n' "the three settings of WezTerm"
  assert_contains "$OUT" "lua or nvim is required"

  if ! whence -p nvim >/dev/null; then
    skip "nvim is not installed"
    return
  fi
  ln -sf "$(whence -p nvim)" "$bin/nvim"
  validate "$VALIDATE_CONFIGS"
  assert_equals "$RC" 0 "with nvim only: $OUT"
}

# The Google style, which .clang-format is based on, indents by 2.
test_clang_format_indent() {
  local file="src/language/.clang-format"
  assert_change_fails "$file" $'s/^(BasedOnStyle: .*)/\\1\\\nIndentWidth: 4/' "Indent width"
  assert_change_fails "$file" 's/^BasedOnStyle: .*/BasedOnStyle: Mozilla/' "Indent width"
}

test_markdownlint_line_length() {
  local file="src/language/markdownlint.json" config
  for config in '{"MD013": false}' '{"default": false}' '{"MD013": {"line_length": 100}}'; do
    fresh_copy
    print -r -- "$config" >"$COPY/$file"
    validate "$COPY/src/scripts/validate-configs"
    assert_equals "$RC" 0 "$config: $OUT"
  done
  for config in '{"MD013": {"line_length": 80}}' '{"default": false, "MD013": true}' '{}' 'no'; do
    fresh_copy
    print -r -- "$config" >"$COPY/$file"
    validate "$COPY/src/scripts/validate-configs"
    assert_equals "$RC" 1 "$config"
    assert_match "$OUT" "✗  Line length" "$config"
  done
}

test_unreadable_standards_stop_the_run() {
  fresh_copy
  print '{}' >"$COPY/config/standards.json"
  validate "$COPY/src/scripts/validate-configs"
  assert_equals "$RC" 1
  assert_contains "$OUT" ".fonts.primary is missing from"
  assert_not_contains "$OUT" "✓"
}

test_missing_jq_stops_the_run() {
  local VALIDATE_PATH="$WORK/no-jq"
  system_tools_without "$WORK/no-jq" jq
  validate "$VALIDATE_CONFIGS"
  assert_equals "$RC" 1
  assert_contains "$OUT" "jq is required"
  assert_not_contains "$OUT" "✓"
}

run_test_functions
rm -rf "$WORK"
run_tests
