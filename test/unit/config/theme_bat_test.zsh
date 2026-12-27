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
unset DEBUG VERBOSE # the runner exports them for its options -d and -v

readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"
readonly THEMES_JSON="$DOTFILES_DIR/config/themes.json"

readonly TOOLS="$TEST_TMP_DIR/tools"

# What delta 0.24 prints for --list-syntax-themes. bat 0.27 lacks the first of these themes.
mkdir -p "$TOOLS"
cat >"$TOOLS/themes" <<'THEMES'
dark	Visual Studio Dark+
dark	1337
dark	Catppuccin Frappe
dark	Catppuccin Macchiato
dark	Catppuccin Mocha
dark	Coldark-Cold
dark	Coldark-Dark
dark	DarkNeon
dark	Dracula
dark	Monokai Extended
dark	Monokai Extended Bright
dark	Monokai Extended Origin
dark	Nord
dark	OneHalfDark
dark	Solarized (dark)
dark	Sublime Snazzy
dark	TwoDark
dark	ansi
dark	base16
dark	base16-256
dark	gruvbox-dark
dark	zenburn
light	Catppuccin Latte
light	GitHub
light	Monokai Extended Light
light	OneHalfLight
light	Solarized (light)
light	gruvbox-light
THEMES

# bat 0.26 and delta 0.19 were the first with the Catppuccin themes. bat 0.25 also says which
# themes are its defaults. Ubuntu 26.04 has the older ones.
mkdir "$TOOLS"/{bat-0.25,bat-0.27,delta-0.18,delta-0.24,bat-broken}
stand_in "$TOOLS/bat-0.27/bat" <<<"[[ \$* == *--list-themes* ]] || exit 2
cut -f2 ${(q)TOOLS}/themes | sed 1d"
stand_in "$TOOLS/bat-0.25/bat" <<<"[[ \$* == *--list-themes* ]] || exit 2
cut -f2 ${(q)TOOLS}/themes | sed -e 1d -e /Catppuccin/d \
  -e 's/^Monokai Extended\$/& (default dark)/' -e 's/^Monokai Extended Light\$/& (default light)/'"
stand_in "$TOOLS/delta-0.24/delta" <<<"[[ \$* == *--list-syntax-themes* ]] || exit 2
cat ${(q)TOOLS}/themes"
stand_in "$TOOLS/delta-0.18/delta" <<<"[[ \$* == *--list-syntax-themes* ]] || exit 2
sed /Catppuccin/d ${(q)TOOLS}/themes"
stand_in "$TOOLS/bat-broken/bat" <<<'echo "bat: cannot start" >&2; exit 1'

# Print the BAT_THEME that the switcher exports for a theme.
exported() {
  (unset BAT_THEME; source <("$SWITCHER" --shell "$1" </dev/null) && print -r -- "$BAT_THEME")
}

# Fill MODE and CONFIGURED with what themes.json says about each theme, and EXAMPLES with one
# theme for each of the configured names.
typeset -A EXPORTED MODE CONFIGURED EXAMPLES
while IFS=$'\t' read -r theme mode name; do
  MODE[$theme]="$mode" CONFIGURED[$theme]="$name" EXAMPLES[$name]="$theme"
