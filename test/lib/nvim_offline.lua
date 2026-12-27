-- Keeps the complete configuration from downloading anything and from writing into the installed
-- plugins. A test that starts Neovim with those plugins runs this before the configuration:
--   nvim --cmd "lua dofile(vim.env.TEST_DIR .. '/lib/nvim_offline.lua').setup()"
-- A test that has its own stand-in for Mason, or needs the real one, calls only use_lua_matcher().

local M = {}

--- Make blink.cmp use its matcher in Lua. For the other one it writes into the directory of the
--- plugin, whenever the installed one is missing or belongs to another release.
function M.use_lua_matcher()
  local config = vim.fn.stdpath("config")
  package.preload["plugins.completion"] = function()
    local options = dofile(config .. "/plugins/completion.lua")
    options.fuzzy.implementation = "lua"
    return options
  end
end

--- Replace Mason, which would download its registry and install the missing tools.
function M.replace_mason()
  local function nothing() end
  for name, module in pairs({
    ["mason"] = { setup = nothing },
    ["mason-lspconfig"] = { setup = nothing },
    ["mason-registry"] = {
      refresh = nothing,
      on = nothing,
      sources = { append = nothing },
      get_installed_package_names = function()
        return {}
      end,
      has_package = function()
        return false
      end,
    },
  }) do
    package.preload[name] = function()
      return module
    end
  end
end

function M.setup()
  M.use_lua_matcher()
  M.replace_mason()
end

return M
