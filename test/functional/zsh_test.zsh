#!/usr/bin/env zsh
# Starts an interactive shell with this checkout's zshenv and zshrc in a private
# HOME and checks the state it ends up in, then types into one on a terminal.
#
# More about the same shell: unit/config/zsh_startup_test.zsh (PATH, caches, fzf),
# keybindings_test.zsh, completion_test.zsh and aliases_test.zsh.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

describe "Zsh configuration functional tests"

# One shell answers all the state checks. Each line is "RESULT <name> <value>".
new_sandbox state
make_stub "$STUBS/nvim" ''
# On Linux, install.sh puts it into ~/.local/bin, which is not in the PATH of the sandbox.
(( ! ${+commands[starship]} )) || ln -s "${commands[starship]}" "$STUBS/"
sandbox_zsh -ic '
  for name in HISTFILE HISTSIZE SAVEHIST EDITOR VISUAL LANG KEYTIMEOUT RIPGREP_CONFIG_PATH \
    DOTFILES PATH; do
    print -r -- "RESULT $name ${(P)name}"
  done
  for name in autocd interactivecomments histignoredups histignorespace sharehistory \
    histreduceblanks globdots flowcontrol; do
    print -r -- "RESULT $name $options[$name]"
  done
  print -r -- "RESULT gs $aliases[gs]"
  print -r -- "RESULT update $aliases[update]"
  print -r -- "RESULT compdef ${+functions[compdef]}"
  print -r -- "RESULT theme_completion $_comps[theme]"
  print -r -- "RESULT unique_path ${#${(@u)path}} of ${#path}"
  print -r -- "RESULT has_starship ${+commands[starship]}"
  print -r -- "RESULT prompt ${(q)PROMPT}"
  print -r -- "RESULT end reached"
' >"$SANDBOX/state"
typeset -A STATE=()
while read -r marker name value; do
  [[ "$marker" == *RESULT ]] && STATE[$name]="$value"
done <"$SANDBOX/state"
readonly STATE_ERRORS="$(sandbox_errors)" STATE_HOME="$SANDBOX"

test_shell_starts_without_errors() {
  assert_empty "$STATE_ERRORS"
  assert_equals "${STATE[end]}" reached
}

test_environment() {
  assert_equals "${STATE[DOTFILES]}" "$STATE_HOME/.dotfiles"
  assert_equals "${STATE[EDITOR]}" nvim
  assert_equals "${STATE[VISUAL]}" nvim
  assert_equals "${STATE[LANG]}" en_US.UTF-8
  # Only zshenv sets these.
  assert_equals "${STATE[KEYTIMEOUT]}" 1
  assert_equals "${STATE[RIPGREP_CONFIG_PATH]}" "$STATE_HOME/.ripgreprc"
}

test_path_has_the_scripts_once() {
  assert_contains ":${STATE[PATH]}:" ":$STATE_HOME/.dotfiles/src/scripts:"
  local -a counts=(${=STATE[unique_path]})
  assert_greater_than "${counts[1]}" 1
  assert_equals "${counts[1]}" "${counts[3]}" "PATH has duplicates"
}

test_history_and_options() {
  assert_equals "${STATE[HISTFILE]}" "$STATE_HOME/.zsh_history"
  assert_equals "${STATE[HISTSIZE]}" 100000
  assert_equals "${STATE[SAVEHIST]}" 100000
  local name
  for name in autocd interactivecomments histignoredups histignorespace sharehistory \
    histreduceblanks globdots; do
    assert_equals "${STATE[$name]}" on "$name"
  done
  assert_equals "${STATE[flowcontrol]}" off "Ctrl-S and Ctrl-Q would not reach the line editor"
}

test_aliases_and_completion_are_loaded() {
  assert_equals "${STATE[gs]}" "git status"
  assert_equals "${STATE[update]}" '$DOTFILES/src/setup/update.sh'
  assert_equals "${STATE[compdef]}" 1
  assert_equals "${STATE[theme_completion]}" _theme
}

test_starship_draws_the_prompt() {
  [[ "${STATE[has_starship]}" == 0 ]] && { skip "starship is not installed"; return; }
  assert_contains "${STATE[prompt]}" starship
}

# Read from the shell on the terminal until its new output matches a pattern.
# SCREEN is that output. Fails after 20 seconds.
wait_for_screen() {
  local chunk
  local -F deadline=$((SECONDS + 20))
  SCREEN=""
  while (( SECONDS < deadline )); do
    if zpty -rt shell chunk; then
      SCREEN+="$chunk"
      [[ "$SCREEN" == *${~1}* ]] && return 0
    else
      zselect -t 2
    fi
  done
  fail "$2: ${(V)SCREEN[-300,-1]}"
}

test_typing_at_a_terminal() {
  zmodload zsh/zpty zsh/zselect
  # zshrc sets the shape of the cursor: for insert mode, for normal mode, for a command.
  local SCREEN beam=$'\e\\[6 q' block=$'\e\\[2 q' started=$'\e\\[0 q'
  local -F SECONDS=0
  new_sandbox terminal
  make_stub "$STUBS/git" '[[ "$1" == status ]] && print -r -- "STUB<$*>"; exit 0'

  zpty -b shell sandbox_env "$ZSH_BIN" -i || { fail "no pseudo terminal"; return; }
  {
    wait_for_screen "$beam" "no prompt in insert mode" || return
    # The alias expands and the command runs.
    zpty -wn shell $'gs\r'
    wait_for_screen "STUB<status>*$beam" "gs did not run git status" || return
    # Escape leaves insert mode; i goes back to it.
    zpty -wn shell $'\e'
    wait_for_screen "$block" "Escape did not enter normal mode" || return
    zpty -wn shell i
    wait_for_screen "$beam" "i did not enter insert mode" || return
    assert_not_contains "$SCREEN" "maximum nested function level"
    # After a failed command, the line editor forgets the highlight of the last suggestion.
    zpty -wn shell $'_ZSH_AUTOSUGGEST_LAST_HIGHLIGHT=stale; false\r'
    wait_for_screen "$started*$beam" "no prompt after a failed command" || return
    zpty -wn shell $'print -r -- "RESULT ${_ZSH_AUTOSUGGEST_LAST_HIGHLIGHT:-forgotten}"\r'
    wait_for_screen "RESULT (stale|forgotten)*$beam" "the highlight was not printed" || return
    assert_contains "$SCREEN" "RESULT forgotten" "nothing was cleaned up after the failed command"
    # Ctrl-X r recovers a stuck line editor.
    zpty -wn shell $'\x18r'
    wait_for_screen "ZLE state reset" "Ctrl-X r did not reset the line editor" || return
    # A command typed after a space stays out of the history, which all shells share.
    zpty -wn shell $' echo leading-marker\r'
    wait_for_screen "$started*leading-marker*$beam" "the first echo did not run" || return
    zpty -wn shell $'echo normal-marker\r'
    wait_for_screen "$started*normal-marker*$beam" "the second echo did not run" || return
    assert_contains "$(<"$SANDBOX/.zsh_history")" "echo normal-marker"
    assert_not_contains "$(<"$SANDBOX/.zsh_history")" "leading-marker"
  } always {
    zpty -d shell
  }
}

run_test_functions
run_tests
rc=$?
cleanup_test
exit $rc
