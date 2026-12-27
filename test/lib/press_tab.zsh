#!/usr/bin/env zsh
# Press Tab after a command line and read what zsh offers. Completion works only in the
# line editor, so the shell runs on a pseudo-terminal.
#
#   print 'autoload -Uz compinit && compinit -u -D; source $ZDOTDIR/tab.zsh' >"$ZDOTDIR/.zshrc"
#   press_tab "git --"
#   assert_not_equals "${OFFERED[(Ie)--version]}" 0 "--version is not offered"
#
# Source test_helpers.zsh first, and skip when `zmodload zsh/zpty` fails.

# Set OFFERED to the words that a shell shows for a command line. This overwrites the startup
# file, which the shell has to read last. Without a command, zsh starts with the .zshrc in
# $ZDOTDIR and no other settings. The test fails when the shell has not ended after 20 seconds,
# or $PRESS_TAB_LIMIT.
# Usage: press_tab <command line> [startup file, $ZDOTDIR/tab.zsh by default] [command...]
press_tab() {
  setopt local_options extended_glob
  local chunk REPLY output="" startup="${2:-$ZDOTDIR/tab.zsh}"
  local -a reply shell=("${@[3,-1]}")
  ((${#shell})) || shell=(env -u FPATH TERM=xterm zsh -d -i)
  # The shell shows the choices as soon as it has a prompt, then exits.
  cat >"$startup" <<EOF
stty rows 100 columns 200
zle-line-init() {
  BUFFER=${(qq)1} CURSOR=\$#BUFFER
  zle list-choices
  BUFFER=exit
  zle accept-line
}
zle -N zle-line-init
EOF
  # A shell that has not read the startup file waits for input. TMOUT is no help: on macOS it
  # often does not end a shell.
  zmodload zsh/zselect
  if ! zpty -b press_tab "${(@q)shell}"; then
    fail "zpty has not started the shell"
    return 1
  fi
  local -i terminal=$REPLY limit=${PRESS_TAB_LIMIT:-20} state=0
  local -i deadline=$((SECONDS + limit))
  # zpty -r returns 1 while there is nothing to read, and 2 after the end of the shell.
  while ((state != 2 && SECONDS < deadline)); do
    zpty -r press_tab chunk
    state=$?
    case $state in
      0) output+="$chunk" ;;
      1) zselect -t 10 -r $terminal ;;
    esac
  done
  zpty -d press_tab
  output="${output//$'\e['[0-9;?]#[a-zA-Z]/ }" # terminal control sequences
  OFFERED=(${=${output//$'\r'/ }})
  ((state == 2)) && return
  fail "The shell has not ended $limit s after its start: $1<Tab>"$'\n'"It printed: ${(V)OFFERED}"
}
