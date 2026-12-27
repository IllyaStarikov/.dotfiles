#!/usr/bin/env zsh
# Test: the pages in doc/usage/commands name commands that the shell has, and say what they do.
#
# zshrc runs with a stand-in for every tool that aliases.zsh looks for, so that all aliases are
# defined, also those for a tool that is not installed here.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

readonly PAGES="$DOTFILES_DIR/doc/usage/commands"

# Commands on the pages that are neither builtins nor defined in this repository
readonly -a INSTALLED=(
  # zsh-z defines this one after the first prompt
  z
  bat brew curl duf dust fd find fnm fzf gh git grep kill lsof procs rg sd sed trash xargs
)

typeset -A ALIASES  # name -> what it runs
typeset -A KNOWN    # every command -> 1

# Print a line for each code span in the first column of some tables: the span, a tab, and the
# second column. The tables are the ones whose first title is the given one, or whose first two
# titles are. Usage: table_rows "<title>[ | <title>]" <file>...
table_rows() {
  awk -v titles="$1" '
    FNR == 1 || !/^\|/ { row = 0 }
    !/^\|/ { next }
    {
      gsub(/\\\|/, "\001")
      split($0, cell, /[ ]*\|[ ]*/)
      if (++row == 1) wanted = (cell[2] == titles || cell[2] " | " cell[3] == titles)
      if (row < 3 || !wanted) next
      gsub("\001", "|", cell[2])
      gsub("\001", "|", cell[3])
      parts = split(cell[2], part, "`")
      for (i = 2; i <= parts; i += 2) print part[i] "\t" cell[3]
    }
  ' "${@[2,-1]}"
}

# Print the shell commands in the code blocks of a page. Usage: code_lines <file>
code_lines() {
  awk '/^```/ { code = /^```bash$/; next } code' "$1"
}

# Print the words of a command line that are the name of a command. Usage: command_words <line>
command_words() {
  local word
  local -i first=1
  for word in ${(Z+C+)1}; do
    if [[ "$word" == *'$('*')'* ]]; then
      command_words "${${word#*\$\(}%\)*}"
    elif [[ "$word" == ('|'|'||'|'&&'|';') ]]; then
      first=1
      continue
    elif (( first )) && [[ "$word" == *=* ]]; then
      continue
    elif (( first )); then
      print -r -- "${word#\\}"
    fi
    first=0
  done
}

