#!/usr/bin/env zsh
# Unit tests for colors.zsh library

# Get the test directory path
TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

# Set up test environment
export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

# Test framework
source "${TEST_DIR}/lib/test_helpers.zsh"

# Source the library under test, with colors even when the test run has them off
unset NO_COLOR
source "${DOTFILES_DIR}/src/lib/colors.zsh"

# Run code in a clean zsh, in a script file as the callers do. None of the variables and
# functions of this process reach it. The code finds the library in $LIB.
run_child() {
  print -r -- "$1" >"$TEST_TMP_DIR/child.zsh"
  env -i PATH="$PATH" HOME="$TEST_TMP_DIR" LIB="$DOTFILES_DIR/src/lib" "${@:2}" \
    zsh -f "$TEST_TMP_DIR/child.zsh" </dev/null
}

# ============================================================================
# Color Constants
# ============================================================================

test_colors_assoc_array_defined() {
  test_case "COLORS associative array is defined"
  if (( ${+COLORS} )); then
    pass
  else
    fail "COLORS not defined"
  fi
}

test_colors_basic_foreground() {
  test_case "COLORS contains basic foreground colors"
  local missing=()
  for c in BLACK RED GREEN YELLOW BLUE MAGENTA CYAN WHITE; do
    [[ -z "${COLORS[$c]:-}" ]] && missing+=("$c")
  done
  if (( ${#missing[@]} == 0 )); then
    pass
  else
    fail "Missing foreground colors: ${missing[*]}"
  fi
}

test_colors_bright_foreground() {
  test_case "COLORS contains bright foreground colors"
  local missing=()
  for c in BRIGHT_BLACK BRIGHT_RED BRIGHT_GREEN BRIGHT_YELLOW \
    BRIGHT_BLUE BRIGHT_MAGENTA BRIGHT_CYAN BRIGHT_WHITE; do
    [[ -z "${COLORS[$c]:-}" ]] && missing+=("$c")
  done
  if (( ${#missing[@]} == 0 )); then
    pass
  else
    fail "Missing bright foreground colors: ${missing[*]}"
  fi
}

test_colors_background() {
  test_case "COLORS contains background colors"
  local missing=()
  for c in BG_BLACK BG_RED BG_GREEN BG_YELLOW BG_BLUE BG_MAGENTA BG_CYAN BG_WHITE; do
    [[ -z "${COLORS[$c]:-}" ]] && missing+=("$c")
  done
  if (( ${#missing[@]} == 0 )); then
    pass
  else
    fail "Missing background colors: ${missing[*]}"
  fi
}

test_styles_assoc_array_defined() {
  test_case "STYLES associative array is defined"
  if (( ${+STYLES} )); then
    pass
  else
    fail "STYLES not defined"
  fi
}

test_styles_essential() {
  test_case "STYLES contains essential text styles"
  local missing=()
  for s in RESET BOLD DIM ITALIC UNDERLINE; do
    [[ -z "${STYLES[$s]:-}" ]] && missing+=("$s")
  done
  if (( ${#missing[@]} == 0 )); then
    pass
  else
    fail "Missing styles: ${missing[*]}"
  fi
}

# ============================================================================
# colorize() Function
# ============================================================================

test_colorize_wraps_text_in_the_color() {
  local out
  out=$(run_child 'source $LIB/colors.zsh
    colorize RED hello world
    colorize SUCCESS hello
    colorize $'\''\033[35m'\'' hello
    colorize '\''\033[35m'\'' hello' 2>&1)
  assert_equals "$out" $'\e[31mhello world\e[0m
\e[32mhello\e[0m
\e[35mhello\e[0m
\e[35mhello\e[0m'
}

test_colorize_reports_an_unknown_color_and_prints_plain_text() {
  local out color
  for color in ORANGE 'a[1] ]' ''; do
    out=$(run_child 'set -u; source $LIB/colors.zsh
      colorize "$COLOR" hello 2>$HOME/colorize.err' COLOR="$color")
    assert_equals "$out" "hello" "text for the color '$color'" \
      && assert_equals "$(<"$TEST_TMP_DIR/colorize.err")" "colorize: unknown color '$color'" \
      || return 1
  done
}

# ============================================================================
# NO_COLOR (https://no-color.org)
# ============================================================================

test_no_color_blanks_every_code() {
  local out
  out=$(run_child 'set -u; source $LIB/init.zsh
    lib_load_all colors logging
    print -r -- "[$RED$GREEN$YELLOW$BLUE$MAGENTA$CYAN$WHITE$BOLD$DIM$NC$RESET]"
    print -r -- "[${(j::)COLORS}${(j::)STYLES}${(j::)COLOR_ALIASES}]"
    colorize RED hi
    colorize SUCCESS hi
    colorize $'\''\033[35m'\'' hi
    LOG INFO hi' NO_COLOR=1 2>&1)
  assert_equals "$out" $'[]\n[]\nhi\nhi\nhi\n[INFO] hi'
}

test_an_empty_no_color_keeps_the_colors() {
  assert_equals "$(run_child 'source $LIB/colors.zsh; colorize RED hi' NO_COLOR=)" \
    $'\e[31mhi\e[0m'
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
  local piped
  piped=$(run_child 'source $LIB/colors.zsh; supports_colors && print yes || print no' \
    TERM=xterm-256color)
  assert_equals "$piped" "no" "stdout is a pipe" \
    && assert_equals "$(color_support_in_terminal xterm-256color)" "yes" "in a terminal" \
    && assert_equals "$(color_support_in_terminal dumb)" "no" "in a dumb terminal" \
    && assert_equals "$(color_support_in_terminal xterm-256color NO_COLOR=1)" "no" "NO_COLOR"
}

# ============================================================================
# Convenience exports
# ============================================================================

test_shorthand_variables_are_exported_with_their_codes() {
  local out
  out=$(run_child 'source $LIB/colors.zsh
    zsh -fc '\''print -rl -- "$RED" "$GREEN" "$YELLOW" "$BLUE" "$MAGENTA" "$CYAN" "$WHITE" \
      "$BOLD" "$DIM" "$NC" "$RESET"'\')
  assert_equals "$out" "$(printf '\033[%dm\n' 31 32 33 34 35 36 37 1 2 0 0)"
}

# ============================================================================
# Code values and load cost
# ============================================================================

test_codes_hold_a_real_escape_character() {
  local out esc=$'\033'
  out=$(run_child 'source $LIB/init.zsh
    print -r -- "$RED|$BOLD|$NC|${COLORS[BG_BRIGHT_WHITE]}|$LOG_COLOR_CYAN"')
  assert_equals "$out" "${esc}[31m|${esc}[1m|${esc}[0m|${esc}[107m|${esc}[36m" \
    && out=$(run_child 'source $LIB/init.zsh
      print -rl -- "${(@v)COLORS}" "${(@v)STYLES}" "${(@v)COLOR_ALIASES}" "${(@v)LOG_COLORS}"') \
    && assert_not_contains "$out" '\033' "every code is an escape sequence, not its source text"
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
  local out
  # $ZSH_SUBSHELL in the trace is above 0 for anything that ran in a subshell. An empty
  # PATH shows that loading needs no external command either.
  out=$(run_child 'setopt prompt_subst xtrace
    PS4="subshell=\$ZSH_SUBSHELL "
    path=()
    source $LIB/init.zsh || print FAILED
    unsetopt xtrace' 2>&1)
  assert_contains "$out" "subshell=0" "the trace works" \
    && assert_not_contains "$out" "subshell=1" "loading the library forks" \
    && assert_not_contains "$out" "FAILED"
}

# ============================================================================
# Run Tests
# ============================================================================

run_test_functions
run_tests
