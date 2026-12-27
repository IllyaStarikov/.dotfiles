#!/usr/bin/env zsh
# Test: the pages in doc/usage/commands name commands that the shell has, and say what they do.
#
# zshrc runs with a stand-in for every tool that aliases.zsh looks for, so that all aliases are
# defined, also those for a tool that is not installed here.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"
source "$TEST_DIR/lib/markdown.zsh"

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
# titles are. Usage: titled_rows "<title>[ | <title>]" <file>...
titled_rows() {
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
    for line in ${(f)"$(titled_rows Command "$page" | cut -f1; code_in bash <"$page")"}; do
      for word in ${(f)"$(commands_in "$line")"}; do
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
  titled_rows "Command | Directory" "$PAGES/shell.md" | while IFS=$'\t' read -r name directory; do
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
  titled_rows "Command | Opens" "$PAGES/shell.md" | while IFS=$'\t' read -r name file; do
    checked+=1
    file="${${file#\`}%\`}"
    assert_equals "${ALIASES[$name]:-}" "nvim ${file/#src\//\$DOTFILES/src/}" "$name"
  done
  assert_greater_than $checked 5 "the files should be found"
}

# Run both servers with a stand-in for Python, which writes down the address and the port.
test_servers_are_open_to_whom_the_page_says() {
  local SANDBOX STUBS name text call
  local -i checked=0
  new_sandbox docs_servers
  make_stub "$STUBS/python3" ''
  mkdir "$SANDBOX/project"
  titled_rows Command "$PAGES/shell.md" | while IFS=$'\t' read -r name text; do
    [[ "$name" == (serve|share)\ * ]] || continue
    checked+=1
    : >"$SANDBOX/log"
    sandbox_zsh -f -c 'source "$HOME/.zshenv"
      source "$HOME/.zshrc"
      cd "$HOME/project" && eval "$1"' zsh "${name%% *}"
    call="$(grep http.server "$SANDBOX/log")"
    assert_not_empty "$call" "$name should start a server" || continue
    if [[ "$call" == *" --bind 127.0.0.1 "* ]]; then
      assert_contains "$text" "this computer only" "$name"
    else
      assert_contains "$text" "whole network" "$name"
    fi
    [[ "$text" == *" on port "* ]] && assert_contains "$text" " on port ${call##* }" "$name"
  done
  assert_equals $checked 2 "the servers should be found"
}

test_aliases_run_what_the_page_says() {
  local name runs
  local -i checked=0
  titled_rows "You type | It runs" "$PAGES/modern-cli.md" | while IFS=$'\t' read -r name runs; do
    checked+=1
    assert_equals "\`${ALIASES[$name]:-}\`" "$runs" "$name"
  done
  assert_greater_than $checked 5 "the aliases should be found"
}

# Run the example in a repository whose only change is staged, and once more after another change.
test_bat_diff_shows_the_changes_that_the_page_says() {
  [[ -n "${commands[bat]}" ]] || { skip "bat is not installed"; return; }
  local SANDBOX STUBS SANDBOX_PATH="$PATH" line file
  new_sandbox docs_bat_diff
  line="$(code_in bash <"$PAGES/modern-cli.md" | grep '^bat --diff ')"
  file="${${=line}[3]}"
  assert_not_empty "$file" "the example should be found" || return
  git init -q "$SANDBOX"
  print staged >"$SANDBOX/$file"
  git -C "$SANDBOX" add "$file"
  assert_empty "$(cd "$SANDBOX" && sandbox_zsh -f -c "$line")" "bat should skip what is staged"
  print unstaged >>"$SANDBOX/$file"
  assert_contains "$(cd "$SANDBOX" && sandbox_zsh -f -c "$line")" unstaged
  assert_contains "$line" "not staged"
}

