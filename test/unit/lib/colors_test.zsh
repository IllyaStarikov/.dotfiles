#!/usr/bin/env zsh
# Unit tests for colors.zsh library

source "${0:A:h:h:h}/lib/test_helpers.zsh"
# The tests use the library in a clean zsh. This process has it too, but the helpers loaded it:
# with NO_COLOR in the environment of the test run, all its codes are empty, and they stay so if
# it is loaded again.
source "$TEST_DIR/lib/child_zsh.zsh"

# ============================================================================
# Color Constants
# ============================================================================

# Print the codes that a table has for the names, with "^[" for the escape character. An error
# message is printed too, so that it shows up in the comparison.
# Usage: codes_of <COLORS|STYLES> <name>...
codes_of() {
  run_child 'source $LIB/colors.zsh
    for name in ${=NAMES}; do
      entry="${TABLE}[$name]"
      print -rn -- "${(V)${(P)entry}}"
    done' TABLE="$1" NAMES="${*:2}"
  print -r -- "$OUT$ERR"
}

test_colors_basic_foreground() {
  assert_equals "$(codes_of COLORS BLACK RED GREEN YELLOW BLUE MAGENTA CYAN WHITE)" \
    "$(printf '^[[%dm' {30..37})"
}

test_colors_bright_foreground() {
  assert_equals "$(codes_of COLORS BRIGHT_{BLACK,RED,GREEN,YELLOW,BLUE,MAGENTA,CYAN,WHITE})" \
    "$(printf '^[[%dm' {90..97})"
}

test_colors_background() {
  assert_equals "$(codes_of COLORS BG_{BLACK,RED,GREEN,YELLOW,BLUE,MAGENTA,CYAN,WHITE})" \
    "$(printf '^[[%dm' {40..47})"
}

test_styles_essential() {
  assert_equals "$(codes_of STYLES RESET BOLD DIM ITALIC UNDERLINE)" \
    "$(printf '^[[%dm' {0..4})"
}

# ============================================================================
# colorize() Function
# ============================================================================

