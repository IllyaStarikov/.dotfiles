#!/usr/bin/env zsh
# Test: what the README files under src/neovim say can be followed.
# unit/config/docs_links_test.zsh checks their links.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim README files"

readmes=("$DOTFILES_DIR"/src/neovim/**/README.md(N))

test_quoted_module_names_have_no_config_prefix() {
  local found
  found="$(grep -nE "require\(?[\"' ]*config\." $readmes)"
  assert_equals "$found" "" "the modules are core.*, not config.core.*"
}

test_quoted_commands_exist() {
  READMES="${(F)readmes}" nvim_sandbox_config <<'LUA'
-- lazy.nvim sends this after startup; some commands are defined only then.
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
-- The sandbox has no plugins, so these are taken on trust.
local from_plugins = {
  "^Lazy$", "^LuaSnipListAvailable$", "^Mason$", "^MasonUpdate$", "^Telescope$", "^TS%u%a+$",
}
local checked = 0
for _, file in ipairs(vim.split(vim.env.READMES, "\n")) do
  for _, line in ipairs(vim.fn.readfile(file)) do
    for name in line:gmatch("%f[:]:(%u%a+)") do
      checked = checked + 1
      local known = vim.fn.exists(":" .. name) == 2
      for _, pattern in ipairs(from_plugins) do
        known = known or name:find(pattern) ~= nil
      end
      assert(known, file .. " mentions :" .. name .. ", which does not exist")
    end
  end
end
assert(checked > 0, "no commands found")
LUA
}

run_test_functions
run_tests
