#!/usr/bin/env zsh
# install_sandbox.zsh - Run src/setup scripts without reaching the machine
#
# Source it after test_helpers.zsh. Each new_sandbox is a private HOME with a copy of the
# setup code in ~/.dotfiles, and a PATH that holds only fake commands and an explicit list
# of harmless tools. A command that is in neither fails with "command not found", so a
# script under test cannot reach the real brew, sudo, defaults or Neovim.
#
#   new_sandbox                     # sets SANDBOX, SB_HOME, SB_REPO and SB_CALLS
#   fake brew '[ "$1" != list ]'    # /bin/sh body; every call is recorded in SB_CALLS
#   run_install --core              # execute install.sh; sets OUT, OUT_END and RC
#   run_install_code macos full 'setup_neovim'   # source it and call parts of it
#   calls                           # print the recorded calls, one per line

SANDBOX_TOOLS=(
  awk basename bash cat chmod cmp cp cut date dirname env file find grep head id jq ln ls
  mkdir mktemp mv readlink rm sed sh sha256sum shasum sort tail tar tee touch tr uname wc
  xargs yes zsh
)

# Usage: new_sandbox [tool to leave out]...
new_sandbox() {
  local tool entry
  local -a links=()
  SANDBOX="$(mktemp -d "$TEST_TMP_DIR/install.XXXXXX")"
  SB_HOME="$SANDBOX/home"
  SB_REPO="$SB_HOME/.dotfiles"
  SB_CALLS="$SANDBOX/calls"
  mkdir -p "$SB_REPO/src/neovim" "$SANDBOX"/{bin,tools,tmp,zdotdir}
  : >"$SB_CALLS"

  # Copies of what the setup scripts run or write to, links to what they only link to.
  cp -R "$DOTFILES_DIR/config" "$SB_REPO/"
  cp -R "$DOTFILES_DIR"/src/{setup,lib,git} "$SB_REPO/src/"
  cp "$DOTFILES_DIR/src/neovim/lazy-lock.json" "$SB_REPO/src/neovim/"
  for entry in "$DOTFILES_DIR"/src/*(DN); do
    [[ -e "$SB_REPO/src/${entry:t}" ]] || links+=("$entry")
  done
  ln -s "${links[@]}" "$SB_REPO/src/"

  links=()
  for tool in "${SANDBOX_TOOLS[@]}"; do
    (( ${@[(Ie)$tool]} )) && continue
    entry="$(whence -p "$tool")" && links+=("$entry")
  done
  ln -s "${links[@]}" "$SANDBOX/tools/"

  # What every mode of install.sh calls, successful and silent.
  fake hostname 'echo testhost'
  fake sleep
  fake sudo
  fake git
  fake curl 'exit 1'
}

# Create a command that records its name and arguments, then runs a /bin/sh body.
# Usage: fake <name> [body]
fake() {
  {
    print -r -- '#!/bin/sh'
    print -r -- "printf '%s\\n' \"$1 \$*\" >>'$SB_CALLS'"
    print -r -- "${2:-exit 0}"
  } >"$SANDBOX/bin/$1"
  chmod +x "$SANDBOX/bin/$1"
}

calls() {
  cat "$SB_CALLS"
}

# Everything below a directory, with symlink targets, one entry per line.
tree_listing() {
  zmodload -F zsh/stat b:zstat
  local entry
  for entry in "$1"/**/*(DNon); do
    print -r -- "${entry#$1/} $(zstat +link "$entry")"
  done
}

# Run a command in the sandbox's environment. Sets OUT (both streams), OUT_END (its last
# lines, for messages) and RC.
in_sandbox() {
  RC=0
  OUT="$(cd "$SB_HOME" && env -i \
    HOME="$SB_HOME" ZDOTDIR="$SANDBOX/zdotdir" TMPDIR="$SANDBOX/tmp" \
    PATH="$SANDBOX/bin:$SANDBOX/tools" SHELL=/bin/zsh USER=tester TERM=dumb \
    DOTFILES_SKIP_THEME_CACHE=1 "$@" </dev/null 2>&1)" || RC=$?
  OUT_END="${(F)${(@f)OUT}[-5,-1]}"
}

run_install() {
  in_sandbox zsh -f "$SB_REPO/src/setup/install.sh" "$@"
}

# Source install.sh as if on the given system and run code after detect_system.
# Usage: run_install_code <macos|apt|dnf|pacman> <full|core|symlinks> <code>
run_install_code() {
  local ostype=darwin
  if [[ "$1" != macos ]]; then
    ostype=linux-gnu
    fake "${${1/#%apt/apt-get}}"
  fi
  in_sandbox zsh -f -c '
    OSTYPE="$1"
    source "$2" "$3"
    detect_system
    eval "$4"
  ' install "$ostype" "$SB_REPO/src/setup/install.sh" "$2" "$3"
}