test_colorize_wraps_text_in_the_color() {
  run_child 'source $LIB/colors.zsh
    colorize RED hello world
    colorize SUCCESS hello
    colorize $'\''\033[35m'\'' hello
    colorize '\''\033[35m'\'' hello'
  assert_empty "$ERR" && assert_equals "$OUT" $'\e[31mhello world\e[0m
\e[32mhello\e[0m
\e[35mhello\e[0m
\e[35mhello\e[0m'
}

test_colorize_reports_an_unknown_color_and_prints_plain_text() {
  local color
  for color in ORANGE 'a[1] ]' ''; do
    run_child 'set -u; source $LIB/colors.zsh; colorize "$COLOR" hello' COLOR="$color"
    assert_equals "$OUT" "hello" "text for the color '$color'" \
      && assert_equals "$ERR" "colorize: unknown color '$color'" \
      || return 1
  done
}

# ============================================================================
# NO_COLOR (https://no-color.org)
# ============================================================================

test_no_color_blanks_every_code() {
  run_child 'set -u; source $LIB/init.zsh
    lib_load_all colors logging
    print -r -- "[$RED$GREEN$YELLOW$BLUE$MAGENTA$CYAN$WHITE$BOLD$DIM$NC$RESET]"
    print -r -- "[${(j::)COLORS}${(j::)STYLES}${(j::)COLOR_ALIASES}]"
    colorize RED hi
    colorize SUCCESS hi
    colorize $'\''\033[35m'\'' hi
    LOG INFO hi' NO_COLOR=1
  assert_equals "$OUT" $'[]\n[]\nhi\nhi\nhi' && assert_equals "$ERR" "[INFO] hi"
}

test_an_empty_no_color_keeps_the_colors() {
  run_child 'source $LIB/colors.zsh; colorize RED hi' NO_COLOR=
  assert_equals "$OUT" $'\e[31mhi\e[0m'
}

# ============================================================================
# supports_colors() Function
# ============================================================================

# Usage: color_support_in_terminal <TERM>. Prints what supports_colors says when stdout
# is a terminal: a pseudo-terminal, whatever the test itself runs in.
# Further arguments are environment variables.
color_support_in_terminal() {
  local out
  print -r -- 'source $LIB/colors.zsh; supports_colors && print yes || print no' \
    >"$TEST_TMP_DIR/terminal.zsh"
  zmodload zsh/zpty || return 1
  zpty colors_terminal env -i PATH="${(q)PATH}" HOME="${(q)TEST_TMP_DIR}" \
    LIB="${(q)DOTFILES_DIR}/src/lib" TERM="$1" "${@:2}" \
    zsh -f "${(q)TEST_TMP_DIR}/terminal.zsh"
  zpty -r colors_terminal out
  zpty -d colors_terminal
  print -r -- "${out//[$'\r\n']/}"
}

test_supports_colors_needs_a_capable_terminal() {
  run_child 'source $LIB/colors.zsh; supports_colors && print yes || print no' \
    TERM=xterm-256color
  assert_equals "$OUT" "no" "stdout is a file" \
    && assert_equals "$(color_support_in_terminal xterm-256color)" "yes" "in a terminal" \
    && assert_equals "$(color_support_in_terminal dumb)" "no" "in a dumb terminal" \
    && assert_equals "$(color_support_in_terminal xterm-256color NO_COLOR=1)" "no" "NO_COLOR"
}

# ============================================================================
# Convenience exports
# ============================================================================

test_shorthand_variables_are_exported_with_their_codes() {
  run_child 'source $LIB/colors.zsh
    zsh -fc '\''print -rl -- "$RED" "$GREEN" "$YELLOW" "$BLUE" "$MAGENTA" "$CYAN" "$WHITE" \
      "$BOLD" "$DIM" "$NC" "$RESET"'\'
  assert_equals "$OUT" "$(printf '\033[%dm\n' 31 32 33 34 35 36 37 1 2 0 0)"
}

# ============================================================================
# Code values and load cost
# ============================================================================

test_codes_hold_a_real_escape_character() {
  local esc=$'\033'
  run_child 'source $LIB/init.zsh
    print -r -- "$RED|$BOLD|$NC|${COLORS[BG_BRIGHT_WHITE]}|$LOG_COLOR_CYAN"'
  assert_equals "$OUT" "${esc}[31m|${esc}[1m|${esc}[0m|${esc}[107m|${esc}[36m" || return
  run_child 'source $LIB/init.zsh
    print -rl -- "${(@v)COLORS}" "${(@v)STYLES}" "${(@v)COLOR_ALIASES}" "${(@v)LOG_COLORS}"'
  assert_empty "$ERR" \
    && assert_not_contains "$OUT" '\033' "every code is an escape sequence, not its source text"
}

test_help_screens_render_the_codes() {
  local script out
  for script in bugreport nvim-debug; do
    out=$(env -i PATH="$PATH" HOME="$TEST_TMP_DIR" \
      zsh -f "$DOTFILES_DIR/src/scripts/$script" --help </dev/null 2>&1)
    assert_contains "$out" $'\033[1m' "$script --help is bold" || return 1
    assert_not_contains "$out" '\033' "$script --help prints no raw escape text" || return 1
  done
}

test_loading_starts_no_process() {
  # $ZSH_SUBSHELL in the trace is above 0 for anything that ran in a subshell. An empty
  # PATH shows that loading needs no external command either.
  run_child 'setopt prompt_subst xtrace
    PS4="subshell=\$ZSH_SUBSHELL "
    path=()
    source $LIB/init.zsh || print FAILED
    unsetopt xtrace'
  assert_contains "$ERR" "subshell=0" "the trace works" \
    && assert_not_contains "$ERR" "subshell=1" "loading the library forks" \
    && assert_empty "$OUT"
}

# ============================================================================
# Run Tests
# ============================================================================

run_test_functions
run_tests
