#!/usr/bin/env zsh
# Unit tests for the quick reference and the tool pages in doc/usage: the commands and keys that
# they list exist and do what the page says, the settings that they show are the ones of this
# repository, and their recipes keep the files that they promise to keep.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"

setopt extended_glob

USAGE="$DOTFILES_DIR/doc/usage"
SRC="$DOTFILES_DIR/src"
TAB=$'\t'

# ---- Reading a page ----

# Print one section of a page, with its subsections. Usage: section <page> <title>
section() {
  awk -v wanted="$2" '
    /^```/ { fenced = !fenced }
    !fenced && /^#+ / {
      level = index($0, " ") - 1
      if (substr($0, level + 2) == wanted) { depth = level; next }
      if (level <= depth) { depth = 0 }
    }
    depth
  ' "$USAGE/$1"
}

# Print the lines of the fenced blocks in one language, from standard input.
code_in() {
  awk -v start='```'"$1" '/^```/ { inside = !inside; wanted = $0 == start; next } inside && wanted'
}

# Print "key<TAB>description" for each row of the tables in standard input that starts with a key.
key_rows() {
  sed -nE 's/^\| `([^`]+)` +\| (.*[^ ]) +\|$/\1'"$TAB"'\2/p'
}

# ---- Comparing meanings ----

# Set reply to the words of a text that carry meaning, in lower case and without a plural s.
words_of() {
  reply=(${=${(L)1//[^[:alpha:]]/ }})
  reply=(${(u)${reply%s}:#(the|and|for|with|new|code|all|?|??)})
}

# True when two descriptions of a key have a word in common.
share_a_word() {
  local -a reply first common
  words_of "$1"
  first=($reply)
  words_of "$2"
  common=(${first:*reply})
  (( $#common ))
}

# ---- Links ----

test_relative_links_resolve() {
  local page target
  local -i count=0
  for page in "$USAGE"/*.md "$USAGE"/{tools,workflows}/*.md; do
    grep -oE '\]\([^)]+\)|href="[^"]+"' "$page" | sed -E 's/^(\]\(|href=")//; s/[)"]$//; s/#.*//' \
      | while IFS= read -r target; do
        [[ -z "$target" || "$target" == [a-z]##:* ]] && continue
        count+=1
        [[ -e "${page:h}/$target" ]] || fail "${page#$USAGE/} links to $target"
      done
  done
  assert_greater_than $count 30 "the pages should have links"
}

# ---- Shell commands ----

# Programs that the pages may name. Everything else has to be an alias or a function of the
# shell, a shell builtin, or a script of this repository.
typeset -a PROGRAMS=(
  alacritty bat brew code duf dust eza fd fzf gh git htop journalctl kitten kitty lazygit lsof
  netstat npm nvim rg sd sudo tail tmux xargs z
)

# Start the real shell with a stand-in for each program, so that the aliases which need one are
# defined. Prints the name of each unknown command. The shell puts Homebrew first in PATH, and
# what is installed on this machine must not count.
unknown_commands() {
  sandbox_zsh -ic '
    path=(~/stubs /usr/bin /bin /usr/sbin /sbin)
    for name in "$@"; do
      whence -w -- "$name" >/dev/null || print -r -- "UNKNOWN $name"
    done
  ' shell "$@" | sed -n 's/^UNKNOWN //p'
}

test_commands_exist() {
  new_sandbox commands
  local SANDBOX_PATH="$STUBS:$SYSTEM_PATH"
  local page line program unknown
  for program in $PROGRAMS; do
    make_stub "$STUBS/$program" ''
  done
  for program in "$SRC"/scripts/*(N.x); do
    make_stub "$STUBS/${program:t}" ''
  done

  local -a names cells
  for page in README.md reference.md tools/{README,git,kitty}.md; do
    names=()
    while IFS= read -r line; do
      line="${line%%[[:blank:]]#\#*}"
      # The quick references put several commands in one line, with two blanks or more between.
      cells=("${(@s:  :)line}")
      # Neovim commands and keys are checked elsewhere.
      cells=(${${cells##[[:blank:]]#}:#(:*|\<*|C-*)})
      names+=(${${cells%%[[:blank:]]*}:#(EOF|\#*|)})
    done < <(code_in bash <"$USAGE/$page")
    assert_greater_than $#names 2 "$page should have commands"
    unknown="$(unknown_commands ${(u)names})"
    assert_empty "$unknown" "$page names commands that do not exist"
  done
}

test_theme_arguments_exist() {
  if ! command -v jq >/dev/null 2>&1; then
    skip "jq is not installed"
    return
  fi
  local help line argument
  local -a words
  help="$(
    sandbox_theme
    zsh "$SRC/theme/switch-theme.sh" --help
  )"
  local -i count=0
  grep -hE '^theme( |$)' "$USAGE"/*.md "$USAGE"/tools/*.md | while IFS= read -r line; do
    count+=1
    words=(${=line%%\#*})
    argument="${words[2]:-}"
    if [[ -n "$argument" ]]; then
      [[ "$help" == *[[:space:]]"$argument"[[:space:],]* ]] || fail "unknown argument: $line"
    else
      # On a terminal, the bare command opens the picker and does not follow the system.
      [[ "$line" == *[Pp]ick* ]] || fail "theme without an argument opens a picker: $line"
    fi
  done
  assert_greater_than $count 5 "the pages should show the theme command"
}

test_neovim_recovery_keeps_what_cannot_be_downloaded() {
  new_sandbox recovery
  local data="$SANDBOX/.local/share/nvim" recipe
  mkdir -p "$data"/{lazy,undo,scratch,sessions}
  touch "$data"/{lazy/plugin,undo/file,scratch/note,sessions/project}

  recipe="$(section reference.md Recovery | code_in bash \
    | awk '/^$/ { found = 0 } /^# .*Neovim/ { found = 1 } found && !/^#/')"
  assert_contains "$recipe" "nvim" "the recipe should be found"
  # sandbox_zsh runs this with the sandbox as its home directory. A function stands in for
  # Neovim, because the shell puts Homebrew first in PATH.
  sandbox_zsh -ic "nvim() { : }; eval ${(q)recipe}" >/dev/null

  [[ ! -e "$data/lazy" ]] || fail "the plugins should be removed, to get them again"
  assert_file_exists "$data/undo/file"
  assert_file_exists "$data/scratch/note"
  assert_file_exists "$data/sessions/project"
}

# ---- Neovim keys ----

# Print "key<TAB>action" for the keys in KEYMAPS.md. unit/nvim/keymaps_doc_test.zsh compares
# that file with the mappings of a running Neovim. Sections of a prefix omit it in their keys.
neovim_keys() {
  awk -F ' *[|] *' -v OFS='\t' '
    /^#/ { prefix = match($0, /<leader>[a-z]+/) ? substr($0, RSTART + 8, RLENGTH - 8) : "" }
    /^[|] `/ {
      gsub(/\\[|]/, "PIPE")
      parts = split($2, part, "`")
      for (i = 2; i <= parts; i += 2) {
        key = part[i]
        if (prefix != "" && index(key, prefix) == 1) key = "<leader>" key
        print key, $3
      }
    }
  ' "$SRC/neovim/keymaps/KEYMAPS.md"
}

# Check "key<TAB>description" lines from standard input against the keys of Neovim.
# Usage: check_neovim_keys <where>
check_neovim_keys() {
  local key text action
  local -i count=0
  local -A actions=()
  while IFS=$TAB read -r key action; do
    actions[$key]+=" $action"
  done < <(neovim_keys)
  assert_greater_than $#actions 100 "KEYMAPS.md should be read" || return

  while IFS=$TAB read -r key text; do
    count+=1
    if (( ! ${+actions[$key]} )); then
      fail "$1: $key is not a key of its own"
    elif ! share_a_word "$text" "$actions[$key]"; then
      fail "$1: $key is '${actions[$key]# }', not '$text'"
    elif [[ " $text " == *[^[:alpha:]]AI[^[:alpha:]]* && $key != \<leader\>[am]* ]]; then
      fail "$1: $key has nothing to do with AI: '$text'"
    fi
  done
  assert_greater_than $count 0 "$1 should list keys"
}

# Print "key<TAB>description" for each leader key in standard input: the text after the key, up to
# the next column, or the text before it when the key comes last.
leader_keys() {
  awk -v OFS='\t' '
    match($0, /<leader>[^ `]+/) {
      key = substr($0, RSTART, RLENGTH)
      before = substr($0, 1, RSTART - 1)
      text = substr($0, RSTART + RLENGTH)
      sub(/^[ |#"`]+/, "", text)
      sub(/  .*/, "", text)
      print key, (text == "" ? before : text)
    }
  '
}

test_quick_reference_keys_do_what_the_page_says() {
  check_neovim_keys README.md < <(leader_keys <"$USAGE/README.md")
  check_neovim_keys reference.md < <(section reference.md "Neovim Essentials" \
    | sed -nE 's/^`([^`]+)` +(.*)$/\1'"$TAB"'\2/p')
}

test_neovim_page_git_and_ai_keys_do_what_the_page_says() {
  check_neovim_keys "tools/neovim.md, Gitsigns" \
    < <(section tools/neovim.md Gitsigns | key_rows)
  check_neovim_keys "tools/neovim.md, CodeCompanion" \
    < <(section tools/neovim.md CodeCompanion | leader_keys | sed 's/$/ (AI)/')
  check_neovim_keys "workflows/features.md, AI Assistance" \
    < <(section workflows/features.md "AI Assistance" | leader_keys | sed 's/$/ (AI)/')
}

# ---- tmux keys ----

test_quick_reference_tmux_keys_are_bound() {
  if ! command -v tmux >/dev/null 2>&1; then
    skip "tmux is not installed"
    return
  fi
  new_tmux_sandbox
  HOME="$TMUX_SANDBOX" XDG_CONFIG_HOME="$TMUX_SANDBOX" sandbox_tmux -f "$SRC/tmux.conf" \
    new-session -d
  local page key
  local -a table
  local -i count=0
  for page in README.md reference.md; do
    # Keys that follow the prefix, and the keys of the panes section that do not.
    {
      grep -oE 'C-a [^ `]+' "$USAGE/$page"
      section "$page" Panes | grep -oE '`C-[^a `][^`]*`' | tr -d '`'
    } | while IFS= read -r key; do
      count+=1
      table=(root "$key")
      [[ "$key" == "C-a "* ]] && table=(prefix "${key#C-a }")
      # h/j/k/l stands for four keys.
      [[ "$table[2]" == *?/?* ]] && table[2]="${table[2]%%/*}"
      sandbox_tmux list-keys -T $table >/dev/null 2>&1 || fail "$page: tmux does not bind $key"
    done
  done
  stop_tmux_sandbox
  assert_greater_than $count 10 "the pages should list tmux keys"
}

# ---- git ----

# The dotfiles of the sandbox are a copy, linked into its home as symlinks.sh does it.
test_git_recipes_leave_the_tracked_files_alone() {
  local box="${TEST_TMP_DIR:A}/git_recipes"
  local home="$box/home" tracked="$box/dotfiles/src/git" heading recipe output
  rm -rf "$box"
  mkdir -p "$home" "${tracked:h}" "$box/project"
  cp -R "$SRC/git" "$tracked"
  ln -s "$tracked/gitconfig" "$home/.gitconfig"
  ln -s "$tracked/gitignore" "$home/.gitignore"
  local -a sandboxed=(
    env -i "HOME=$home" "PATH=$PATH" "GIT_CONFIG_NOSYSTEM=1" "GIT_CEILING_DIRECTORIES=$box"
  )
  (
    cd "$box/project" || exit 1
    $sandboxed git init -q || exit 1
    mkdir -p .git/hooks
    ln -sf "$tracked/pre-commit-hook" .git/hooks/pre-commit
    for heading in "Core Configuration" "Configuration Tips"; do
      recipe="$(section tools/git.md "$heading" | code_in bash)"
      [[ -n "$recipe" ]] || { echo "no recipe in $heading"; exit 1; }
      output="$($sandboxed "$ZSH_BIN" -f -e -c "$recipe" 2>&1)" || {
        echo "$heading: $output"
        exit 1
      }
    done
  ) || fail "the recipes should run"

  assert_empty "$(diff -r "$SRC/git" "$tracked")" "a recipe changes the tracked files"
  local email
  email="$(section tools/git.md "Core Configuration" | sed -nE 's/.*user\.email "([^"]+)".*/\1/p')"
  assert_not_empty "$email" "the page should show how to set an email address"
  assert_equals "$(cd "$box/project" && $sandboxed git config user.email)" "$email"
}

test_git_settings_are_those_of_the_gitconfig() {
  local key value actual
  local -i count=0
  section tools/git.md "Core Configuration" | key_rows | while IFS=$TAB read -r key value; do
    count+=1
    actual="$(git config -f "$SRC/git/gitconfig" "$key")"
    assert_not_empty "$actual" "gitconfig should set $key"
    # A value in backticks is meant literally.
    [[ "$value" == \`*\` ]] && assert_equals "$actual" "${value//\`/}" "$key"
  done
  assert_greater_than $count 5 "the page should list settings"
}

# ---- Terminals ----

# Print the settings of a kitty config from standard input with one blank after the name.
kitty_settings() {
  sed -nE 's/^([a-z_]+) +(.*[^ ]) *$/\1 \2/p'
}

test_kitty_settings_are_those_of_the_config() {
  local shown wrong
  shown="$(section tools/kitty.md Configuration | code_in conf | kitty_settings)"
  assert_contains "$shown" "font_size " "the page should show settings"
  wrong="$(grep -vxFf <(kitty_settings <"$SRC/kitty/kitty.conf") <<<"$shown")"
  assert_empty "$wrong" "kitty.conf has other values"
}

# Set reply to the keys that one cell of a table stands for, in the spelling of kitty.conf:
# Cmd+1-3 is cmd+1, cmd+2 and cmd+3, and Cmd+Alt+H/J is cmd+alt+h and cmd+alt+j.
kitty_keys() {
  local cell="${${(L)1// /}//pg/page_}" base last
  cell="${cell//page_dn/page_down}"
  base="${cell%[+>]*}${${cell#${cell%[+>]*}}[1]}"
  last="${cell#$base}"
  if [[ "$last" == <->-<-> ]]; then
    reply=($base{${last%-*}..${last#*-}})
  else
    reply=($base${^${(s:/:)last}})
  fi
}

test_kitty_shortcuts_do_what_the_page_says() {
  local cell text key action
  local -A actions=()
  local -a reply
  local -i count=0
  sed -nE 's/^map ([^ ]+) +(.*)$/\1 \2/p' "$SRC/kitty/kitty.conf" | while read -r key action; do
    # A number above the number of tabs stands for the last one.
    [[ "$action" == "goto_tab 99" ]] && action=last
    actions[$key]="${action//_/ }"
  done
  key_rows <"$USAGE/tools/kitty.md" | grep -E '^(Cmd|Ctrl|Shift|Alt)' \
    | while IFS=$TAB read -r cell text; do
      kitty_keys "$cell"
      for key in $reply; do
        count+=1
        if (( ! ${+actions[$key]} )); then
          fail "kitty.conf does not map $key"
        elif ! share_a_word "$text" "$actions[$key]"; then
          fail "$key is '$actions[$key]', not '$text'"
        fi
      done
    done
  assert_greater_than $count 20 "the page should list shortcuts"
}

test_kitty_options_exist() {
  if ! command -v kitty >/dev/null 2>&1; then
    skip "kitty is not installed"
    return
  fi
  local help option
  local -a options
  help="$(kitty --help 2>/dev/null | sed "s/$(printf '\033')\[[0-9;:]*m//g")"
  options=(${(uf)"$(grep -oE 'kitty --[a-z-]+' "$USAGE/tools/kitty.md" | sed 's/kitty //')"})
  assert_greater_than $#options 1 "the page should show options"
  for option in $options; do
    [[ "$help" == *[[:space:]]"$option"[[:space:],=\[]* ]] || fail "kitty has no option $option"
  done
}

# Print "section.name = value" for each setting of a simple TOML file from standard input.
toml_settings() {
  awk '
    /^\[/ { gsub(/[][]/, ""); section = $1; next }
    /^[a-z_]+ *= / {
      sub(/ +#.*$/, "")
      name = $1
      sub(/^[^=]*= */, "")
      print section "." name " = " $0
    }
  '
}

test_alacritty_settings_are_those_of_the_config() {
  local shown wrong
  shown="$(section tools/alacritty.md "Key Settings" | code_in toml | toml_settings)"
  assert_contains "$shown" "font.size = " "the page should show settings"
  wrong="$(grep -vxFf <(toml_settings <"$SRC/alacritty.toml") <<<"$shown")"
  assert_empty "$wrong" "alacritty.toml has other values"
}

# Alacritty's own tabs are not used: Cmd+T makes a window, and the tab keys drive tmux.
test_alacritty_tab_keys_are_those_of_the_config() {
  local key text name mods value
  local -A bindings=()
  local -i count=0
  awk -v OFS='\t' '
    /^\[/ { if (key) print key, mods, value; key = mods = value = "" }
    /^key = / { gsub(/"/, "", $3); key = $3 }
    /^mods = / { gsub(/"/, "", $3); mods = $3 }
    /^(action|chars) = / { value = $0 }
    END { if (key) print key, mods, value }
  ' "$SRC/alacritty.toml" | while IFS=$TAB read -r key mods value; do
    bindings[$mods+$key]="$value"
  done
  section tools/alacritty.md Tabs | key_rows | while IFS=$TAB read -r key text; do
    count+=1
    name="${${key/#Cmd+Shift+/Command|Shift+}/#Cmd+/Command+}"
    value="${bindings[$name]:-}"
    case "$value" in
      *CreateNewWindow*) assert_contains "$text" "window" "$key" ;;
      *'\u0001n'*) assert_contains "$text" "ext tmux window" "$key" ;;
      *'\u0001p'*) assert_contains "$text" "revious tmux window" "$key" ;;
      *) fail "alacritty.toml has no such key: $key ($text)" ;;
    esac
  done
  assert_greater_than $count 2 "the page should list keys"
}

trap stop_tmux_sandbox EXIT
run_test_functions
run_tests
