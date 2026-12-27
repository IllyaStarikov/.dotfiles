#!/usr/bin/env zsh
# Behavioral tests for validate-configs: run it on this repository, and on a
# copy of the files it reads with one of them changed.

export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"
source "$TEST_DIR/lib/test_helpers.zsh"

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
# at this repository, which must not matter to a copy.
validate() {
  HOME="$WORK/home" ZDOTDIR="$WORK/home" DOTFILES="$DOTFILES_DIR" \
    PATH="${VALIDATE_PATH:-$PATH}" "$1" >"$WORK/out" 2>&1 </dev/null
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
  local bin="$WORK/bin"
  mkdir -p "$bin"
  ln -sf /usr/bin/* /bin/* "$bin/" 2>/dev/null
  ln -sf "$(whence -p zsh)" "$bin/zsh"
  rm -f "$bin/jq"
  local VALIDATE_PATH="$bin"
  validate "$VALIDATE_CONFIGS"
  assert_equals "$RC" 1
  assert_contains "$OUT" "jq is required"
  assert_not_contains "$OUT" "✓"
}

run_test_functions
rm -rf "$WORK"
run_tests
