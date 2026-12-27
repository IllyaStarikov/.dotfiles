#!/usr/bin/env zsh
# A working day in a new home directory: symlinks.sh links the configuration, tmux starts with
# it, and what is typed into the pane edits a file, commits it and searches for it.
#
# The tests in functional/ cover tmux, zsh, Neovim and git one at a time. Here they start each
# other, each with the configuration that its link leads to. Neovim runs without plugins, so that
# the test needs no network and is the same on every system.

source "${0:A:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"

describe "A new home directory"

for tool in tmux nvim git; do
  command -v "$tool" >/dev/null || skip_file "$tool is not installed"
done

new_tmux_sandbox
trap stop_tmux_sandbox EXIT

readonly NEW_HOME="${TEST_TMP_DIR:A}/new-home"
readonly PROJECT="$NEW_HOME/project"

# A clean environment, so that nothing the caller has set can satisfy a check. The directory
# limit keeps git out of a repository around the home directory if the project has none. Neovim
# puts the socket on which it answers questions into XDG_RUNTIME_DIR; that path must be short.
readonly -a NEW_ENV=(
  env -i HOME="$NEW_HOME" PATH="$PATH" SHELL="${commands[zsh]}" TERM=xterm-256color
  LANG=en_US.UTF-8 TMUX_TMPDIR="$TMUX_SANDBOX" TMUX_GUARD_LIVE="$TMUX_GUARD_LIVE"
  XDG_RUNTIME_DIR="$TMUX_SANDBOX"
  DOTFILES_SKIP_ZINIT_INSTALL=1 GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$NEW_HOME"
)

# Copy the repository into the new home directory and set it up. The links lead into the copy,
# so nothing that runs here can change the checkout.
set_up_new_home() {
  local repo="$NEW_HOME/.dotfiles" output
  mkdir -p "$repo" || return
  cp -RL "$DOTFILES_DIR/src" "$DOTFILES_DIR/config" "$repo/" || return
  print 'return {}' >"$repo/src/neovim/plugins.lua"
  output="$("${NEW_ENV[@]}" DOTFILES_SKIP_THEME_CACHE=1 \
    zsh -f "$repo/src/setup/symlinks.sh" 2>&1 </dev/null)" \
    || { fail "symlinks.sh failed: $output"; return 1; }
  # There is no key here to sign commits with. symlinks.sh prints this way out.
  "${NEW_ENV[@]}" git config --file "$NEW_HOME/.gitconfig.local" commit.gpgsign false
}

# Start tmux as a user does, except that the socket is named. The pane runs a login shell, like
# any other, which keeps the sandbox alive for the programs that it starts.
start_session() {
  (cd "$NEW_HOME" && "${NEW_ENV[@]}" tmux -S "${TMUX_SOCKET:?}" new-session -d -s day -x 100 -y 30 \
    "exec 9>'$TMUX_SANDBOX/alive'; exec \"\$SHELL\" -l")
}

screen() { sandbox_tmux capture-pane -p -t day; }
type_text() { sandbox_tmux send-keys -t day -l -- "$1"; }
press() { sandbox_tmux send-keys -t day "$@"; }
enter_command() { type_text "$1" && press Enter; }

screen_shows() { [[ "$(screen)" == *"$1"* ]]; }
format_is() { [[ "$(sandbox_tmux display-message -p -t day "$1")" == "$2" ]]; }
last_commit_is() {
  [[ "$("${NEW_ENV[@]}" git -C "$PROJECT" log -1 --format=%s 2>/dev/null)" == "$1" ]]
}

# True when an expression has this value in the Neovim that runs in the pane. The screen cannot
# tell its state: before Neovim takes over the terminal, the terminal shows typed keys by itself,
# and while Neovim draws a message, the cursor is there and not in the text.
# Usage: neovim_says <expression> <value>
neovim_says() {
  local answer
  local -a server=("$TMUX_SANDBOX"/nvim.*(N=om[1]))
  (( ${#server} )) || return
  # A Neovim that waits for an answer from the user gives none, hence the limit.
  IFS= read -r -t 5 answer \
    < <("${NEW_ENV[@]}" nvim --server "$server[1]" --remote-expr "$1" 2>/dev/null)
  [[ "$answer" == "$2" ]]
}

# Wait until a command succeeds. The limit is for a busy machine, where each of these programs
# can take many times longer to start. Usage: wait_for <what> <command> [argument]...
wait_for() {
  local what="$1"
  local -i end=$((SECONDS + 30))
  shift
  until "$@"; do
    if (( SECONDS >= end )); then
      fail "No $what. The screen shows:"$'\n'"$(screen)"
      return 1
    fi
    sleep 0.05
  done
}

# A key that follows Escape at once would be read as Alt with that key.
leave_insert_mode() {
  press Escape
  wait_for "normal mode" neovim_says 'mode()' n
}

test_edit_commit_and_search_in_tmux() {
  set_up_new_home || return
  start_session || { fail "tmux did not start"; return; }
  assert_equals "$(sandbox_tmux show-options -gv prefix)" C-a "tmux runs without ~/.tmux.conf"

  enter_command 'mkdir project && cd project && git init -q && print "in ${PWD:t}: $EDITOR"'
  wait_for "new repository" screen_shows "in project: nvim" || return

  # Only the configuration makes Ctrl-S save the file.
  enter_command 'nvim notes.txt'
  wait_for "Neovim" neovim_says 'v:vim_did_enter' 1 || return
  type_text 'iWritten in Neovim'
  wait_for "typed text" screen_shows "Written in Neovim" || return
  press C-s
  wait_for "saved file" test -s "$PROJECT/notes.txt" || return
  assert_equals "$(<"$PROJECT/notes.txt")" "Written in Neovim"
  leave_insert_mode || return
  enter_command ':quit'
  wait_for "prompt" format_is '#{pane_current_command}' zsh || return

  # The message is written in the editor of ~/.gitconfig, which starts with ~/.gitmessage.
  enter_command 'gaa && gc'
  wait_for "commit template" screen_shows "# <type>(<scope>): <subject>" || return
  type_text 'idocs: add notes'
  wait_for "typed message" screen_shows "docs: add notes" || return
  leave_insert_mode || return
  enter_command ':wq'
  wait_for "commit" last_commit_is "docs: add notes" || return
  assert_equals "$("${NEW_ENV[@]}" git -C "$PROJECT" show --format= --name-only)" notes.txt

  if command -v rg >/dev/null; then
    # ~/.ripgreprc lets this find what is written with capitals, and in hidden files.
    enter_command 'mv notes.txt .notes.txt && clear && rg "written in"'
    wait_for "search result" screen_shows "1:Written in Neovim" || return
  fi
}

run_test_functions
stop_tmux_sandbox
run_tests