# Fill ALIASES and KNOWN from a shell that has loaded zshrc.
load_shell() {
  new_sandbox docs_commands
  local tool kind name value
  for tool in bat colordiff curl dust duf eza fd gping htop lazygit nvim pbcopy pbpaste procs \
    rg speedtest-cli trash; do
    make_stub "$STUBS/$tool" ''
  done
  while IFS=$'\t' read -r kind name value; do
    [[ "$kind" == (alias|command) ]] || continue
    KNOWN[$name]=1
    [[ "$kind" == alias ]] && ALIASES[$name]="$value"
  done < <(sandbox_zsh -f -c 'OSTYPE=darwin24
    source "$HOME/.zshenv"
    source "$HOME/.zshrc"
    for name in "${(@k)aliases}"; do printf "alias\t%s\t%s\n" "$name" "$aliases[$name]"; done
    printf "command\t%s\n" "${(@k)functions}" "${(@k)builtins}" "${reswords[@]}"')
  for name in $INSTALLED "$DOTFILES_DIR"/src/scripts/*(N*:t); do KNOWN[$name]=1; done
  # A builtin, but no command of its own
  unset 'KNOWN[-]'
  (( ${#ALIASES} > 100 )) || fail "zshrc did not load: $(sandbox_errors)"
}
load_shell

test_documented_commands_exist() {
  local page line word
  local -i checked=0
  for page in "$PAGES"/*.md; do
    # The code blocks of tools-comparison.md show the output of commands as well.
    for line in ${(f)"$(
      table_rows Command "$page" | cut -f1
      [[ "${page:t}" == tools-comparison.md ]] || code_lines "$page"
    )"}; do
      for word in ${(f)"$(command_words "$line")"}; do
        checked+=1
        (( ${+KNOWN[$word]} )) || fail "${page:t}: there is no command $word, as in: $line"
      done
    done
  done
  assert_greater_than $checked 100 "the commands should be found"
}

test_directory_aliases_go_where_the_page_says() {
  local name directory
  local -i checked=0
  table_rows "Command | Directory" "$PAGES/shell.md" | while IFS=$'\t' read -r name directory; do
    [[ "$directory" == \`\~/*\` ]] || continue
    directory="$SANDBOX/${${directory#\`\~/}%\`}"
    mkdir -p "$directory"
    checked+=1
    assert_equals "$(sandbox_zsh -f -c 'export DOTFILES="$HOME/.dotfiles"
      source "$DOTFILES/src/zsh/aliases.zsh"
      eval "$1"
      print -r -- "$PWD"' zsh "$name")" "$directory" "$name"
  done
  assert_greater_than $checked 3 "the directories should be found"
}

test_quick_edits_open_the_file_that_the_page_says() {
  local name file
  local -i checked=0
  table_rows "Command | Opens" "$PAGES/shell.md" | while IFS=$'\t' read -r name file; do
    checked+=1
    file="${${file#\`}%\`}"
    assert_equals "${ALIASES[$name]:-}" "nvim ${file/#src\//\$DOTFILES/src/}" "$name"
  done
  assert_greater_than $checked 5 "the files should be found"
}

test_aliases_run_what_the_page_says() {
  local name runs
  local -i checked=0
  table_rows "You type | It runs" "$PAGES/modern-cli.md" | while IFS=$'\t' read -r name runs; do
    checked+=1
    assert_equals "\`${ALIASES[$name]:-}\`" "$runs" "$name"
  done
  assert_greater_than $checked 5 "the aliases should be found"
}

# The list of what to install by hand
test_manual_installs_are_not_installed_by_the_setup() {
  [[ -n "${commands[jq]}" ]] || { skip "jq is not installed"; return; }
  local -a by_hand=(${=$(code_lines "$PAGES/modern-cli.md" | sed -n 's/^brew install //p')})
  local -a by_setup=(${(f)"$(jq -r '.brew[][]' "$DOTFILES_DIR/config/packages.json")"})
  assert_not_empty "$by_hand"
  assert_not_empty "$by_setup"
  local -a both=(${by_hand:*by_setup})
  assert_empty "$both" "config/packages.json has these too"
}

test_ripgrep_config_is_the_file_that_rg_reads() {
  local output
  output="$(sandbox_zsh -f -c 'source "$HOME/.zshenv"; print -r -- "$RIPGREP_CONFIG_PATH"')"
  assert_contains "$(<"$PAGES/modern-cli.md")" "\`${output/#$SANDBOX/~}\`"
}

# Run the theme switcher without a terminal, in a private home.
switcher() {
  zsh "$DOTFILES_DIR/src/theme/switch-theme.sh" "$@" 2>&1 </dev/null
}

test_theme_arguments_exist() {
  [[ -n "${commands[jq]}" ]] || { skip "jq is not installed"; return; }
  sandbox_theme
  local help="$(switcher --help)" themes="$(switcher --list)" line word
  local -i checked=0
  for line in ${(f)"$(cat "$PAGES"/*.md | grep -oE '\btheme(-local)?( [a-z-]+)+`' | tr -d '`')"}; do
    for word in ${=line#* }; do
      checked+=1
      grep -qE -- "(^|[ ,(])$word([] ,:]|$)" <<<"$help"$'\n'"$themes" \
        || fail "the theme switcher does not know $word, as in: $line"
    done
  done
  assert_greater_than $checked 5 "the arguments should be found"
}

test_theme_without_arguments_opens_the_picker() {
  [[ -n "${commands[jq]}" ]] || { skip "jq is not installed"; return; }
  sandbox_theme
  assert_match "$(switcher --help)" "\(no args\) +Interactive picker"
  assert_match "$(table_rows Command "$PAGES/shell.md" \
    | grep "^theme"$'\t')" "[Pp]ick"
}

test_bat_themes_are_the_ones_that_theme_sets() {
  [[ -n "${commands[jq]}" ]] || { skip "jq is not installed"; return; }
  sandbox_theme
  local mode name
  for mode in light dark; do
    name="$(switcher --shell $mode | sed -n 's/^export BAT_THEME="\(.*\)"$/\1/p')"
    assert_contains "$(<"$PAGES/modern-cli.md")" "\`$name\`" "the bat theme of theme $mode"
  done
}

test_documented_variables_are_set() {
  [[ -n "${commands[jq]}" ]] || { skip "jq is not installed"; return; }
  sandbox_theme
  mkdir -p "$SANDBOX/.config/theme"
  switcher --shell dark >"$SANDBOX/.config/theme/current-theme.sh"
  local -a names=(${(f)"$(table_rows "Variable | Description" "$PAGES/shell.md" | cut -f1)"})
  assert_greater_than ${#names} 5 "the variables should be found"
  assert_equals "$(sandbox_zsh -f -c 'source "$HOME/.zshenv"
    source "$HOME/.zshrc"
    for name in "$@"; do (( ${#${(P)name}} )) || print -r -- "$name is empty"; done' \
    zsh "${(@)names#\$}" | grep "is empty")" ""
}

run_test_functions
run_tests
