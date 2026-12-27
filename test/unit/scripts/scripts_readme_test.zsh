#!/usr/bin/env zsh
# src/scripts/README.md describes the scripts as they are: each one has a row in
# the table, and the examples use options that the scripts have.

export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"
source "$TEST_DIR/lib/test_helpers.zsh"

SCRIPTS_DIR="$DOTFILES_DIR/src/scripts"
README="$SCRIPTS_DIR/README.md"

export PYENV_ROOT="${PYENV_ROOT:-$HOME/.pyenv}"
sandbox_theme # a private HOME, although nothing here runs more than --help
export ZDOTDIR="$HOME"

# The commands that the README shows, and the file behind each one
typeset -A COMMANDS=(update "$DOTFILES_DIR/src/setup/update.sh")
for script in "$SCRIPTS_DIR"/*(-.x); do
  [[ "${script:t}" == common.sh ]] || COMMANDS[${script:t}]="$script"
done

# Print the lines of the code blocks, without comments
code_lines() {
  awk '/^```/ { inside = !inside; next } inside { sub(/ *#.*/, ""); if ($0 != "") print }' "$README"
}

# Print the names in the first column of the table of scripts
table_names() {
  sed -n 's/^| \*\*\([^*]*\)\*\* .*/\1/p' "$README"
}

test_the_table_lists_every_script() {
  local -a names=("${(@f)$(table_names)}") expected=("${(@k)COMMANDS:#update}" common.sh)
  assert_equals "${(j: :)${(@o)names}}" "${(j: :)${(@o)expected}}"
}

test_the_examples_use_options_that_exist() {
  local line option help
  local -a words options help_call
  local -i checked=0

  while IFS= read -r line; do
    words=(${=line%% -- *})
    options=(${(M)words:#-*})
    [[ -n "${COMMANDS[$words[1]]:-}" ]] && (( $#options )) || continue

    help_call=("${COMMANDS[$words[1]]}")
    # Each disp subcommand has its own help
    [[ "$words[1]" == disp && "$words[2]" != -* ]] && help_call+=("$words[2]")
    help="$("${help_call[@]}" --help 2>&1 </dev/null)"

    for option in $options; do
      print -r -- "$help" | grep -qE -e "(^|[^[:alnum:]-])$option([^[:alnum:]-]|\$)" \
        || fail "'$line': $words[1] --help does not list $option"
      ((checked += 1))
    done
  done < <(code_lines)

  assert_greater_than "$checked" 5 "The README should have examples with options"
}

# Fail for each word that the README does not show after a command.
# Usage: assert_shown <command> <word>...
assert_shown() {
  local command="$1" word
  shift
  assert_not_empty "$*" "$command --help should list something to look for"
  for word in "$@"; do
    code_lines | grep -qE -e "^$command $word *\$" || fail "'$command $word' is not shown"
  done
}

test_the_examples_show_every_mode_of_tmux_utils() {
  # The first line of the help is "Usage: <path> {cpu|memory|...}"
  local modes="$("${COMMANDS[tmux-utils]}" --help 2>&1 | sed -n 's/^Usage: .*{\(.*\)}.*/\1/p')"
  assert_shown tmux-utils ${(s:|:)modes}
}

test_the_examples_show_what_update_can_leave_out_or_add() {
  local options="$("${COMMANDS[update]}" --help | grep -oE -e '^  --[a-z-]+')"
  assert_shown update ${=options}
}

# The file to check when a theme does not switch has to say something about the last switch
test_the_advice_for_a_failed_theme_switch_names_a_useful_file() {
  local advice="$(grep -F '**theme not switching**' "$README")" output
  local file="${(e)${advice#*\`}%%\`*}"
  output="$("${COMMANDS[theme]}" tokyonight_day 2>&1 </dev/null)"
  assert_contains "$(<"$file")" tokyonight_day "'$file' does not name the theme: $output"
}

test_the_test_commands_match_test_files() {
  local line name
  local -a files names=()
  for line in "${(@f)$(code_lines | grep '^\./test/runner\.zsh ')}"; do
    names+=(${${=line#* }:#-*})
  done
  assert_not_empty "$names"
  for name in $names; do
    files=("$DOTFILES_DIR/test"/**/$name*(N))
    (( $#files )) || fail "No test file matches $name"
  done
}

run_test_functions
run_tests
