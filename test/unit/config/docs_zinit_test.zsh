#!/usr/bin/env zsh
# Unit tests for doc/guides/terminal/zinit-setup.md: it shows the plugins as zshrc loads them, its
# commands run as they are typed, and its recipes add, remove and install plugins.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

setopt extended_glob

PAGE="$DOTFILES_DIR/doc/guides/terminal/zinit-setup.md"
TAB=$'\t'

# ---- Reading the page ----

# Print the section with a title.
section() {
  awk -v wanted="$1" '
    /^```/ { fenced = !fenced }
    !fenced && /^#+ / { found = $0 == "## " wanted; next }
    found
  ' "$PAGE"
}

# Print the lines of the code blocks in standard input.
code_in() {
  awk '/^```/ { inside = !inside; next } inside'
}

# Print the cells of each table row in standard input, without the title and the line below it,
# with a tab between them and without the backticks.
table_rows() {
  awk '
    !/^\|/ { row = 0; next }
    ++row > 2 {
      gsub(/^\| *| *\|$|`/, "")
      gsub(/ *\| */, "\t")
      print
    }
  '
}

# ---- Plugins ----

# Print the calls of zinit in shell code, one per line. Usage: zinit_calls <code>
zinit_calls() {
  local SANDBOX STUBS
  local -a SANDBOX_ENV=()
  new_sandbox zinit_calls
  local data="$SANDBOX/.local/share/zinit"
  # Where it may not install plugins, zshrc uses Zinit only when it has some.
  mkdir -p "$data"/{zinit.git,plugins/zsh-users---zsh-completions}
  cat >"$data/zinit.git/zinit.zsh" <<'STUB'
zinit() { print -r -- "zinit $*" >>"$STUB_LOG" }
zicdreplay() { : }
STUB
  sandbox_zsh -f -c 'source "$HOME/.zshenv"; source "$ZINIT_HOME/zinit.zsh"; eval "$1"' zsh "$1" \
    >/dev/null
  grep '^zinit ' "$SANDBOX/log"
}

# Print "plugin<TAB>when" for each plugin in the output of zinit_calls. Zinit loads a plugin with
# the ice "wait" after the prompt. An ice belongs to the next plugin.
loaded_plugins() {
  local call ice="" when
  while IFS= read -r call; do
    if [[ "$call" == "zinit ice "* ]]; then
      ice="$call"
      continue
    fi
    when="at the start"
    [[ " $ice $call " == *" wait"[0-9]#" "* ]] && when="after the prompt"
    print -r -- "${call##* }$TAB$when"
    ice=""
  done
}

test_page_loads_the_plugins_of_zshrc() {
  local listed
  assert_not_empty "$ZSHRC_CALLS" "zshrc should load plugins" || return 0
  assert_equals "$(zinit_calls "$(section Plugins | code_in)")" "$ZSHRC_CALLS" "the code"
  listed="$(section Plugins | table_rows | cut -f1,3)"
  assert_equals "${(L)listed}" "$(loaded_plugins <<<"$ZSHRC_CALLS")" "the table"
}

# ---- Commands and recipes ----

ZSHRC_CALLS="$(zinit_calls 'source "$HOME/.zshrc"')"
typeset -a ZSHRC_PLUGINS=(${(f)"$(loaded_plugins <<<"$ZSHRC_CALLS" | cut -f1)"})

# The commands on the page: alone in a line of code, or in the first column of the table
typeset -a COMMANDS=(${(f)"$(
  { section Commands | code_in; section Commands | table_rows | cut -f1; } \
    | grep '^zinit ' | sed 's/ *#.*//'
)"})

# The code that adds plugins, up to the command that removes one, and the plugins in it. A plugin
# from GitHub is user/plugin. The others are directories.
RECIPE="$(section "Adding a Plugin" | code_in)"
REMOVE="$(grep '^zinit delete ' <<<"$RECIPE" | sed 's/ *#.*//')"
RECIPE="$(sed '/^zinit delete /,$d' <<<"$RECIPE")"
typeset -a ADDED=(${(f)"$(zinit_calls "$RECIPE" | loaded_plugins | cut -f1)"})

# Go to a home directory in which zshrc installs Zinit and plugins like on a new machine, but from
# repositories in the directory "upstream": Git may not use the network. Zinit is a copy of the
# one on this machine. The plugins only add their name to PLUGINS and have completions.
# The tests share the directory, because an installation takes some seconds.
use_zinit_home() {
  local installed="${ZINIT_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/zinit/zinit.git}"
  if [[ ! -f "$installed/zinit.zsh" ]]; then
    skip "zinit is not installed"
    return 1
  fi
  [[ -z "${UPSTREAM:-}" ]] || return 0
  new_sandbox zinit_guide
  UPSTREAM="$SANDBOX/upstream"
  SANDBOX_ENV=(DOTFILES_SKIP_ZINIT_INSTALL= GIT_ALLOW_PROTOCOL=file)
  local repository name
  # Their setup takes most of the time that a new shell needs, and has nothing to do with Zinit.
  for name in fnm fzf pyenv starship; do make_stub "$STUBS/$name" ''; done
  # "zinit update" leaves "sleep 20 && kill -9 <pager>" behind. It must not outlive the test, and
  # kill what has that number by then.
  make_stub "$STUBS/sleep" 'exit 1'
  cat >"$SANDBOX/.gitconfig" <<EOT
[user]
  name = Test
  email = test@example.com
[init]
  defaultBranch = main
[url "$UPSTREAM/"]
  insteadOf = https://github.com/
EOT

  mkdir -p "$UPSTREAM/zdharma-continuum/zinit.git"
  cp "$installed"/{zinit*.zsh,_zinit} "$UPSTREAM/zdharma-continuum/zinit.git/"
  cp -RL "$installed/share" "$UPSTREAM/zdharma-continuum/zinit.git/"
  commit_upstream zdharma-continuum/zinit.git
  # The completions that the commands name
  local -a completions=(${(f)"$(print -rl -- $COMMANDS \
    | sed -nE 's/^zinit c(dis|en)able _?(.*)/\2/p' | sort -u)"})
  for repository in $ZSHRC_PLUGINS ${ADDED:#(~|/)*}; do
    mkdir -p "$UPSTREAM/$repository"
    print -r -- "PLUGINS+=($repository); _zsh_autosuggest_start() { : }" \
      >"$UPSTREAM/$repository/${repository:t}.plugin.zsh"
    for name in ${completions:-any}; do
      print -r -- "#compdef $name" >"$UPSTREAM/$repository/_$name"
    done
    commit_upstream "$repository"
  done
}

commit_upstream() {
  sandbox_env sh -c 'cd "$HOME/upstream/$1" && git init -q && git add -A && git commit -qm "$1"' \
    sh "$1" || fail "Cannot commit to $1"
}

# Start a shell, load the plugins that wait for the prompt, and run code.
# Usage: zinit_shell <code> [argument]...
zinit_shell() {
  sandbox_zsh -ic '@zinit-scheduler burst >/dev/null
    code="$1"
    shift
    eval "$code"' zsh "$@"
}

# Print the plugins that a new shell has, in order. The first shell also prints the progress of
# the installation: text without a line end, in pieces that are not valid UTF-8.
plugins_of_new_shell() {
  zinit_shell 'print -rl -- "" "PLUGIN "$^PLUGINS' | LC_ALL=C sed -n 's/^PLUGIN //p' | in_order
}

in_order() {
  LC_ALL=C sort
}

# Throw away an installation like the page says, and use the commands with the new one.
test_commands_run_in_a_new_installation() {
  local reset report
  reset="$(section Troubleshooting | code_in)"
  assert_contains "$reset" "exec zsh" "the page should say how to install Zinit again" || return 0
  assert_greater_than $#COMMANDS 7 "the page should list commands"
  use_zinit_home || return 0
  local completions=zsh-users/zsh-completions data="$SANDBOX/.local/share/zinit"
  mkdir -p "$data/plugins/old"
  touch "$SANDBOX/.zcompdump"
  sandbox_zsh -f -c "$reset"
  [[ ! -e "$data" && ! -e "$SANDBOX/.zcompdump" ]] || fail "this keeps the old files: $reset"
  assert_equals "$(plugins_of_new_shell)" "$(print -rl -- $ZSHRC_PLUGINS | in_order)"

  # A completion that is new in the plugin is there after all commands on the page.
  print -r -- "#compdef brand-new" >"$UPSTREAM/$completions/_brand-new"
  commit_upstream "$completions"
  report="$(zinit_shell '
    for command in "$@"; do
      output="$(eval "$command" 2>&1)" || print -r -- "FAILED $command: $output"
    done' $COMMANDS)"
  assert_empty "$(grep '^FAILED' <<<"$report")"
  assert_file_exists "$data/plugins/${completions/\//---}/_brand-new" "the plugins are updated"
  assert_symlink_exists "$data/completions/_brand-new" "the new completion is installed"
}

test_recipe_for_a_plugin_works() {
  local plugin
  local -a expected=($ZSHRC_PLUGINS ${ADDED:#(~|/)*})
  assert_greater_than $#ADDED 1 "the page should add plugins"
  assert_not_empty "$REMOVE" "the page should remove a plugin" || return 0
  use_zinit_home || return 0

  # The recipe goes into the file for this machine.
  print -r -- "$RECIPE" >"$SANDBOX/.zshrc.local"
  make_stub "$STUBS/npm" ''
  for plugin in ${(M)ADDED:#(~|/)*}; do
    # The path in the home directory
    plugin="${plugin#*/zinit_calls/}"
    mkdir -p "$SANDBOX/$plugin"
    print -r -- "PLUGINS+=(${plugin:t})" >"$SANDBOX/$plugin/${plugin:t}.plugin.zsh"
    expected+=(${plugin:t})
  done
  assert_equals "$(plugins_of_new_shell)" "$(print -rl -- $expected | in_order)"

  plugin="${REMOVE##* }"
  local directory="$SANDBOX/.local/share/zinit/plugins/${plugin/\//---}"
  assert_directory_exists "$directory"
  # Without --yes, Zinit asks on the terminal.
  zinit_shell "${REMOVE/delete/delete --yes}" >/dev/null
  [[ ! -e "$directory" ]] || fail "$REMOVE keeps the files"
  rm -f "$SANDBOX/.zshrc.local"
}

run_test_functions
run_tests
