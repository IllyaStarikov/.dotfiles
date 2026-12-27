#!/usr/bin/env zsh
# Unit tests for the quick reference, the tool pages and the workflows in doc/usage: the commands
# and keys that they list exist and do what the page says, the settings that they show are the
# ones of this repository, and their recipes keep the files that they promise to keep. The code
# blocks of all pages in doc end where they should.
# unit/nvim/usage_pages_test.zsh checks the commands of Neovim, which need its plugins.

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

# Print each command of the shell code in standard input in one line: with its continuation lines
# and the rest of a text in double quotes, without the lines of a here-document.
whole_commands() {
  awk '
    heredoc != "" { if ($0 == heredoc) heredoc = ""; next }
    {
      if (line != "") sub(/^[ \t]+/, "")
      line = line (line != "" && $0 != "" ? " " : "") $0
      if (sub(/ *\\$/, "", line)) next
      quotes = line
      if (gsub(/"/, "", quotes) % 2) next
      if (match(line, /<< *[^A-Z]?[A-Z]+/)) {
        heredoc = substr(line, RSTART, RLENGTH)
        gsub(/[^A-Z]/, "", heredoc)
      }
      print line
      line = ""
    }
    END { if (line heredoc != "") print "unfinished: " line heredoc }
  '
}

# Print "key<TAB>description" for each row of the tables in standard input that starts with a key.
# A table writes the key | as \|.
key_rows() {
  sed -nE 's/^\| `([^`]+)` +\| (.*[^ ]) +\|$/\1'"$TAB"'\2/p' | sed 's/\\|/|/g'
}

# ---- Comparing meanings ----

# Set reply to the words of a text that carry meaning, in lower case and without a plural s.
words_of() {
  reply=(${=${(L)1//[^[:alpha:]]/ }})
  reply=(${(u)${reply%s}:#(the|and|for|with|new|code|all|?|??)})
}

# Set REPLY to the number of words that two descriptions of a key have in common.
count_common_words() {
  local -a reply first common
  words_of "$1"
  first=($reply)
  words_of "$2"
  common=(${first:*reply})
  REPLY=$#common
}

# True when two descriptions of a key have a word in common.
share_a_word() {
  local REPLY
  count_common_words "$1" "$2"
  (( REPLY ))
}

# ---- Code blocks ----

# A fence ends a block when it is at least as long as the one that started it and has no language.
# Four backticks are for an example that has code blocks itself. Without a language and with a
# heading inside, they are a fence that was meant to end the example, and hide a part of the page.
test_code_blocks_end_where_they_should() {
  local -a pages=("$DOTFILES_DIR"/doc/**/*.md)
  assert_greater_than $#pages 30 "the pages should be found"
  assert_empty "$(awk '
    function check_end() { if (fence) print place " does not end" }
    FNR == 1 { check_end(); fence = 0 }
    {
      size = info = ""
      if (match($0, /^ *```+/)) {
        info = substr($0, RSTART + RLENGTH)
        gsub(/ /, "", info)
        size = RLENGTH - index($0, "`") + 1
      }
    }
    !fence && size && info !~ /`/ {
      fence = size
      language = info
      place = "the code block at " FILENAME ":" FNR
      next
    }
    fence && size >= fence && info == "" { fence = 0 }
    fence > 3 && language == "" && /^#+ / { print place " contains the heading " $0 }
    END { check_end() }
  ' $pages)"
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

test_indexes_link_every_page() {
  local page name
  local -i count=0
  for page in "$USAGE"/*/*.md~*/README.md; do
    count+=1
    name="${page#$USAGE/}"
    grep -qF "](${page:t}" "${page:h}/README.md" || fail "${name:h}/README.md does not link $name"
    grep -qF "]($name" "$USAGE/README.md" || fail "README.md does not link $name"
  done
  assert_greater_than $count 12 "the pages should be found"
}

# ---- Shell commands ----

# Programs that the pages may name, whether or not this machine has them. Everything else has to
# be an alias or a function of the shell, a shell builtin, or a script of this repository.
typeset -a PROGRAMS=(
  alacritty bat brew code curl dig duf dust eza fd fnm fzf gh git htop journalctl kitten kitty
  lazygit less lsof make nc netstat npm nslookup nvim open procs rg sd sudo tail telnet tmux
  tmuxinator wezterm xargs z
)

# More of them, without a stand-in: the shell may need the real ones to start.
typeset -a SYSTEM_PROGRAMS=(chmod cp diff env grep head mkdir printenv rm sed sort whoami)

# Tools that the projects in the examples of the workflows use, whether or not this repository
# installs them.
typeset -a PROJECT_TOOLS=(
  bandit black eslint heroku kernprof mitmproxy mypy node playwright prettier psql pytest
  pytest-watch python ruff sphinx-build tsc
)

# The options of zsh-z, which the shell loads as z
typeset -a Z_OPTIONS=(--add --help -c -e -h -l -r -t -x -xR)

# Print the names of the commands in a line of shell code.
commands_in() {
  local word part
  local -a parts
  local -i first=1
  for word in ${(Z+C+)1}; do
    # Also those in each $( ) of the word. The text before the first one is not a command.
    parts=("${(@s:$(:)word}")
    for part in ${parts[2,-1]}; do
      commands_in "${part%\)*}"
    done
    if [[ "$word" == ('|'|'||'|'&&'|';') ]]; then
      first=1
    elif (( first )) && [[ "$word" != [[:alnum:]_]##=* ]]; then
      print -r -- "$word"
      first=0
    fi
  done
}

# Print the name of each unknown command. The caller has made a stand-in for each program, so
# that the shell defines the aliases which need one. What is installed on this machine must not
# count, neither as a command nor as the reason for an alias: zshenv puts Homebrew and others
# first in PATH, and this takes them out again before it reads zshrc.
unknown_commands() {
  sandbox_zsh -f -ic '
    given=($path)
    source ~/.zshenv
    path=($given)
    source ~/.zshrc
    path=(~/stubs)
    for name in "$@"; do
      whence -w -- "$name" >/dev/null || print -r -- "UNKNOWN $name"
    done
  ' shell ${@:|SYSTEM_PROGRAMS} | sed -n 's/^UNKNOWN //p'
}

test_commands_in_substitutions_are_found() {
  local -a names
  names=($(commands_in 'one "$(two -x | three)" && four --a="$(five) $(six $(seven) | eight)"'))
  assert_equals "$names" "one two three four five six seven eight"
}

# Otherwise a page is correct on this machine and wrong on the next.
test_what_is_installed_here_does_not_count() {
  new_sandbox installed_here
  local SANDBOX_PATH="$STUBS:$SYSTEM_PATH" without
  assert_equals "$(unknown_commands awk)" awk "a program of the system that is not in a list"
  # The shell has an alias haskell where it finds ghci.
  without="$(unknown_commands haskell)"
  make_stub "$SANDBOX/.local/bin/ghci" ''
  assert_equals "$(unknown_commands haskell)" "$without" "an alias for an installed program"
}

test_commands_exist() {
  new_sandbox commands
  local SANDBOX_PATH="$STUBS:$SYSTEM_PATH"
  local page line program unknown
  for program in $PROGRAMS $PROJECT_TOOLS; do
    make_stub "$STUBS/$program" ''
  done
  for program in "$SRC"/scripts/*(N.x); do
    make_stub "$STUBS/${program:t}" ''
  done

  local -a names cells
  for page in README.md reference.md \
    tools/{README,alacritty,git,kitty,neovim,tmux,wezterm}.md \
    workflows/{README,daily,debugging,features,review}.md; do
    names=()
    while IFS= read -r line; do
      line="${line%%[[:blank:]]#\#*}"
      # The quick references put several commands in one line, with two blanks or more between.
      cells=("${(@s:  :)line}")
      # Neovim commands and keys are checked elsewhere.
      cells=(${${cells##[[:blank:]]#}:#(:*|\<*|C-*|EOF|)})
      for line in $cells; do names+=($(commands_in "$line")); done
    done < <(code_in bash <"$USAGE/$page" | whole_commands)
    assert_greater_than $#names 2 "$page should have commands"
    unknown="$(unknown_commands ${(u)names})"
    assert_empty "$unknown" "$page names commands that neither the shell nor PROGRAMS has"
  done
}

test_edit_commands_exist() {
  new_sandbox edit_commands
  local SANDBOX_PATH="$STUBS:$SYSTEM_PATH"
  make_stub "$STUBS/nvim" ''
  local -a commands=(${(f)"$(section README.md "Configuration Files" \
    | sed -nE 's/^\| [^`]*`[^`]+` +\| `([^` ]+)[^`]*` +\|$/\1/p')"})
  assert_greater_than $#commands 4 "the page should list commands"
  assert_empty "$(unknown_commands ${(u)commands})"
}

# zsh-z prints its usage for any other option, also for a dash alone, and stays in the directory.
test_z_options_exist() {
  local line word
  local -a pages=("$USAGE"/**/*.md)
  local -i count=0
  {
    # The quick references put several commands in one line.
    code_in bash < <(cat $pages) | awk '{ for (i = split($0, cell, /  +/); i; i--) print cell[i] }'
    grep -hoE '`z [^`]+`' $pages | tr -d '`'
  } | grep '^z ' | while IFS= read -r line; do
    count+=1
    for word in ${(M)${(Z+C+)line}:#-*}; do
      (( ${Z_OPTIONS[(Ie)$word]} )) || fail "z has no option $word, as in: $line"
    done
  done
  assert_greater_than $count 5 "the pages should use z"
}

# The other project has a stash too: the recipe must not apply that one.
test_switching_projects_restores_the_work() {
  local plugin="${XDG_DATA_HOME:-$HOME/.local/share}/zinit/plugins/agkozak---zsh-z"
  if [[ ! -f "$plugin/zsh-z.plugin.zsh" ]]; then
    skip "zsh-z is not installed"
    return
  fi
  new_sandbox projects
  local name recipe leave
  sandbox_env git config --global user.name "Test User"
  sandbox_env git config --global user.email test@example.com
  for name in myproject other-project; do
    mkdir -p "$SANDBOX/$name/src"
    print old >"$SANDBOX/$name/src/file"
    sandbox_env git -C "$SANDBOX/$name" init -q
    sandbox_env git -C "$SANDBOX/$name" add .
    sandbox_env git -C "$SANDBOX/$name" commit -qm "Add a file"
    print new >"$SANDBOX/$name/src/file"
  done
  sandbox_env git -C "$SANDBOX/other-project" stash -q

  recipe="$(section workflows/daily.md "Between Projects" | code_in bash)"
  leave="${recipe%%\# Later*}"
  assert_contains "${recipe#"$leave"}" gstp "the recipe should have a part for later"
  sandbox_zsh -f -c 'export DOTFILES="$HOME/.dotfiles"
    source "$DOTFILES/src/zsh/aliases.zsh"
    source "$1/zsh-z.plugin.zsh"
    for name in other-project myproject; do
      cd "$HOME/$name"
      zshz --add "$PWD"
    done
    eval "$2"
    # The work in the other project
    cd src
    eval "$3"' zsh "$plugin" "$leave" "${recipe#"$leave"}" >/dev/null
  assert_equals "$(<"$SANDBOX/myproject/src/file")" new "the work should be back"
  assert_equals "$(<"$SANDBOX/other-project/src/file")" old "the other project should be as it was"
}

# gh prints the help of the group when a command does not exist.
test_gh_commands_exist() {
  if ! command -v gh >/dev/null 2>&1; then
    skip "gh is not installed"
    return
  fi
  local home="${TEST_TMP_DIR:A}/gh" line name word
  local -a words
  local -A help=()
  local -i count=0
  mkdir -p "$home"
  code_in bash < <(cat "$USAGE"/*.md "$USAGE"/{tools,workflows}/*.md) | whole_commands \
    | sed -nE 's/^ *(gh .*)$/\1/p' | while IFS= read -r line; do
      count+=1
      words=(${(Z+C+)line})
      name="${words[1,3]}"
      if (( ! ${+help[$name]} )); then
        help[$name]="$(env -i HOME="$home" PATH="$PATH" GH_TELEMETRY=false GH_NO_UPDATE_NOTIFIER=1 \
          gh ${words[2,3]} --help 2>&1)"
        [[ "$help[$name]" == *[[:space:]]"$name"[[:space:]]* ]] || fail "gh has no command: $name"
      fi
      for word in ${(M)words:#-*}; do
        [[ "$help[$name]" == *[[:space:]]"${word%%\=*}"[[:space:],\[]* ]] \
          || fail "$name has no option $word"
      done
    done
  assert_greater_than $count 30 "the pages should use gh"
}

# As the reader types them: ps is an alias of procs, which does not take the options of ps.
test_process_lists_run() {
  if ! command -v procs >/dev/null 2>&1; then
    skip "procs is not installed"
    return
  fi
  new_sandbox processes
  # Its directory, such as ~/.cargo/bin, may not be in the PATH of the sandbox.
  ln -s "${commands[procs]}" "$STUBS/procs"
  local line output
  local -a lines=(${(fu)"$(code_in bash < <(cat "$USAGE"/*.md "$USAGE"/{tools,workflows}/*.md) \
    | sed -E 's/ +#.*$//' | grep -E '^(ps|procs)( |$)')"})
  assert_greater_than $#lines 0 "the pages should list processes"
  for line in $lines; do
    output="$(sandbox_zsh -ic "$line")"
    assert_empty "$(sandbox_errors)" "$line"
    assert_greater_than ${#${(f)output}} 2 "$line should list processes"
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
# that file with the mappings of a running Neovim. Sections of a prefix omit it in their keys,
# and the list of prefixes has no keys.
neovim_keys() {
  awk -F ' *[|] *' -v OFS='\t' '
    /^#/ {
      prefix = match($0, /<leader>[a-z]+/) ? substr($0, RSTART + 8, RLENGTH - 8) : ""
      prefixes = /Prefixes$/
    }
    /^[|] `/ && !prefixes {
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

# Check "key<TAB>description" lines from standard input against the keys of Neovim. Of the keys
# that differ only in the last character, no other may fit the description better.
# Usage: check_neovim_keys <where>
check_neovim_keys() {
  local key text action other REPLY
  local -i count=0 common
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
    else
      count_common_words "$text" "$actions[$key]"
      common=$REPLY
      for other in ${(M)${(k)actions}:#${key%?}?}; do
        count_common_words "$text" "$actions[$other]"
        (( REPLY <= common )) \
          || fail "$1: $key is '${actions[$key]# }', and '$text' is $other"
      done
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

# Print "key<TAB>description" for each key without the leader that has a comment in the Vim code of
# standard input.
vim_keys() {
  code_in vim | grep -v '^<leader>' | sed -nE 's/^([^ :"][^ ]*) +" (.*)$/\1'"$TAB"'\2/p'
}

test_quick_reference_keys_do_what_the_page_says() {
  check_neovim_keys reference.md < <(section reference.md "Neovim Essentials" \
    | sed -nE 's/^`([^`]+)` +(.*)$/\1'"$TAB"'\2/p')
}

# Print those lines "key<TAB>description" of standard input whose key this configuration maps. The
# other keys are Neovim's own.
mapped_keys() {
  local cell key text
  local -a keys
  local -A mapped=()
  while IFS=$TAB read -r key text; do mapped[$key]=1; done < <(neovim_keys)
  while IFS=$TAB read -r cell text; do
    cell="${cell/#C-/Ctrl+}"
    keys=("$cell")
    # [d/]d is two keys. KEYMAPS.md has Ctrl+h/j/k/l in one piece too.
    [[ "$cell" == \<* ]] || (( ${+mapped[$cell]} )) || keys=(${(s:/:)cell})
    for key in $keys; do
      if [[ "$key" == \<leader\>* ]] || (( ${+mapped[$key]} )); then
        print -r -- "$key$TAB$text"
      fi
    done
  done
}

test_neovim_page_keys_do_what_the_page_says() {
  # The keys of the completion menu are other keys outside it.
  local keys="$(grep -vxFf <(section tools/neovim.md Completion) "$USAGE/tools/neovim.md" \
    | key_rows | mapped_keys)"
  # One of each kind: a leader key, one without a leader, four in one piece, and one of a pair
  local key
  for key in "<leader>hs" gd "Ctrl+h/j/k/l" "[d"; do
    assert_contains $'\n'"$keys" $'\n'"$key$TAB"
  done
  check_neovim_keys tools/neovim.md <<<"$keys"
  check_neovim_keys "tools/neovim.md, Telescope" \
    < <(section tools/neovim.md Telescope | leader_keys)
  check_neovim_keys "tools/neovim.md, File Explorer" \
    < <(section tools/neovim.md "File Explorer" | leader_keys)
  check_neovim_keys "tools/neovim.md, CodeCompanion" \
    < <(section tools/neovim.md CodeCompanion | leader_keys | sed 's/$/ (AI)/')
  check_neovim_keys "workflows/features.md, AI Assistance" \
    < <(section workflows/features.md "AI Assistance" | leader_keys | sed 's/$/ (AI)/')
}

test_keys_in_examples_do_what_the_page_says() {
  local page name keys
  local -A checked=()
  # The page about Neovim and the quick reference have tests of their own.
  for page in "$USAGE"/README.md "$USAGE"/{tools,workflows}/*.md~*/tools/neovim.md; do
    name="${page#$USAGE/}"
    keys="$(leader_keys <"$page"; vim_keys <"$page" | mapped_keys)"
    [[ -n "$keys" ]] || continue
    checked[$name]=1
    check_neovim_keys "$name" <<<"$keys"
  done
  for name in README.md workflows/{daily,debugging,features,review}.md; do
    (( ${+checked[$name]} )) || fail "$name should have keys"
  done
}

test_neovim_page_names_existing_files() {
  local file
  local -a files=(${(f)"$(section tools/neovim.md Customization | grep '^|' \
    | grep -oE '`[a-z_/.-]+(\.lua|/)`' | tr -d '`')"})
  assert_greater_than $#files 5 "the page should say where the configuration is"
  for file in $files; do
    [[ -e "$SRC/neovim/$file" ]] || fail "there is no src/neovim/$file"
  done
}

# ---- tmux ----

# Start a tmux server with the configuration of this repository. Ends with stop_tmux_sandbox.
start_configured_tmux() {
  if ! command -v tmux >/dev/null 2>&1; then
    skip "tmux is not installed"
    return 1
  fi
  new_tmux_sandbox
  HOME="$TMUX_SANDBOX" XDG_CONFIG_HOME="$TMUX_SANDBOX" sandbox_tmux -f "$SRC/tmux.conf" \
    new-session -d
}

# Set reply to the keys that a text stands for: h/j/k/l is four keys, 0-9 is ten, M-h/j is M-h and
# M-j, and M-arrow is M-Up, M-Down, M-Left and M-Right.
tmux_keys() {
  case "$1" in
    [CM]-?(/?)##) reply=(${1[1,2]}${^${(s:/:)${1#?-}}}) ;;
    ?*/?*) reply=(${(s:/:)1}) ;;
    <->-<->) reply=({${1%-*}..${1#*-}}) ;;
    *arrow) reply=(${1%arrow}{Up,Down,Left,Right}) ;;
    *) reply=("$1") ;;
  esac
}

test_tmux_keys_are_bound() {
  start_configured_tmux || return 0
  local page text key table
  local -a reply
  local -i count=0
  for page in README.md reference.md tools/tmux.md; do
    # Keys that follow the prefix, and the keys of the panes section that do not.
    {
      grep -oE 'C-a [^ `]+' "$USAGE/$page" | sed 's/\\|/|/'
      section "$page" Panes | grep -oE '`C-[^a `][^`]*`' | tr -d '`'
    } | while IFS= read -r text; do
      table=root
      [[ "$text" == "C-a "* ]] && table=prefix
      tmux_keys "${text#C-a }"
      for key in $reply; do
        count+=1
        sandbox_tmux list-keys -T $table "$key" >/dev/null 2>&1 \
          || fail "$page: tmux does not bind $key, as in: $text"
      done
    done
  done
  stop_tmux_sandbox
  assert_greater_than $count 40 "the pages should list tmux keys"
}

# Check the "key<TAB>description" lines from standard input. A key without the prefix is one of
# the given key table. Usage: check_tmux_keys <key table>
check_tmux_keys() {
  local cell text key table bound number
  local -a reply
  local -i count=0
  while IFS=$TAB read -r cell text; do
    table="$1"
    [[ "$cell" == "C-a "* ]] && table=prefix
    tmux_keys "${cell#C-a }"
    for key in $reply; do
      count+=1
      bound="$(sandbox_tmux list-keys -T $table "$key" 2>/dev/null)"
      # Without the name of the key, which is no description
      bound="${${bound#*-T ${table}[[:blank:]]##}##[^[:blank:]]##[[:blank:]]##}"
      if [[ -z "$bound" ]]; then
        fail "$cell: tmux does not bind $key in the table $table"
        continue
      fi
      share_a_word "$text" "${bound/halfpage/half page}" || fail "$cell is '$bound', not '$text'"
      for number in ${=text//[^0-9]/ }; do
        [[ " $bound" == *" $number"* ]] || fail "$cell is '$bound', not '$text'"
      done
    done
  done
  assert_greater_than $count 4 "the page should list keys"
}

test_tmux_page_keys_do_what_the_page_says() {
  start_configured_tmux || return 0
  local title
  for title in {Session,Window,Pane}" Management" "Other Keys"; do
    check_tmux_keys root < <(section tools/tmux.md "$title" | key_rows | grep -v '^tm')
  done
  check_tmux_keys copy-mode-vi < <(section tools/tmux.md "Copy Mode" | key_rows)
  stop_tmux_sandbox
}

test_tmux_commands_exist() {
  start_configured_tmux || return 0
  local command
  local -a commands=(${(fu)"$({
    # In the shell, and at the prompt that C-a : opens
    sed -nE 's/^(\| `)?tmux ([a-z][a-z-]*).*/\2/p' "$USAGE"/{README,reference}.md \
      "$USAGE"/{tools/tmux,workflows/daily}.md
    sed -nE 's/^:([a-z][a-z-]*).*/\1/p' "$USAGE/tools/tmux.md"
  })"})
  assert_greater_than $#commands 8 "the pages should show commands"
  for command in $commands; do
    # info is an alias from the option command-alias.
    sandbox_tmux list-commands "$command" >/dev/null 2>&1 \
      || sandbox_tmux show-options -s command-alias | grep -q "[\" ]$command=" \
      || fail "tmux has no command $command"
  done
  stop_tmux_sandbox
}

test_tmux_settings_are_those_of_the_config() {
  local shown wrong
  shown="$(section tools/tmux.md "Key Settings" | code_in conf | grep '^set')"
  assert_contains "$shown" "mode-keys vi" "the page should show settings"
  wrong="$(grep -vxFf <(sed -E 's/ +#.*$//' "$SRC/tmux.conf") <<<"$shown")"
  assert_empty "$wrong" "tmux.conf has other values"
}

test_tmux_aliases_run_what_the_page_says() {
  new_sandbox tmux_aliases
  local name runs
  local -A aliased=()
  while IFS=$TAB read -r name runs; do
    aliased[$name]="$runs"
  done < <(sandbox_zsh -ic 'for name in ${(k)aliases}; do
    print -r -- "$name	$aliases[$name]"
  done')
  local -i count=0
  section tools/tmux.md "Session Management" | key_rows | grep '^tm[a-z]*'"$TAB" \
    | while IFS=$TAB read -r name runs; do
      count+=1
      assert_equals "\`${aliased[$name]:-}\`" "$runs" "$name"
    done
  assert_greater_than $count 3 "the page should list aliases"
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
  shown="$(code_in toml <"$USAGE/tools/alacritty.md" | toml_settings)"
  assert_contains "$shown" "font.size = " "the page should show settings"
  wrong="$(grep -vxFf <(toml_settings <"$SRC/alacritty.toml") <<<"$shown")"
  assert_empty "$wrong" "alacritty.toml has other values"
}

# The keys that Alacritty 0.17 binds itself and the page lists, after alacritty-bindings(5) and,
# for the URLs, alacritty(5): the mode with a colon, the key in the spelling of the page, and the
# action.
typeset -A ALACRITTY_KEYS=(
  Cmd+W Quit  Cmd+C Copy  Cmd+V Paste  Ctrl+Shift+O OpenUrlHint
  Shift+PgUp ScrollPageUp  Shift+PgDown ScrollPageDown
  Shift+Home ScrollToTop  Shift+End ScrollToBottom
  Search:Enter SearchFocusNext  Search:Shift+Enter SearchFocusPrevious
  Vi:v ToggleNormalSelection  Vi:V ToggleLineSelection  Vi:Ctrl+V ToggleBlockSelection
  Vi:y Copy  Vi:/ SearchForward  'Vi:?' SearchBackward  Vi:n SearchNext  Vi:N SearchPrevious
)

# Print "key<TAB>action" for the keys in alacritty.toml, in the spelling of ALACRITTY_KEYS.
alacritty_keys() {
  local key mods mode value name
  awk -v OFS='\t' '
    function flush() { if (key != "") print key, "+" mods, ":" mode, value }
    /^\[/ { flush(); key = mods = mode = value = "" }
    /^(key|mods|mode|action|chars) = / {
      name = $1
      sub(/^[^"]*"/, "")
      sub(/".*/, "")
      if (name == "key") key = $0
      else if (name == "mods") mods = $0
      else if (name == "mode") mode = $0
      else value = $0
    }
    END { flush() }
  ' "$SRC/alacritty.toml" | while IFS=$TAB read -r key mods mode value; do
    name="${mode#:}"
    name+="${name:+:}"
    [[ "$mods" == *Control* ]] && name+=Ctrl+
    [[ "$mods" == *Command* ]] && name+=Cmd+
    [[ "$mods" == *Shift* ]] && name+=Shift+
    case "$key" in
      Return) key=Enter ;;
      Key<->) key="${key#Key}" ;;
    esac
    case "$value" in
      '\u0001n') value=NextTmuxWindow ;;
      '\u0001p') value=PreviousTmuxWindow ;;
      '\u000c') value=ClearScreen ;;
    esac
    print -r -- "$name$key$TAB$value"
  done
}

test_alacritty_shortcuts_do_what_the_page_says() {
  local title mode cell text key action word base
  local -a keys
  local -A actions=("${(@kv)ALACRITTY_KEYS}")
  local -i count=0
  alacritty_keys | while IFS=$TAB read -r key action; do actions[$key]="$action"; done
  assert_equals "${actions[Cmd+Enter]:-}" ToggleFullscreen "the keys should be read"

  local -a titles=(${(f)"$(section tools/alacritty.md "Keyboard Shortcuts" \
    | sed -n 's/^### //p')"})
  for title in $titles; do
    mode=""
    [[ "$title" == (Search|Vi)* ]] && mode="${title%% *}:"
    section tools/alacritty.md "$title" | key_rows | while IFS=$TAB read -r cell text; do
      # Cmd+W/Q is two keys, and / is one.
      keys=("${cell##*+}")
      base="${cell%$keys[1]}"
      [[ "$keys[1]" == ?*/?* ]] && keys=(${(s:/:)keys[1]})
      for key in $base$^keys; do
        count+=1
        action="${actions[$mode$key]:-${actions[$key]:-}}"
        # ScrollPageUp is "scroll page up".
        action="${${(L)action//(#m)[A-Z]/ $MATCH}# }"
        if [[ -z "$action" ]]; then
          fail "Alacritty does not bind $key ($text)"
          continue
        fi
        share_a_word "$text" "$action" || fail "$key is '$action', not '$text'"
        for word in window tab line half page up down top bottom next previous forward backward \
          increase decrease; do
          [[ " $action " != *" $word "* || "${(L)text}" == *$word* ]] \
            || fail "$key is '$action', not '$text'"
        done
      done
    done
  done
  assert_greater_than $count 30 "the page should list shortcuts"
}

# ---- WezTerm ----

# Run a wezterm command that opens no window. Usage: wezterm_with <config file> <argument>...
wezterm_with() {
  local config="$1" home="${TEST_TMP_DIR:A}/wezterm"
  shift
  mkdir -p "$home/run"
  env -i HOME="$home" PATH="$PATH" XDG_RUNTIME_DIR="$home/run" \
    wezterm --config-file "$config" "$@" 2>/dev/null
}

require_wezterm() {
  command -v wezterm >/dev/null 2>&1 && return 0
  skip "wezterm is not installed"
  return 1
}

test_wezterm_settings_are_those_of_the_config() {
  local shown wrong
  shown="$(section tools/wezterm.md "Key Settings" | code_in lua | sed -E '/^ *--/d; /^$/d')"
  assert_contains "$shown" "config.font_size = " "the page should show settings"
  wrong="$(grep -vxFf <(sed -E 's/ +--.*$//' "$SRC/wezterm/wezterm.lua") \
    <(sed -E 's/ +--.*$//' <<<"$shown"))"
  assert_empty "$wrong" "wezterm.lua has other values"
}

# WezTerm falls back to its defaults when it rejects a configuration, and still exits 0. An extra
# key shows whether it took the example.
test_wezterm_accepts_the_examples() {
  require_wezterm || return 0
  local probe="${TEST_TMP_DIR:A}/example.lua" example="" line
  local -a examples=()
  while IFS= read -r line; do
    if [[ "$line" == '```' ]]; then
      examples+=("$example")
      example=""
    else
      example+="$line"$'\n'
    fi
  done < <(awk '/^```lua$/ { inside = 1; next } inside; /^```$/ { inside = 0 }' \
    "$USAGE/tools/wezterm.md")
  assert_greater_than $#examples 1 "the page should have examples"
  for example in $examples; do
    print -r -- 'local wezterm = require("wezterm")
local config = wezterm.config_builder()
'"$example"'
local keys = config.keys or {}
table.insert(keys, { key = "F19", mods = "ALT", action = wezterm.action.Nop })
config.keys = keys
return config' >"$probe"
    [[ "$(wezterm_with "$probe" show-keys --lua)" == *"'F19'"* ]] \
      || fail "WezTerm rejects this example: $example"
  done
}

# Set reply to the keys that a cell of a table stands for, as "KEY MODS" in the spelling of
# `wezterm show-keys --lua`: Cmd+Shift+D is "D SUPER", and Cmd+1-3 is three keys.
wezterm_keys() {
  local names="$1" name mods modifier
  local -A order=(Shift SHIFT Alt ALT Ctrl CTRL Cmd SUPER)
  local -a given=()
  while [[ "$names" == (Shift|Alt|Ctrl|Cmd)+?* ]]; do
    given+=("${names%%+*}")
    names="${names#*+}"
  done
  local -a keys=("$names")
  case "$names" in
    <->-<->) keys=({${names%-*}..${names#*-}}) ;;
    ?*/?*) keys=(${(s:/:)names}) ;;
  esac
  reply=()
  for name in $keys; do
    mods=""
    for modifier in Shift Alt Ctrl Cmd; do
      (( ${given[(Ie)$modifier]} )) || continue
      # Shift with a letter is the capital letter.
      [[ "$modifier" == Shift && "$name" == [A-Z] ]] && continue
      mods+="${mods:+|}$order[$modifier]"
    done
    [[ "$name" == [A-Z] ]] && (( ! ${given[(Ie)Shift]} )) && name="${(L)name}"
    [[ "$name" == Space ]] && name=phys:Space
    reply+=("$name $mods")
  done
}

test_wezterm_shortcuts_do_what_the_page_says() {
  require_wezterm || return 0
  local cell text key mods action name
  local -a reply
  local -A actions=()
  local -i count=0
  while IFS=$TAB read -r key mods action; do
    # -1 is the last tab.
    [[ "$action" == "ActivateTab(-1)" ]] && action="last tab"
    # SplitVertical is "Split Vertical". The domain says where the new pane or tab runs.
    action="${action%%(\{ domain|\'CurrentPaneDomain)*}"
    key="$key $mods"
    actions[$key]="${action//(#m)[A-Z]/ $MATCH}"
  done < <(
    line="^ *\{ key = '([^']+)', mods = '([^']+)', action = (act\.)?(.*) \},\$"
    wezterm_with "$SRC/wezterm/wezterm.lua" show-keys --lua \
      | sed -nE "/key_tables/q; s/$line/\1$TAB\2$TAB\4/p"
  )
  key="x SUPER"
  assert_contains "${actions[$key]:-}" "Close Current Pane" "the shortcuts should be read"

  key_rows <"$USAGE/tools/wezterm.md" | grep -E '^(Cmd|Ctrl|Shift|Alt)' \
    | while IFS=$TAB read -r cell text; do
      wezterm_keys "$cell"
      for key in $reply; do
        count+=1
        action="${actions[$key]:-}"
        if [[ -z "$action" ]]; then
          fail "WezTerm does not bind $cell ($key)"
        elif ! share_a_word "$text" "$action"; then
          fail "$cell is '${action# }', not '$text'"
        fi
        # Closing a tab is not closing a pane.
        for name in tab pane; do
          [[ "${(L)action}" != *$name* || "${(L)text}" == *$name* ]] \
            || fail "$cell is '${action# }', not '$text'"
        done
      done
    done
  assert_greater_than $count 30 "the page should list shortcuts"
}

test_wezterm_commands_exist() {
  require_wezterm || return 0
  local line help
  local -a words
  local -i count=0
  {
    section tools/wezterm.md "WezTerm Reference" | code_in bash | grep '^wezterm'
    grep -oE '`wezterm [^`]+`' "$USAGE/tools/wezterm.md" | tr -d '`'
  } | while IFS= read -r line; do
    count+=1
    words=(${(Z+C+)line})
    shift words
    if [[ "${words[1]:-}" == -* ]]; then
      [[ "$(wezterm_with /dev/null --help)" == *[[:space:]]"${words[1]}"[[:space:],]* ]] \
        || fail "wezterm has no option ${words[1]}"
      shift words
    fi
    (( $#words )) || continue
    help="$(wezterm_with /dev/null help "${words[1]}")"
    assert_contains "$help" "Usage: wezterm ${words[1]}" "$line"
    # An argument in <> is required.
    [[ "$help" != *"Usage: wezterm ${words[1]} [OPTIONS] <"* ]] || (( $#words > 1 )) \
      || fail "an argument is missing: $line"
    # These only print something.
    [[ "${words[1]}" != (ls-fonts|show-keys) ]] \
      || wezterm_with "$SRC/wezterm/wezterm.lua" "${(@Q)words}" >/dev/null || fail "$line fails"
  done
  assert_greater_than $count 2 "the page should show commands"
}

# theme.lua is written by the theme switcher.
test_wezterm_page_names_existing_files() {
  local name
  local -a names=(${(fu)"$(grep -oE '[A-Za-z0-9_-]+\.lua' "$USAGE/tools/wezterm.md")"})
  assert_contains "$names" wezterm.lua
  for name in ${names:#theme.lua}; do
    assert_file_exists "$SRC/wezterm/$name"
  done
}

trap stop_tmux_sandbox EXIT
run_test_functions
run_tests
