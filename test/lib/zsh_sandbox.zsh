#!/usr/bin/env zsh
# Start real shells with src/zsh/zshenv and src/zsh/zshrc in a private HOME.
#
#   new_sandbox my_case
#   make_stub "$STUBS/nvim" ''
#   output="$(sandbox_zsh -ic 'print -r -- "RESULT $EDITOR"')"
#   assert_contains "$output" "RESULT nvim"
#
# Look for a marker such as RESULT in the output: zshrc also prints escape
# sequences that set the cursor shape. Errors are in "$SANDBOX/stderr".
#
# Source test_helpers.zsh first.

readonly ZSH_BIN="${commands[zsh]}"
readonly BREW_BIN=/opt/homebrew/bin
readonly SYSTEM_PATH=/usr/bin:/bin:/usr/sbin:/sbin
# Keeps tmux away from the live server. Left out where tmux is not installed, as in
# test_helpers.zsh. In a login shell Homebrew comes first: do not run tmux in one.
readonly TMUX_GUARD="${commands[tmux]:+$DOTFILES_DIR/test/lib/guard:}"

# More variables for sandbox_zsh, as NAME=value.
typeset -a SANDBOX_ENV=()

# Create a home directory with the zsh files linked into it. Sets SANDBOX, the
# home, and STUBS, a directory that starts out first in PATH. Each case needs a
# home of its own: a completion dump that exists hides a mistake in fpath.
new_sandbox() {
  local file
  SANDBOX="$TEST_TMP_DIR/zsh-sandbox/$1"
  STUBS="$SANDBOX/stubs"
  rm -rf "$SANDBOX"
  mkdir -p "$SANDBOX/.dotfiles/src/zsh/completions" "$SANDBOX/.ssh" "$STUBS"
  for file in "$DOTFILES_DIR"/src/zsh/*(N.) "$DOTFILES_DIR"/src/zsh/completions/*(N.); do
    ln -s "$file" "$SANDBOX/.dotfiles/${file#$DOTFILES_DIR/}"
  done
  ln -s .dotfiles/src/zsh/zshrc "$SANDBOX/.zshrc"
  ln -s .dotfiles/src/zsh/zshenv "$SANDBOX/.zshenv"
  : >"$SANDBOX/log"
}

# Run zsh in the sandbox with a clean environment, so that nothing the caller
# has set can satisfy a check. Usage: sandbox_zsh <zsh args>
# SANDBOX_PATH and SANDBOX_ENV change that environment.
sandbox_zsh() {
  sandbox_env "$ZSH_BIN" "$@" 2>"$SANDBOX/stderr" </dev/null
}

# The same on a pseudo terminal, where zsh also has its line editor. sandbox_zsh has
# none, unless it finds the terminal that the tests were started from.
sandbox_terminal_zsh() {
  zmodload zsh/zpty || return
  local output="$SANDBOX/terminal-output" ignored
  zpty sandbox_terminal "sandbox_env ${(q)ZSH_BIN} ${(j: :)${(@q)@}} \
    >${(q)output} 2>${(q)SANDBOX}/stderr"
  # This waits until the shell has ended.
  while zpty -r sandbox_terminal ignored; do :; done
  zpty -d sandbox_terminal
  cat "$output"
}

# Run a command with the environment of sandbox_zsh. Usage: sandbox_env <command>
sandbox_env() {
  env -i HOME="$SANDBOX" TERM=xterm-256color STUB_LOG="$SANDBOX/log" \
    PATH="${SANDBOX_PATH:-$STUBS:$TMUX_GUARD$BREW_BIN:/usr/local/bin:$SYSTEM_PATH}" \
    DOTFILES_SKIP_ZINIT_INSTALL=1 "${SANDBOX_ENV[@]}" "$@"
}

# Print what the last shell wrote to stderr.
sandbox_errors() {
  cat "$SANDBOX/stderr"
}

# Create an executable that logs its name and arguments, then runs a zsh body.
# Usage: make_stub <path> <body>
make_stub() {
  mkdir -p "${1:h}"
  {
    print -r -- "#!$ZSH_BIN -f"
    print -r -- 'print -r -- "${0:t} $*" >>"$STUB_LOG"'
    print -r -- "$2"
  } >"$1"
  chmod +x "$1"
}
