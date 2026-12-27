#!/usr/bin/env zsh
# validate-themes.sh has to notice every way in which a theme can be broken. Each test
# damages a small copy of the themes in one way. Contrast has a test file of its own,
# theme_contrast_test.zsh; theme_test.zsh validates the committed themes.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Theme validator"

command -v jq >/dev/null 2>&1 || skip_file "jq is not installed"

setup_test
export HOME="$TEST_TMP_DIR/home"
export XDG_CACHE_HOME="$HOME/.cache"
readonly ROOT="$TEST_TMP_DIR/repo"
readonly THEMES="$ROOT/src/theme" THEMES_JSON="$ROOT/config/themes.json"
mkdir -p "$HOME" "$ROOT/config" "$ROOT/src/theme"
cp -R "$DOTFILES_DIR/src/lib" "$ROOT/src/"
cp "$DOTFILES_DIR"/src/theme/*.(sh|lua) "$THEMES/"

# Without Neovim in PATH the contrast is not measured, which would take most of the time.
readonly TOOLS="$TEST_TMP_DIR/tools"
mkdir -p "$TOOLS"
for tool in zsh jq grep sort tr basename dirname; do
  ln -s "$(whence -p "$tool")" "$TOOLS/$tool"
done

# Copy two themes that have nothing wrong with them.
copy_themes() {
  local theme
  rm -rf "$THEMES"/*(N/)
  cp -R "$DOTFILES_DIR/src/theme/templates" "$THEMES/"
  for theme in nord/default dracula/classic; do
    mkdir -p "$THEMES/${theme:h}"
    cp -R "$DOTFILES_DIR/src/theme/$theme" "$THEMES/$theme"
  done
  jq '.families |= {nord, dracula: (.dracula | .variants |= {classic})}' \
    "$DOTFILES_DIR/config/themes.json" >"$THEMES_JSON"
}

# Run the validator of the copy. Sets REPLY to its output and STATUS to its exit code.
validate() {
  STATUS=0
  REPLY="$(PATH="$TOOLS" "$THEMES/validate-themes.sh" 2>&1)" || STATUS=$?
}

# Assert that the validator rejects nord_default, and only that, and prints a text.
assert_rejects_nord() {
  validate
  assert_equals "$STATUS" 1 "$1: exit status"
  assert_match "$REPLY" "\[(INVALID|MISSING)\].* nord_default" "$1"
  assert_match "$REPLY" "\[OK\].* dracula_classic" "$1"
  assert_contains "$REPLY" "$1"
}

test_undamaged_themes_are_valid() {
  copy_themes
  validate
  assert_equals "$STATUS" 0 "$REPLY"
  assert_match "$REPLY" "\[OK\].* nord_default"
  assert_match "$REPLY" "\[OK\].* dracula_classic"
}

test_every_file_is_required() {
  local file
  for file in colors.json colors.sh alacritty.toml kitty.conf starship.toml tmux.conf \
    wezterm.lua; do
    copy_themes
    rm "$THEMES/nord/default/$file"
    assert_rejects_nord "$file is missing"
  done
}

test_empty_file_is_rejected() {
  copy_themes
  : >"$THEMES/nord/default/tmux.conf"
  assert_rejects_nord "tmux.conf is empty"
}

test_placeholder_in_a_file_is_rejected() {
  copy_themes
  print -r -- 'active_border_color {{accent}}' >>"$THEMES/nord/default/kitty.conf"
  assert_rejects_nord "kitty.conf contains {{accent}}"
}

# A file that the generator does not write is not kept up to date by anything.
test_unknown_file_is_rejected() {
  copy_themes
  : >"$THEMES/nord/default/vim.vim"
  assert_rejects_nord "vim.vim is not a file of a theme"
}

test_colors_are_checked() {
  local change message colors="$THEMES/nord/default/colors.json"
  for change message in \
    'del(.accent_alt)' 'colors.json: accent_alt is missing' \
    '.red = "#bf616"' 'colors.json: red is "#bf616"' \
    '.red = "red"' 'colors.json: red is "red"' \
    '.red = 12' 'colors.json: red is 12'; do
    copy_themes
    jq "$change" "$colors" >"$colors.new"
    mv "$colors.new" "$colors"
    assert_rejects_nord "$message"
  done
}

# A theme without a mode works as a dark one, so nothing else tells that the mode is missing.
test_mode_is_checked() {
  local change message
  for change message in \
    'del(.mode)' 'themes.json: mode is missing' \
    '.mode = "Light"' 'themes.json: mode is "Light"' \
    '.mode = ""' 'themes.json: mode is ""' \
    '"dark"' 'themes.json: mode is missing'; do
    copy_themes
    jq ".families.nord.variants.default |= ($change)" "$THEMES_JSON" >"$THEMES_JSON.new"
    mv "$THEMES_JSON.new" "$THEMES_JSON"
    assert_rejects_nord "$message"
  done
}

test_unreadable_colors_are_rejected() {
  local content
  for content in '{ not json' '[]'; do
    copy_themes
    print -r -- "$content" >"$THEMES/nord/default/colors.json"
    assert_rejects_nord "colors.json cannot be read"
  done
}

test_missing_theme_is_rejected() {
  copy_themes
  rm -r "$THEMES/nord"
  assert_rejects_nord "directory not found"
}

# The picker, --list and the completion never show a theme that is not registered.
test_unregistered_theme_is_rejected() {
  copy_themes
  cp -R "$THEMES/nord/default" "$THEMES/nord/extra"
  mkdir "$THEMES/empty_family"
  validate
  assert_equals "$STATUS" 1 "$REPLY"
  assert_contains "$REPLY" "nord/extra - not in themes.json"
  assert_not_contains "$REPLY" "nord/default - not in themes.json"
}

test_unusable_theme_list_is_an_error() {
  copy_themes
  rm "$THEMES_JSON"
  validate
  assert_equals "$STATUS" 1 "Missing: $REPLY"
  assert_match "$REPLY" "themes.json not found"

  print -r -- '{ not json' >"$THEMES_JSON"
  validate
  assert_equals "$STATUS" 1 "Broken: $REPLY"
  assert_match "$REPLY" "cannot read .*themes.json"

  print -r -- '{ "families": {} }' >"$THEMES_JSON"
  validate
  assert_equals "$STATUS" 1 "Empty: $REPLY"
  assert_match "$REPLY" "no themes in .*themes.json"
}

# With no templates there would be no colors to look for, and all would be well.
test_missing_templates_are_an_error() {
  copy_themes
  rm "$THEMES/templates"/*
  validate
  assert_equals "$STATUS" 1 "$REPLY"
  assert_contains "$REPLY" "no colors in"
}

test_missing_jq_is_an_error() {
  copy_themes
  local tools="$TEST_TMP_DIR/no-jq"
  mkdir -p "$tools"
  cp -P "$TOOLS"/^jq "$tools/"
  STATUS=0
  REPLY="$(PATH="$tools" "$THEMES/validate-themes.sh" 2>&1)" || STATUS=$?
  assert_equals "$STATUS" 1 "$REPLY"
  assert_contains "$REPLY" "jq is required"
}

setopt extendedglob
run_test_functions
cleanup_test
run_tests
