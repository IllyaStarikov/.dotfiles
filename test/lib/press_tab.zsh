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
# $ZDOTDIR and no other settings.
# Usage: press_tab <command line> [startup file, $ZDOTDIR/tab.zsh by default] [command...]
press_tab() {
  setopt local_options extended_glob
  local chunk output="" startup="${2:-$ZDOTDIR/tab.zsh}"
  local -a shell=("${@[3,-1]}")
  ((${#shell})) || shell=(env -u FPATH TERM=xterm zsh -d -i)
  # The shell shows the choices as soon as it has a prompt, then exits. TMOUT ends one
  # that waits for input all the same.
  cat >"$startup" <<EOF
stty rows 100 columns 200
TMOUT=30
zle-line-init() {
  BUFFER=${(qq)1} CURSOR=\$#BUFFER
  zle list-choices
  BUFFER=exit
  zle accept-line
}
zle -N zle-line-init
EOF
  zpty press_tab "${(@q)shell}"
  while zpty -r press_tab chunk; do
    output+="$chunk"
  done
  zpty -d press_tab
  output="${output//$'\e['[0-9;?]#[a-zA-Z]/ }" # terminal control sequences
  OFFERED=(${=${output//$'\r'/ }})
}