done < <(jq -r '.families | to_entries[] | .key as $family | .value.variants | to_entries[]
  | "\($family)_\(.key)\t\(.value.mode)\t" + (.value.bat_theme
    // if .value.mode == "light" then "OneHalfLight" else "OneHalfDark" end)' "$THEMES_JSON")

# Fill EXPORTED with what the switcher exports for each of the given themes.
load_exports() {
  local theme dir="$TEST_TMP_DIR/exports"
  local -i started=0
  mkdir -p "$dir"
  for theme in "$@"; do
    exported "$theme" >"$dir/$theme" &
    started+=1
    (( started % 8 )) || wait
  done
  wait
  EXPORTED=()
  for theme in "$@"; do
    EXPORTED[$theme]="$(<"$dir/$theme")"
  done
}

# True when the installed program has at least the given version.
is_version() {
  local -a words=(${="$("$1" --version)"})
  autoload -Uz is-at-least
  is-at-least "$2" "$words[2]"
}

test_every_theme_has_the_configured_name() {
  local theme mode name
  local -A kind
  while IFS=$'\t' read -r mode name; do
    kind[$name]="$mode"
  done <"$TOOLS/themes"
  assert_greater_than "${#MODE}" 0
  PATH="$TOOLS/bat-0.27:$TOOLS/delta-0.24:$PATH" load_exports "${(k)MODE[@]}"
  for theme in "${(ko)MODE[@]}"; do
    assert_equals "$EXPORTED[$theme]" "$CONFIGURED[$theme]" "$theme"
    assert_equals "${kind[$EXPORTED[$theme]]:-missing}" "$MODE[$theme]" \
      "$theme: delta's kind of '$EXPORTED[$theme]'"
  done
}

# The two below check the installed programs, whatever their version is.
test_installed_bat_has_every_theme() {
  command -v bat >/dev/null 2>&1 || { skip "bat is not installed"; return; }
  local theme known=("${(f)$(bat --list-themes --color=never)}")
  known=("${(@)known% \(default*\)}")
  load_exports "${EXAMPLES[@]}"
  for theme in "${EXAMPLES[@]}"; do
    (( ${known[(Ie)$EXPORTED[$theme]]} )) \
      || fail "$theme: bat has no theme '$EXPORTED[$theme]'"
    ! is_version bat 0.26 || (( ${known[(Ie)$CONFIGURED[$theme]]} )) \
      || fail "$theme: bat no longer has a theme '$CONFIGURED[$theme]'"
  done
}

test_installed_delta_agrees_on_light_and_dark() {
  command -v delta >/dev/null 2>&1 || { skip "delta is not installed"; return; }
  local theme mode name
  local -A known
  while IFS=$'\t' read -r mode name; do
    known[$name]="$mode"
  done < <(delta --list-syntax-themes </dev/null)
  load_exports "${EXAMPLES[@]}"
  for theme in "${EXAMPLES[@]}"; do
    assert_equals "${known[$EXPORTED[$theme]]:-missing}" "$MODE[$theme]" \
      "$theme: delta's kind of '$EXPORTED[$theme]'"
    ! is_version delta 0.19 || [[ -n "${known[$CONFIGURED[$theme]]:-}" ]] \
      || fail "$theme: delta no longer has a theme '$CONFIGURED[$theme]'"
  done
}

# Both read BAT_THEME, and print a warning on each run about a name that they do not have.
test_theme_that_a_program_lacks_gives_way() {
  local tools rest="$PATH"
  local -x PATH
  for tools in bat-0.25:delta-0.24 bat-0.27:delta-0.18 bat-0.25:delta-0.18; do
    PATH="$TOOLS/${tools%:*}:$TOOLS/${tools#*:}:$rest"
    assert_equals "$(exported catppuccin_mocha)" OneHalfDark "$tools"
    assert_equals "$(exported catppuccin_latte)" OneHalfLight "$tools"
    assert_equals "$(exported monokai_pro)" "Monokai Extended" "$tools"
    assert_equals "$(exported nord_default)" Nord "$tools"
  done
}

# Without a list of names there is nothing to say about the configured one.
test_missing_or_broken_programs_change_nothing() {
  local bin="$TOOLS/none" broken="$TOOLS/bat-broken:$TOOLS/delta-0.24" tool
  mkdir "$bin"
  for tool in zsh env basename cat jq; do
    ln -s "$(whence -p "$tool")" "$bin/$tool"
  done
  assert_equals "$(PATH="$bin" exported catppuccin_mocha)" "Catppuccin Mocha" "Without both"
  assert_equals "$(PATH="$broken:$PATH" exported catppuccin_mocha 2>&1)" "Catppuccin Mocha" \
    "bat fails"
}

# A theme of your own does not need to name one.
test_mode_decides_when_none_is_configured() {
  local copy="$TEST_TMP_DIR/copy" mode expected output
  mkdir -p "$copy/config" "$copy/src/theme/nord"
  cp "$SWITCHER" "$copy/src/theme/"
  cp -R "$DOTFILES_DIR/src/theme/nord/default" "$copy/src/theme/nord/"
  for mode expected in dark OneHalfDark light OneHalfLight; do
    jq --arg mode "$mode" '.families.nord.variants.default = {mode: $mode}' "$THEMES_JSON" \
      >"$copy/config/themes.json"
    output="$("$copy/src/theme/switch-theme.sh" --shell nord default 2>&1)"
    assert_contains "$output" "BAT_THEME=\"$expected\"" "$mode"
  done
}

run_test_functions
cleanup_test
run_tests
