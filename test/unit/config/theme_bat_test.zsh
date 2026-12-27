#!/usr/bin/env zsh
# Every theme must export a BAT_THEME that bat and delta have, and one that suits
# its light or dark mode. Both tools warn on each run about a name they lack.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Syntax themes for bat and delta"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq is not installed"
  exit 77
fi

setup_test
sandbox_theme

readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"
readonly THEMES_JSON="$DOTFILES_DIR/config/themes.json"

# Fill EXPORTED with theme name -> what `switch-theme.sh --shell` prints for it.
typeset -A EXPORTED MODE
load_exports() {
  local theme mode dir="$TEST_TMP_DIR/exports"
  local -i started=0
  mkdir -p "$dir"
  jq -r '.families | to_entries[] | .key as $family | .value.variants | to_entries[]
    | "\($family)_\(.key) \(.value.mode)"' "$THEMES_JSON" >"$TEST_TMP_DIR/themes"
  while read -r theme mode; do
    MODE[$theme]="$mode"
    "$SWITCHER" --shell "$theme" >"$dir/$theme" 2>&1 </dev/null &
    started+=1
    (( started % 8 )) || wait
  done <"$TEST_TMP_DIR/themes"
  wait
  for theme in "${(k)MODE[@]}"; do
    EXPORTED[$theme]="$(source "$dir/$theme" && print -r -- "$BAT_THEME")"
  done
}
load_exports

test_bat_has_every_theme() {
  command -v bat >/dev/null 2>&1 || { skip "bat is not installed"; return; }
  local theme known=("${(f)$(bat --list-themes --color=never)}")
  assert_greater_than "${#EXPORTED}" 0
  for theme in "${(ko)EXPORTED[@]}"; do
    (( ${known[(Ie)${EXPORTED[$theme]}]} )) \
      || fail "$theme: bat has no theme '${EXPORTED[$theme]}'"
  done
}

test_delta_agrees_on_light_and_dark() {
  command -v delta >/dev/null 2>&1 || { skip "delta is not installed"; return; }
  local theme mode name
  local -A known
  while IFS=$'\t' read -r mode name; do
    known[$name]="$mode"
  done < <(delta --list-syntax-themes </dev/null)
  assert_greater_than "${#EXPORTED}" 0
  for theme in "${(ko)EXPORTED[@]}"; do
    assert_equals "${known[${EXPORTED[$theme]}]:-missing}" "${MODE[$theme]}" \
      "$theme: delta's kind of '${EXPORTED[$theme]}'"
  done
}

test_variants_have_their_own_theme() {
  assert_equals "${EXPORTED[catppuccin_mocha]}" "Catppuccin Mocha"
  assert_equals "${EXPORTED[catppuccin_latte]}" "Catppuccin Latte"
}

# jq is what reads themes.json. A PATH with the basic tools but no jq stands in
# for a machine that lacks it.
test_without_jq_the_mode_decides() {
  local bin="$TEST_TMP_DIR/no_jq" tool output
  mkdir -p "$bin"
  for tool in zsh env basename mkdir chmod cat date stat uname; do
    ln -s "${commands[$tool]}" "$bin/$tool"
  done
  output="$(PATH="$bin" "$SWITCHER" --shell mocha 2>&1)"
  assert_contains "$output" 'BAT_THEME="OneHalfDark"'
  output="$(PATH="$bin" "$SWITCHER" --shell day 2>&1)"
  assert_contains "$output" 'BAT_THEME="OneHalfLight"'
}

run_test_functions
cleanup_test
run_tests
