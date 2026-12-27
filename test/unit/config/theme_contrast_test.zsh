#!/usr/bin/env zsh
# Text has to be readable in every theme. validate-themes.sh measures Neovim and
# the terminals, so most of these tests change a copy of the themes and expect it
# to notice. The color of zsh suggestions comes from the switcher itself.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Theme contrast"

for tool in jq nvim; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    skip "$tool is not installed"
    exit 77
  fi
done

sandbox_theme
WORK="$(mktemp -d "$TEST_TMP_DIR/theme_contrast.XXXXXX")" || exit 1
readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"

# Copy the theme tree with three of the themes and set THEME_COPY to it. Every call puts the
# themes and templates back as they were. The scripts are copied only once, because macOS checks
# every new executable when it is first started, which takes long on a busy machine.
copy_theme_tree() {
  local root="$WORK/repo" theme
  rm -rf "$root/config" "$root"/src/theme/*(N/)
  mkdir -p "$root/config" "$root/src/theme"
  if [[ ! -e "$root/src/theme/generate-theme.sh" ]]; then
    cp -R "$DOTFILES_DIR/src/lib" "$root/src/"
    cp "$DOTFILES_DIR"/src/theme/*.(sh|lua) "$root/src/theme/"
  fi
  cp -R "$DOTFILES_DIR/src/theme/templates" "$root/src/theme/"
  for theme in tokyonight/moon tokyonight/night ayu/light; do
    mkdir -p "$root/src/theme/${theme:h}"
    cp -R "$DOTFILES_DIR/src/theme/$theme" "$root/src/theme/$theme"
  done
  jq '.families |= {
    tokyonight: (.tokyonight | .variants |= {moon, night}),
    ayu: (.ayu | .variants |= {light})
  }' "$DOTFILES_DIR/config/themes.json" >"$root/config/themes.json"
  THEME_COPY="$root/src/theme"
}

# Set one color of a theme in the copy.
set_color() {
  local file="$THEME_COPY/$1/colors.json"
  jq --arg key "$2" --arg value "$3" '.[$key] = $value' "$file" >"$file.new"
  mv "$file.new" "$file"
}

# Run the validator of the copy. Sets REPLY to its output and STATUS.
validate_copy() {
  STATUS=0
  REPLY="$("$THEME_COPY/validate-themes.sh" 2>&1)" || STATUS=$?
}

test_unchanged_copy_is_valid() {
  copy_theme_tree
  validate_copy
  assert_equals "$STATUS" 0 "$REPLY"
  assert_contains "$REPLY" "All text is readable"
}

test_unreadable_palette_is_rejected() {
  copy_theme_tree
  set_color tokyonight/moon fg '#444a73'
  validate_copy
  assert_equals "$STATUS" 1
  assert_contains "$REPLY" "tokyonight_moon: Normal has contrast 1.80"
  assert_not_contains "$REPLY" "tokyonight_night: "
}

test_unreadable_template_is_rejected() {
  copy_theme_tree
  local file="$THEME_COPY/templates/neovim.lua"
  sed -E 's/ (FloatBorder|BlinkCmpLabelDescription) = \{ fg = [a-z._]+/ \1 = { fg = c.surface/
    s/ (TelescopeSelection = .* bg =) .* \}/ \1 c.bg }/
    s/ (LspReferenceRead = \{ bg =) [a-z._]+/ \1 c.bg/
    s/ (StatusLine = \{ fg =) [a-z._]+/ \1 c.red/' "$file" >"$file.new"
  mv "$file.new" "$file"
  validate_copy
  assert_equals "$STATUS" 1
  assert_contains "$REPLY" "tokyonight_night: BlinkCmpLabelDescription on Pmenu has contrast 1.00"
  assert_contains "$REPLY" "tokyonight_night: FloatBorder on NormalFloat has contrast 1.00"
  assert_contains "$REPLY" \
    "tokyonight_night: background of TelescopeSelection on TelescopeNormal has contrast 1.00"
  assert_contains "$REPLY" \
    "tokyonight_night: background of LspReferenceRead on Normal has contrast 1.00"
  assert_not_contains "$REPLY" "LspReferenceText"
  assert_contains "$REPLY" "tokyonight_moon: StatusLine has contrast 4.07, below 4.50"
}

test_unreadable_terminal_colors_are_rejected() {
  copy_theme_tree
  local dir="$THEME_COPY/tokyonight/night"
  print -r -- 'inactive_tab_foreground #414868' >>"$dir/kitty.conf"
  print -r -- 'set -g mode-style "fg=#414868,bg=#3b4261"
setw -gq menu-style "fg=#414868,bg=#3b4261"
setw -gq popup-border-style "fg=#414868,bg=#3b4261"' >>"$dir/tmux.conf"
  rm "$dir/wezterm.lua"
  print -r -- 'return { colors = { tab_bar = { inactive_tab = {} } } }' >"$dir/wezterm.lua"
  validate_copy
  assert_equals "$STATUS" 1
  assert_contains "$REPLY" "tokyonight_night: kitty inactive_tab has contrast"
  local option
  for option in mode-style menu-style popup-border-style; do
    assert_contains "$REPLY" "tokyonight_night: tmux $option has contrast"
  done
  assert_not_contains "$REPLY" "tokyonight_night: tmux popup-style"
  assert_contains "$REPLY" "tokyonight_night: wezterm inactive_tab has no text color"
}

# The usual values for white are the background of a light theme, more or less.
test_white_has_to_show_on_a_light_background() {
  copy_theme_tree
  print -r -- $'color7 #fafafa\ncolor15 #ffffff' >>"$THEME_COPY/ayu/light/kitty.conf"
  validate_copy
  assert_equals "$STATUS" 1
  assert_contains "$REPLY" "ayu_light: white on the terminal background has contrast 1.00"
  assert_contains "$REPLY" "ayu_light: bright white on the terminal background has contrast 1.04"
  assert_not_contains "$REPLY" "tokyonight_night: "
}

# ayu/light has weak accents, which are accepted as they are but no weaker.
test_weak_palette_may_not_get_weaker() {
  copy_theme_tree
  set_color ayu/light yellow '#fff0a0'
  validate_copy
  assert_equals "$STATUS" 1
  assert_contains "$REPLY" "ayu_light: DiagnosticWarn on Normal has contrast"
}

test_broken_colorscheme_is_rejected() {
  copy_theme_tree
  print -r -- 'error("broken")' >>"$THEME_COPY/templates/neovim.lua"
  validate_copy
  assert_equals "$STATUS" 1
  assert_contains "$REPLY" "tokyonight_moon: the Neovim colorscheme does not load"
}

# Without Neovim the files are still checked, and the output says what was not.
test_validator_works_without_neovim() {
  copy_theme_tree
  local tool
  mkdir -p "$WORK/no-nvim"
  for tool in zsh jq grep sort tr basename dirname; do
    ln -sf "$(command -v "$tool")" "$WORK/no-nvim/$tool"
  done
  STATUS=0
  REPLY="$(PATH="$WORK/no-nvim" "$THEME_COPY/validate-themes.sh" 2>&1)" || STATUS=$?
  assert_equals "$STATUS" 0 "$REPLY"
  assert_contains "$REPLY" "Contrast not checked: nvim is not installed"
}

# Set REPLY to the WCAG contrast ratio of two #rrggbb colors.
contrast() {
  local color
  local -F v sum
  local -a light
  local -i i
  local -a weights=(0.2126 0.7152 0.0722)
  for color in "$1" "$2"; do
    sum=0
    for i in 1 2 3; do
      v=$(( 16#${color[2*i,2*i+1]} / 255.0 ))
      sum+=$(( weights[i] * (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4) ))
    done
    light+=($sum)
  done
  REPLY=$(( light[1] > light[2] ? (light[1] + 0.05) / (light[2] + 0.05)
    : (light[2] + 0.05) / (light[1] + 0.05) ))
}

test_suggestions_are_readable_in_every_theme() {
  local dir theme style
  local -i started=0
  mkdir "$WORK/shell"
  for dir in "$DOTFILES_DIR"/src/theme/*/*/colors.json(:h); do
    theme="${dir:h:t}_${dir:t}"
    "$SWITCHER" --shell "$theme" >"$WORK/shell/$theme" 2>&1 </dev/null &
    started+=1
    (( started % 8 )) || wait
  done
  wait
  assert_greater_than "$started" 0
  for dir in "$DOTFILES_DIR"/src/theme/*/*/colors.json(:h); do
    theme="${dir:h:t}_${dir:t}"
    style="$(unset ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE
      source "$WORK/shell/$theme"; print -r -- "$ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE")"
    if [[ "$style" != 'fg=#'[0-9a-f](#c6) ]]; then
      fail "$theme: the style is '$style'"
      continue
    fi
    contrast "${style#fg=}" "$(jq -r .bg "$dir/colors.json")"
    (( REPLY >= 3 )) || fail "$theme: suggestions have contrast $REPLY"
    contrast "${style#fg=}" "$(jq -r .fg "$dir/colors.json")"
    (( REPLY >= 1.2 )) || fail "$theme: suggestions look like typed text"
  done
}

test_switching_saves_the_suggestion_color() {
  local expected
  "$SWITCHER" tokyonight_night >/dev/null 2>&1 </dev/null || fail "Switch failed"
  expected="$("$SWITCHER" --shell tokyonight_night | grep AUTOSUGGEST)"
  assert_contains "$expected" "fg=#"
  assert_contains "$(<"$XDG_CONFIG_HOME/theme/current-theme.sh")" "$expected"
}

setopt extendedglob
run_test_functions
rm -rf "$WORK"
run_tests
