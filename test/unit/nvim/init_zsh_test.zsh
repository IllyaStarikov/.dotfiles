#!/usr/bin/env zsh
# Test: src/neovim/init.lua with the installed plugins.
#
# Starts the complete config (see test/lib/nvim_full.zsh) and checks that every module and the
# language servers came up. core_startup_test.zsh tests init.lua in more detail without plugins,
# also on machines that have none.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

describe "Neovim config with its plugins"

if command -v nvim >/dev/null; then
  test_case "Neovim is new enough for the plugins"
  answer="$(nvim --clean --headless -c 'lua io.stdout:write(vim.fn.has("nvim-0.12"))' -c 'qa!')"
  assert_equals "$answer" "1" "The config needs 0.12, this is $(nvim --version | head -1)" && pass
fi

nvim_full_setup || exit $?
trap nvim_full_cleanup EXIT

nvim_full_run <<'LUA'
child.report("failed modules", child.lua([[
  local failed = {}
  for _, name in ipairs({ "core", "ui", "keymaps", "autocmds", "plugins", "commands", "fixy" }) do
    -- Not package.loaded: it also has an entry for a module that raised an error.
    local ok, err = pcall(require, name)
    if not ok then
      table.insert(failed, name .. ": " .. tostring(err))
    end
  end
  return table.concat(failed, "\n")
]]))
child.report("reported errors", child.lua([[
  return vim.g.dotfiles_load_errors and table.concat(vim.g.dotfiles_load_errors, "\n")
    or "init.lua did not reach its end"
]]))
child.report("servers", child.lua([[
  return table.concat(vim.tbl_filter(vim.lsp.is_enabled, { "lua_ls", "pyright" }), " ")
]]))
LUA
expect_fact "Every module loads" "failed modules" ""
expect_fact "init.lua reports no error" "reported errors" ""
expect_fact "The language servers are enabled" "servers" "lua_ls pyright"

test_case "A headless start prints nothing"
# As in nvim_full.lua: with its other matcher, blink.cmp can write into the installed plugin.
lua_matcher="lua package.preload['plugins.completion'] = function()
  local options = dofile(vim.fn.stdpath('config') .. '/plugins/completion.lua')
  options.fuzzy.implementation = 'lua'
  return options
end"
output="$(nvim --headless -i NONE --cmd "$lua_matcher" -c 'qa!' 2>&1)"
assert_equals "$?:$output" "0:" && pass

run_tests
