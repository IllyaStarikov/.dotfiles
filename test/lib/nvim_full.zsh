#!/usr/bin/env zsh
# Helpers for tests that type into the complete Neovim configuration, with the installed plugins
# and a UI, the way it runs in a terminal.
#
# Usage: source it after test_helpers.zsh, then
#   nvim_full_setup || exit $?
#   trap nvim_full_cleanup EXIT
#   nvim_full_run app.py <<<"$lua_code"
#   expect_fact "What it means" key "expected value"
# The Lua code gets `child`, a Neovim that has the file open; see nvim_full.lua.
#
# The plugins are only read: CI=true keeps lazy.nvim from installing them, Mason is replaced by
# a stand-in, blink.cmp uses the matcher that it does not have to download, and `curl` fails, so
# that AI requests go nowhere.

typeset -gA fact

# Make a directory with the installed plugins that can be written to, for a test which checks that
# nothing is: blink.cmp gets a matcher that belongs to another release. It would download the right
# one into its directory, and note in the file `version` there that it did.
# Usage: link_nvim_plugins <directory of the installed plugins> <new directory>
link_nvim_plugins() {
  local plugin matcher="$2/blink.cmp/target/release"
  local -a links
  mkdir -p "$matcher" || return 1
  touch "$matcher"/libblink_cmp_fuzzy.{dylib,so}
  print -n v1.0.0 >"$matcher/version"
  # lazy.nvim does not take a link for a plugin, so only the entries of each one are links.
  for plugin in "$1"/*(N-/); do
    mkdir -p "$2/${plugin:t}"
    links=("$plugin"/*(DN))
    links=("${(@)links:#*/blink.cmp/target}")
    if (( ${#links} )); then
      ln -s "${links[@]}" "$2/${plugin:t}/" || return 1
    fi
  done
}

# Move HOME into a private directory that has the configuration and the installed plugins. Sets
# NVIM_FULL (that directory) and NVIM_FULL_FILES (where Neovim runs). Returns 77, after calling
# skip, when Neovim or the plugins are missing.
nvim_full_setup() {
  if ! command -v nvim >/dev/null 2>&1; then
    skip "nvim is not installed"
    return 77
  fi
  if ! nvim_plugins_synced; then
    skip "the Neovim plugins are not installed"
    return 77
  fi

  local data="${XDG_DATA_HOME:-$HOME/.local/share}/nvim" config entry
  # The shims of pyenv, among them formatters, look for their installation in HOME.
  [[ -z "${PYENV_ROOT:-}" && -d "$HOME/.pyenv" ]] && export PYENV_ROOT="$HOME/.pyenv"

  # The runner stops a file with SIGTERM, and zsh runs the EXIT trap only when it exits by itself.
  # timeout(1) sends the signal twice, and only the first one counts. A trap must not replace itself
  # with `trap ""` for that: when the second signal is handled inside the first one, zsh 5.9 goes on
  # with a trap that is gone, and crashes.
  typeset -gi NVIM_FULL_SIGNALS=0
  trap '(( NVIM_FULL_SIGNALS++ )) || exit 130' INT
  trap '(( NVIM_FULL_SIGNALS++ )) || exit 143' TERM

  # Short on purpose: the name of an undo file is the whole path of the edited file.
  NVIM_FULL="$(mktemp -d /tmp/nvim-full.XXXXXX)" || return 1
  NVIM_FULL="${NVIM_FULL:A}"
  export NVIM_FULL_FILES="$NVIM_FULL/files"
  export HOME="$NVIM_FULL/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  export CI=true
  unset NVIM NVIM_APPNAME NVIM_DEBUG NVIM_DEBUG_WORK VIMRUNTIME VIRTUAL_ENV CONDA_PREFIX
  unset TMUX TMUX_PANE KITTY_LISTEN_ON SSH_TTY MACHINE_TYPE HOSTNAME

  # A copy of the lockfile, because lazy.nvim writes it next to the configuration.
  config="$XDG_CONFIG_HOME/nvim"
  mkdir -p "$config" "$XDG_DATA_HOME/nvim/site" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
  for entry in "$DOTFILES_DIR"/src/neovim/*; do
    [[ "${entry:t}" == lazy-lock.json ]] || ln -s "$entry" "$config/${entry:t}"
  done
  cp "$DOTFILES_DIR/src/neovim/lazy-lock.json" "$config/"
  ln -s "$data/lazy" "$XDG_DATA_HOME/nvim/lazy"
  for entry in parser queries; do
    [[ -d "$data/site/$entry" ]] && ln -s "$data/site/$entry" "$XDG_DATA_HOME/nvim/site/$entry"
  done

  # Dotfiles without a private clone, so that this is a personal machine.
  export DOTFILES="$NVIM_FULL/dotfiles"
  mkdir -p "$DOTFILES" "$NVIM_FULL_FILES" "$NVIM_FULL/bin"
  ln -s "$DOTFILES_DIR/src" "$DOTFILES_DIR/config" "$DOTFILES/"

  print '#!/bin/sh\nexit 7' >"$NVIM_FULL/bin/curl"
  chmod +x "$NVIM_FULL/bin/curl"
  # Language servers that Mason has installed
  export PATH="$NVIM_FULL/bin:$PATH:$data/mason/bin"
}

nvim_full_cleanup() {
  trap '' INT TERM # also for rm, which a signal to the process group would stop
  [[ "${NVIM_FULL:-}" == */nvim-full.* ]] && rm -rf "$NVIM_FULL"
}

# Open files in the configured Neovim and run the Lua code on stdin, which drives it. Fills
# `fact` with what the code reports. Fails when it does not run to the end.
# Usage: nvim_full_run <file>...
nvim_full_run() {
  local script="$NVIM_FULL/script.lua" output line rc
  # What the code reports is printed after the session, so that has to end before the runner stops
  # the file (time_limit in test/runner.zsh). SECONDS counts from the start of the file, which may
  # have had a session before.
  local limit=$(( (${TEST_TIMEOUT:-120} - SECONDS) * 4 / 5 ))
  (( limit > 0 )) || limit=96 # The file has been started without the runner.

  {
    print -r -- "local child = dofile([[$DOTFILES_DIR/test/lib/nvim_full.lua]]).start(arg)"
    cat
    print -r -- "child.stop()"
  } >"$script"

  fact=()
  output="$(cd "$NVIM_FULL_FILES" && NVIM_FULL_LIMIT="$limit" \
    nvim -i NONE -n -u NONE -l "$script" "$@" 2>&1 </dev/null)"
  rc=$?
  for line in "${(f)output}"; do
    [[ "$line" == *=* ]] && fact[${line%%=*}]="${line#*=}"
  done
  (( rc == 0 )) || fail "The session ended early (status $rc): $output"
}

# Usage: expect_fact <description> <key> <value>
expect_fact() {
  test_case "$1"
  assert_equals "${fact[$2]-(not reported)}" "$3" && pass
}
