#!/usr/bin/env zsh
# What a start of Neovim loads. This decides how long a start takes, but unlike
# the time it does not depend on how busy the machine is.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

describe "Neovim startup"

command -v nvim >/dev/null || skip_file "nvim is not installed"
nvim_plugins_synced || skip_file "the Neovim plugins are not installed"
setup_test

# A personal machine: the private clone can add plugins on a work machine.
export DOTFILES="$TEST_TMP_DIR/dotfiles"
mkdir -p "$DOTFILES"
ln -s "$DOTFILES_DIR/src" "$DOTFILES_DIR/config" "$DOTFILES/"

# Start Neovim without a file, run Lua code and print everything it writes. The
# proxy is a closed port: lazy.nvim downloads plugins that are missing. With its
# other matcher, blink.cmp can write into the installed plugin.
nvim_after_start() {
  https_proxy=http://127.0.0.1:9 nvim --headless -i NONE \
    --cmd "lua dofile(vim.env.TEST_DIR .. '/lib/nvim_offline.lua').use_lua_matcher()" \
    -u "$DOTFILES_DIR/src/neovim/init.lua" \
    -c "lua vim.api.nvim_create_autocmd('VimEnter', { callback = function() $1 end })" \
    -c 'autocmd VimEnter * qa!' 2>&1
}

# A plugin without a trigger (event, cmd, ft or keys) loads at every start. If one
# has to, raise the limit together with the change that adds it.
test_at_most_eight_plugins_load() {
  local output
  output="$(nvim_after_start '
    for name, plugin in pairs(require("lazy.core.config").plugins) do
      if plugin._.loaded then io.write("LOADED ", name, "\n") end
    end')"
  local -a loaded=("${(@o)${(@M)${(@f)output}:#LOADED *}#LOADED }")
  assert_contains "$output" "LOADED lazy.nvim" || return
  assert_less_than "${#loaded}" 9 "Loaded without a file: $loaded"
}

test_every_part_of_the_configuration_loads() {
  # A clean start prints nothing, so an error message shows up here as well.
  assert_equals "$(nvim_after_start '
    local parts = { "autocmds", "commands", "core.options", "keymaps", "lazy", "lsp", "ui" }
    for _, name in ipairs(parts) do
      if not package.loaded[name] then io.write("missing: ", name, "\n") end
    end
    io.write("checked")')" "checked"
}

run_test_functions
cleanup_test
run_tests
