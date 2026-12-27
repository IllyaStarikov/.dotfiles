#!/usr/bin/env zsh
# Helpers for tests that drive a real Neovim through its RPC interface.
#
# Usage: source it after test_helpers.zsh, then
#   nvim_embed_setup blink.cmp LuaSnip || exit 77
#   output="$(nvim_embed_run <<<"$lua_code")"
# The Lua code gets `embed`, the module in nvim_embed.lua.

# Skip the test, or fail its file where the plugins have to be there: a skip would hide that a
# plugin has a new name or is gone.
# Usage: _nvim_embed_missing <program or plugin>
_nvim_embed_missing() {
  if [[ "${REQUIRE_NVIM_PLUGINS:-0}" == 1 ]]; then
    fail "$1 is not installed, but REQUIRE_NVIM_PLUGINS is set"
    exit 1
  fi
  skip "$1 is not installed"
  return 77
}

# Find the installed plugins, then move HOME and the XDG directories below
# TEST_TMP_DIR. When a plugin or nvim is missing, it calls skip and returns 77,
# or ends the file as failed with REQUIRE_NVIM_PLUGINS=1.
nvim_embed_setup() {
  local data="${XDG_DATA_HOME:-$HOME/.local/share}/nvim" plugin

  command -v nvim >/dev/null 2>&1 || { _nvim_embed_missing nvim; return }
  for plugin in "$@"; do
    [[ -d "$data/lazy/$plugin" ]] || { _nvim_embed_missing "Neovim plugin $plugin"; return }
  done

  export NVIM_TEST_DATA="$data"
  export HOME="$TEST_TMP_DIR/nvim-embed-home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset NVIM NVIM_APPNAME
  mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
  ln -sfn "$DOTFILES_DIR/src/neovim" "$XDG_CONFIG_HOME/nvim"
}

# Run the Lua code on stdin in a driving Neovim and print what it prints.
nvim_embed_run() {
  local script
  script="$(mktemp "$TEST_TMP_DIR/nvim-embed.XXXXXX")" || return 1
  {
    print -r -- "local embed = dofile([[${DOTFILES_DIR}/test/lib/nvim_embed.lua]])"
    cat
  } >"$script"
  (cd "$HOME" && nvim -i NONE -n -u NONE -l "$script" 2>&1)
}
