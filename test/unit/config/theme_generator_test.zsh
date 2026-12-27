#!/usr/bin/env zsh
# Tests for generate-theme.sh and regenerate-all.sh.
#
# Both scripts find their files relative to themselves, so each test works on a
# small copy of the theme tree with three themes in it. The committed themes and
# the real Neovim cache are never written.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Theme generator"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq is not installed"
  exit 77
fi

WORK="$(mktemp -d "$TEST_TMP_DIR/theme_generator.XXXXXX")" || exit 1
export HOME="$WORK/home"
export XDG_CACHE_HOME="$HOME/.cache"
mkdir -p "$HOME"
touch "$WORK/started"

export REAL_JQ="$(command -v jq)" REAL_SED="$(command -v sed)"
readonly THEMES=(dracula/classic nord/default tokyonight/storm)
readonly GENERATED=(tmux.conf alacritty.toml kitty.conf wezterm.lua colors.sh starship.toml)

THEME_COPY=""
NVIM_COLORS="$XDG_CACHE_HOME/nvim/colors"

# Make a fresh copy of the theme tree and set THEME_COPY to it. The scripts are
# copied only once: macOS scans every new executable when it first runs, which
# can take seconds.
copy_theme_tree() {
  local root="$WORK/repo" theme
  rm -rf "$root/config" "$root"/src/theme/*(N/) "$XDG_CACHE_HOME"
  mkdir -p "$root/config" "$root/src/theme"
  cp "$DOTFILES_DIR/config/themes.json" "$root/config/"
  [[ -e "$root/src/theme/generate-theme.sh" ]] \
    || cp "$DOTFILES_DIR"/src/theme/*.sh "$root/src/theme/"
  cp -R "$DOTFILES_DIR/src/theme/templates" "$root/src/theme/"
  for theme in "${THEMES[@]}"; do
    mkdir -p "$root/src/theme/${theme:h}"
    cp -R "$DOTFILES_DIR/src/theme/$theme" "$root/src/theme/$theme"
  done
  THEME_COPY="$root/src/theme"
}

# Print a checksum for every file of the copied tree and of the Neovim cache.
tree_state() {
  find "$THEME_COPY" "$XDG_CACHE_HOME" -type f -exec cksum {} + 2>/dev/null | sort -k3
}

# Usage: assert_tree_unchanged <earlier tree_state> [message]
assert_tree_unchanged() {
  local now="$(tree_state)"
  [[ "$now" == "$1" ]] && return 0
  fail "${2:-Files changed}:"$'\n'"$(diff <(print -r -- "$1") <(print -r -- "$now"))"
}

# Put a command that runs the given script body first in PATH for one test.
stub_command() {
  local dir="$WORK/stub-$1"
  mkdir -p "$dir"
  print -r -- "#!/bin/sh
$2" >"$dir/$1"
  chmod +x "$dir/$1"
  REPLY="$dir"
}

test_generates_every_config_without_placeholders() {
  copy_theme_tree
  local file rc=0 output
  for file in "${GENERATED[@]}"; do rm "$THEME_COPY/tokyonight/storm/$file"; done

  output="$("$THEME_COPY/generate-theme.sh" tokyonight storm 2>&1)" || rc=$?
  assert_equals "$rc" 0 "Generator failed: $output"
  for file in "$THEME_COPY/tokyonight/storm/"${^GENERATED} \
    "$NVIM_COLORS/tokyonight_storm.lua"; do
    [[ -s "$file" ]] || fail "Missing or empty: $file"
    assert_not_contains "$(<"$file")" '{{' "Placeholder left in $file"
  done
}

# Applications load these files, nothing runs them. With a #! line, fixy, ShellCheck and Neovim
# take any of them for a shell script.
test_generated_files_have_no_shebang() {
  copy_theme_tree
  local file first
  for file in "${GENERATED[@]}"; do rm "$THEME_COPY/tokyonight/storm/$file"; done

  "$THEME_COPY/generate-theme.sh" tokyonight storm >/dev/null
  for file in "$THEME_COPY/tokyonight/storm/"${^GENERATED} \
    "$NVIM_COLORS/tokyonight_storm.lua"; do
    IFS= read -r first <"$file" || fail "Nothing to read in $file"
    [[ "$first" != '#!'* ]] || fail "${file:t} starts with $first"
  done
}

# Without these tables Alacritty draws both in reverse video instead of in the theme's colors.
test_alacritty_gets_cursor_and_selection_colors() {
  copy_theme_tree
  local theme="$THEME_COPY/nord/default" config name
  local -A color
  for name in bg fg cursor selection_bg; do
    color[$name]="$(jq -r ".$name | ascii_downcase" "$theme/colors.json")"
  done
  config="$("$THEME_COPY/generate-theme.sh" nord default alacritty)"
  assert_contains "$config" "[colors.cursor]
text = '$color[bg]'
cursor = '$color[cursor]'"
  assert_contains "$config" "[colors.selection]
text = '$color[fg]'
background = '$color[selection_bg]'"
}

# A cached colorscheme is newer than its sources even when it is empty, so
# Neovim would never replace a file that a failed run had truncated.
test_failed_run_keeps_the_previous_files() {
  copy_theme_tree
  "$THEME_COPY/generate-theme.sh" tokyonight storm >/dev/null
  local before="$(tree_state)" app rc
  stub_command sed 'exit 1'
  for app in all neovim; do
    rc=0
    PATH="$REPLY:$PATH" "$THEME_COPY/generate-theme.sh" tokyonight storm "$app" \
      >/dev/null 2>&1 || rc=$?
    assert_failure "$rc" "A failed '$app' run should be reported"
    assert_tree_unchanged "$before" "A failed '$app' run changed files"
  done
}

test_unknown_placeholder_is_an_error() {
  copy_theme_tree
  "$THEME_COPY/generate-theme.sh" tokyonight storm >/dev/null
  print -r -- '-- {{no_such_color}}' >>"$THEME_COPY/templates/neovim.lua"
  local before="$(tree_state)" rc=0 output
  output="$("$THEME_COPY/generate-theme.sh" tokyonight storm neovim 2>&1)" || rc=$?
  assert_failure "$rc" "A placeholder without a value should be reported"
  assert_contains "$output" "{{no_such_color}}"
  assert_tree_unchanged "$before" "The half-rendered file replaced the good one"
}

# Without a name for the app, all files are replaced; with one, the result is printed.
test_missing_color_is_an_error() {
  copy_theme_tree
  local colors="$THEME_COPY/nord/default/colors.json" before app output rc
  jq 'del(.accent_alt)' "$colors" >"$colors.new"
  mv "$colors.new" "$colors"
  before="$(tree_state)"
  for app in all tmux; do
    rc=0
    output="$("$THEME_COPY/generate-theme.sh" nord default "$app" 2>"$WORK/errors")" || rc=$?
    assert_failure "$rc" "$app: a color that is missing should be reported"
    assert_contains "$(<"$WORK/errors")" "{{accent_alt}}" "$app"
    assert_empty "$output" "$app: half a config was printed"
    assert_tree_unchanged "$before" "$app: files changed"
  done
}

# sed runs in the middle of every render, so what it sees of the destination is
# what a Neovim that starts at that moment would read.
test_readers_never_see_a_partial_file() {
  copy_theme_tree
  "$THEME_COPY/generate-theme.sh" tokyonight storm >/dev/null
  local file="$NVIM_COLORS/tokyonight_storm.lua" sizes="$WORK/sizes"
  local full=$(($(wc -c <"$file")))
  stub_command sed 'wc -c <"$WATCHED_FILE" >>"$SIZE_LOG"
exec "$REAL_SED" "$@"'
  WATCHED_FILE="$file" SIZE_LOG="$sizes" PATH="$REPLY:$PATH" \
    "$THEME_COPY/generate-theme.sh" tokyonight storm neovim >/dev/null
  assert_file_exists "$sizes" "The stand-in for sed did not run"
  assert_equals "$(sort -u "$sizes" | tr -d ' ')" "$full" "Sizes seen while rendering"
}

# Starting jq again for each of the seven files took most of the time.
test_colors_are_read_once_for_all_files() {
  copy_theme_tree
  local calls="$WORK/jq-calls"
  : >"$calls"
  stub_command jq 'echo "$*" | tr "\n" " " >>"$CALL_LOG"
echo >>"$CALL_LOG"
exec "$REAL_JQ" "$@"'
  CALL_LOG="$calls" PATH="$REPLY:$PATH" "$THEME_COPY/generate-theme.sh" nord default >/dev/null \
    || fail "The generator failed"
  assert_equals "$(grep -c "colors.json" "$calls")" 1 "Times that colors.json was read"
  assert_less_than "$(wc -l <"$calls")" 3 "Times that jq ran"
}

# A PATH with the basic tools and no jq, as on a machine that has just been set up.
test_missing_jq_is_reported() {
  copy_theme_tree
  local bin="$WORK/no-jq" before="$(tree_state)" tool output rc=0
  mkdir -p "$bin"
  for tool in zsh env basename mkdir mktemp mv rm sed grep sort; do
    ln -sf "$(whence -p "$tool")" "$bin/$tool"
  done
  output="$(PATH="$bin" "$THEME_COPY/generate-theme.sh" nord default 2>&1)" || rc=$?
  assert_equals "$rc" 1
  assert_contains "$output" "jq is required"
  assert_tree_unchanged "$before"
}

test_broken_colors_are_reported_with_their_file() {
  copy_theme_tree
  echo "{ not json" >"$THEME_COPY/nord/default/colors.json"
  local before="$(tree_state)" output rc=0
  output="$("$THEME_COPY/generate-theme.sh" nord default 2>&1)" || rc=$?
  assert_failure "$rc"
  assert_contains "$output" "nord/default/colors.json"
  assert_contains "$output" "jq: " "It should say what is wrong with the file"
  assert_tree_unchanged "$before"
}

# The prompt of a light theme shows directories in blue, that of a dark one in cyan.
test_mode_comes_from_the_configuration() {
  copy_theme_tree
  local config="${THEME_COPY:h:h}/config/themes.json" prompt
  prompt="$("$THEME_COPY/generate-theme.sh" nord default starship)"
  assert_contains "${prompt#*\[directory\]}" 'style = "cyan bold"'
  jq '.families.nord.variants.default.mode = "light"' "$config" >"$config.new"
  mv "$config.new" "$config"
  prompt="$("$THEME_COPY/generate-theme.sh" nord default starship)"
  assert_contains "${prompt#*\[directory\]}" 'style = "blue bold"'
}

test_check_accepts_a_clean_tree() {
  copy_theme_tree
  local before="$(tree_state)" output rc=0
  output="$("$THEME_COPY/regenerate-all.sh" --check 2>&1)" || rc=$?
  assert_equals "$rc" 0
  assert_empty "$output"
  assert_tree_unchanged "$before" "--check must not write anything"
}

test_check_names_only_the_drifted_theme() {
  copy_theme_tree
  echo "# edited by hand" >>"$THEME_COPY/nord/default/tmux.conf"
  local before="$(tree_state)" output rc=0
  output="$("$THEME_COPY/regenerate-all.sh" --check 2>&1)" || rc=$?
  assert_equals "$rc" 1
  assert_equals "$output" "nord/default"
  assert_tree_unchanged "$before" "--check must not write anything"
}

test_check_reports_a_missing_file() {
  copy_theme_tree
  rm "$THEME_COPY/dracula/classic/kitty.conf"
  local output rc=0
  output="$("$THEME_COPY/regenerate-all.sh" --check 2>&1)" || rc=$?
  assert_equals "$rc" 1
  assert_equals "$output" "dracula/classic"
}

test_regenerate_repairs_drift() {
  copy_theme_tree
  echo "# edited by hand" >>"$THEME_COPY/nord/default/tmux.conf"
  local rc=0
  "$THEME_COPY/regenerate-all.sh" >/dev/null 2>&1 || rc=$?
  assert_equals "$rc" 0
  "$THEME_COPY/regenerate-all.sh" --check >/dev/null 2>&1 || fail "Still drifted"
}

test_broken_colors_fail_with_the_reason() {
  copy_theme_tree
  echo "{ not json" >"$THEME_COPY/dracula/classic/colors.json"
  local output rc mode
  for mode in "" --check; do
    rc=0
    output="$("$THEME_COPY/regenerate-all.sh" $mode 2>&1)" || rc=$?
    assert_equals "$rc" 1 "Mode '$mode'"
    assert_contains "$output" "dracula/classic"
    assert_contains "$output" "jq: " "Mode '$mode' should say why it failed"
  done
}

test_unknown_argument_changes_nothing() {
  copy_theme_tree
  echo "# edited by hand" >>"$THEME_COPY/nord/default/tmux.conf"
  local before="$(tree_state)" output rc=0
  output="$("$THEME_COPY/regenerate-all.sh" --chekc 2>&1)" || rc=$?
  assert_equals "$rc" 2
  assert_contains "$output" "Usage"
  assert_tree_unchanged "$before"
}

run_test_functions

test_case "The committed themes were not written"
assert_empty "$(find "$DOTFILES_DIR/src/theme" -newer "$WORK/started")" && pass

rm -rf "$WORK"
run_tests
