--------------------------------------------------------------------------------
-- init.lua - Neovim configuration entry point
--
-- DESCRIPTION:
--   Main entry point for Neovim configuration. Sets up module paths,
--   loads work-specific overrides, and initializes the configuration system.
--
-- LOADING ORDER:
--   1. Package path setup (support dotfiles structure)
--   2. Work-specific early initialization (if present)
--   3. Core configuration (lazy.nvim, options, keymaps)
--   4. Plugin loading
--   5. Work-specific late overrides
--
-- STRUCTURE:
--   src/neovim/       - Configuration modules (flat structure)
--   ├── core/         - Core settings (options, performance)
--   ├── keymaps/      - Key bindings by category
--   ├── plugins/      - Plugin specifications
--   ├── snippets/     - Language-specific snippets
--   └── *.lua         - Config modules (lsp.lua, ui.lua, commands.lua, etc.)
--
-- USAGE:
--   Symlinked to ~/.config/nvim/init.lua
--   or loaded directly from ~/.dotfiles/src/neovim/
--
-- FEATURES:
--   - Supports running from dotfiles or standard location
--   - Work-specific overrides for Google/Garmin environments
--   - Lazy loading with lazy.nvim
--   - Modern Lua configuration
--   - Comprehensive error handling
--------------------------------------------------------------------------------

-- Set dotfiles path globally for use throughout the config
-- Uses DOTFILES environment variable if set, otherwise falls back to default
vim.g.dotfiles = vim.env.DOTFILES or vim.fn.expand("~/.dotfiles")

-- Detect if we're running in headless mode or CI
local is_headless = #vim.api.nvim_list_uis() == 0
local is_ci = vim.env.CI or vim.env.CI_MODE or vim.env.GITHUB_ACTIONS

-- Add the config directory to the Lua package path
-- This ensures modules can be found regardless of how nvim is invoked
local config_path = vim.fn.stdpath("config") or vim.fn.expand("~/.config/nvim")

-- Detect if we're running from dotfiles or standard config
local init_file = debug.getinfo(1, "S").source:sub(2) -- Remove @ prefix
local init_dir = vim.fn.fnamemodify(init_file, ":h")

-- Lua's default search paths start with the current directory ("./?.lua", "./?.so").
-- Keep only absolute entries, so that opening Neovim in a project which happens to have a
-- ui.lua or lsp.lua never runs that file in place of the module below.
local function absolute_entries(search_path)
  local entries = vim.tbl_filter(function(entry)
    return vim.startswith(entry, "/")
  end, vim.split(search_path, ";", { plain = true }))
  return table.concat(entries, ";")
end
package.path = absolute_entries(package.path)
package.cpath = absolute_entries(package.cpath)

-- Add the directory containing init.lua to the package path
package.path = package.path .. ";" .. init_dir .. "/?.lua"
package.path = package.path .. ";" .. init_dir .. "/?/init.lua"

-- Also add standard config path if different
if init_dir ~= config_path then
  package.path = package.path .. ";" .. config_path .. "/?.lua"
  package.path = package.path .. ";" .. config_path .. "/?/init.lua"
end

-- Support dotfiles structure explicitly
local dotfiles_config = vim.g.dotfiles .. "/src/neovim"
if vim.fn.isdirectory(dotfiles_config) == 1 and dotfiles_config ~= init_dir then
  package.path = package.path .. ";" .. dotfiles_config .. "/?.lua"
  package.path = package.path .. ";" .. dotfiles_config .. "/?/init.lua"
end

-- The plugins need Neovim 0.12. On an older one, set the basic options and stop here.
if vim.fn.has("nvim-0.12") == 0 then
  pcall(require, "core")
  local version = vim.version()
  local found = ("%d.%d.%d"):format(version.major, version.minor, version.patch)
  vim.notify(
    "This config needs Neovim 0.12 or newer. This is " .. found .. ": only basic options are set.",
    vim.log.levels.ERROR
  )
  return
end

-- What failed to load, for scripts and headless runs, where the notification is not seen.
-- Kept in a local until the end: reading vim.g returns a copy.
local load_errors = {}
local function report_load_error(message)
  table.insert(load_errors, message)
  vim.notify("Failed to load " .. message, vim.log.levels.ERROR)
end

-- Detect a work machine. This must happen before ANY other configuration.
local work_init_ok, work_init = pcall(require, "work-init")
if work_init_ok then
  work_init.init()
else
  report_load_error("work-init: " .. tostring(work_init))
end

-- Initialize error handling first (with pcall for safety)
local ok, error_handler = pcall(require, "error-handler")
if ok then
  error_handler.init()
end

-- Initialize debug logging system if in debug mode
local logging_ok, logging = pcall(require, "logging")
if logging_ok and logging.is_debug_enabled() then
  logging.init()
end

-- Load utils for protected requires
local utils_ok, utils = pcall(require, "utils")
if not utils_ok then
  -- Fallback if utils not available — must match the real signature:
  -- `safe_require(name) -> (module, ok)` per utils.lua, not pcall's (ok, mod).
  utils = {
    safe_require = function(module)
      local req_ok, mod = pcall(require, module)
      return mod, req_ok
    end,
  }
end

-- Load core configuration modules with error protection and fallback
local modules = {
  "core", -- Core Vim options and settings
  "ui", -- UI-related settings and appearance
  "keymaps", -- Key mappings
  "autocmds", -- Autocommands
  "plugins", -- Plugin management with lazy.nvim
  "commands", -- Custom commands
  "fixy", -- Fixy formatter integration
}

for _, module in ipairs(modules) do
  local mod_ok, result = pcall(require, module)
  if not mod_ok then
    report_load_error(module .. ": " .. tostring(result))
    -- Continue loading other modules
  elseif module == "core" then
    vim.list_extend(load_errors, result.load_errors) -- it has reported these itself
  end
end
vim.g.dotfiles_load_errors = load_errors

-- Load the theme once lazy.nvim has finished loading plugins.
-- Skip in headless/CI mode where there is no UI to theme.
if not (is_headless or is_ci) then
  vim.api.nvim_create_autocmd("User", {
    pattern = "LazyVimStarted",
    callback = function()
      local ui = utils.safe_require("ui")
      if ui and ui.setup_theme then
        ui.setup_theme()
      end
    end,
  })
end

-- Apply work-specific overrides if available
-- This should happen after base config but before LSP setup
local work = utils.safe_require("work")
---@diagnostic disable-next-line: undefined-field
if work and work.apply_overrides then
  ---@diagnostic disable-next-line: undefined-field
  work.apply_overrides()
end

-- LSP setup is now handled by lazy.nvim after all plugins are loaded
-- See plugins.lua for the setup timing