# The list of what to install by hand
test_manual_installs_are_not_installed_by_the_setup() {
  [[ -n "${commands[jq]}" ]] || { skip "jq is not installed"; return; }
  local -a by_hand=(${=$(code_in bash <"$PAGES/modern-cli.md" | sed -n 's/^brew install //p')})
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

# An alias gives its arguments to its last command, which must not be a fallback that did not run.
test_documented_aliases_keep_their_arguments() {
  local page line
  local -i checked=0
  for page in "$PAGES"/*.md; do
    for line in ${(f)"$(code_in bash <"$page" | grep -E '(^|&& *)alias ')"}; do
      checked+=1
      : >"$SANDBOX/log"
      # The stand-ins and this handler write down what they are called with.
      sandbox_zsh -f -c 'command_not_found_handler() { print -r -- "$*" >>"$STUB_LOG"; }
        unalias -a
        eval "$1"
        for name in "${(@k)aliases}"; do eval "$name one two"; done' zsh "$line"
      grep -q ' one two$' "$SANDBOX/log" \
        || fail "${page:t}: the arguments get lost, as in: $line ($(<"$SANDBOX/log"))"
    done
  done
  assert_greater_than $checked 1 "the aliases should be found"
}

# Run each command of the table in a repository that has a file for each column.
test_searches_cover_what_the_page_says() {
  local tool title command file output found
  for tool in git rg fd; do
    [[ -n "${commands[$tool]}" ]] || { skip "$tool is not installed"; return; }
  done
  local SANDBOX STUBS SANDBOX_PATH="$PATH"
  new_sandbox docs_searches
  for file in git/gitconfig git/gitignore ripgreprc; do
    ln -s "$DOTFILES_DIR/src/$file" "$SANDBOX/.${file:t}"
  done
  local project="$SANDBOX/project"
  local -A files=(
    "Ignored by Git" ignored/word.txt
    "Hidden" .hidden/word.txt
    "Binary" binary/word.txt
    "In node_modules" node_modules/word.txt
    "Behind a link" link/word.txt
    "Other case" capitals/WORD.txt
  )
  git init -q "$project"
  mkdir "$SANDBOX/elsewhere"
  ln -s ../elsewhere "$project/link"
  for file in plain/word.txt $files; do
    mkdir -p "$project/${file:h}"
    print -r -- "${file:t:r}" >"$project/$file"
  done
  print 'word\0' >"$project/$files[Binary]"
  print ignored/ >"$project/.gitignore"

  local -a titles cells
  local -i column checked=0
  while IFS=$'\t' read -rA cells; do
    (( $#titles )) || { titles=("${cells[@]}"); continue; }
    command="$cells[1]"
    output="$(cd "$project" && sandbox_zsh -f -c "source ~/.zshenv; $command")"
    # GNU grep names a binary file with a match on stderr. No other message there is a find.
    output+=$'\n'"$(sandbox_errors | grep '^grep: .*: binary file matches$')"
    assert_contains "$output" plain/word.txt "$command" || continue
    for (( column = 2; column <= $#titles; column++ )); do
      checked+=1
      title="$titles[column]"
      found=no
      [[ "$output" == *"${files[$title]:-no file for $title}"* ]] && found=yes
      assert_equals "$found" "$cells[column]" "$command, $title"
    done
  done < <(tr -d '`' <"$PAGES/tools-comparison.md" | awk -F ' *[|] *' -v OFS='\t' '
    !/^\|/ { wanted = 0 }
    / Ignored by Git / { wanted = 1 }
    wanted && !/^\| *-/ { gsub(/^\| *| *\| *$/, ""); $1 = $1; print }')
  assert_greater_than $checked 20 "the table should be found"
}

test_changed_arguments_are_errors_where_the_page_says() {
  local typed happens output
  local -a line
  local SANDBOX_PATH="$PATH"
  local -i checked=0 ran=0
  print text >"$SANDBOX/file"
  titled_rows "You type | What happens" "$PAGES/tools-comparison.md" \
    | while IFS=$'\t' read -r typed happens; do
      line=(${=typed})
      checked+=1
      assert_not_empty "${ALIASES[$line[1]]:-}" "$line[1] should be an alias" || continue
      line[1]=(${=ALIASES[$line[1]]})
      [[ "$happens" == Error* && -n "${commands[$line[1]]}" ]] || continue
      ran+=1
      output="$(cd "$SANDBOX" && sandbox_env "${line[@]}" 2>&1 </dev/null)" \
        && fail "$typed works"
      assert_match "$output" "(unexpected|invalid)" "$typed"
    done
  assert_greater_than $checked 3 "the commands should be found"
  (( ran )) || skip "none of eza, bat, procs and htop is installed"
}

test_theme_without_arguments_opens_the_picker() {
  [[ -n "${commands[jq]}" ]] || { skip "jq is not installed"; return; }
  sandbox_theme
  assert_match "$(switcher --help)" "\(no args\) +Interactive picker"
  assert_match "$(titled_rows Command "$PAGES/shell.md" \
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
  # bat ignores a name that it does not have, and prints a warning each time.
  local -a known=(${(f)"$(jq -r '.. | .bat_theme? // empty' "$DOTFILES_DIR/config/themes.json")"})
  assert_not_empty "$known" "the bat themes should be found"
  for name in ${(f)"$(grep -ohE 'BAT_THEME=("[^"]*"|[^"` ]+)' "$PAGES"/*.md)"}; do
    name="${(Q)name#*=}"
    (( ${known[(Ie)$name]} )) || fail "a page sets BAT_THEME to $name, which no theme uses"
  done
}

test_documented_variables_are_set() {
  [[ -n "${commands[jq]}" ]] || { skip "jq is not installed"; return; }
  sandbox_theme
  mkdir -p "$SANDBOX/.config/theme"
  switcher --shell dark >"$SANDBOX/.config/theme/current-theme.sh"
  local -a names=(${(f)"$(titled_rows "Variable | Description" "$PAGES/shell.md" | cut -f1)"})
  assert_greater_than ${#names} 5 "the variables should be found"
  assert_equals "$(sandbox_zsh -f -c 'source "$HOME/.zshenv"
    source "$HOME/.zshrc"
    for name in "$@"; do (( ${#${(P)name}} )) || print -r -- "$name is empty"; done' \
    zsh "${(@)names#\$}" | grep "is empty")" ""
}

run_test_functions
run_tests
