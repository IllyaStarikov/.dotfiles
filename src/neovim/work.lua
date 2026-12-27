--
-- work.lua
-- Work-specific override system using .dotfiles.private repository
--

local M = {}

-- Work config path - uses the private repo
local WORK_CONFIG_PATH = vim.g.dotfiles .. "/.dotfiles.private"

-- Company profile of this machine, or nil for a personal one
local function get_work_profile()
  local work_init = require("work-init")
  return work_init.is_work_env() and work_init.detect_machine_type() or nil
end

-- Run companies/<profile>/work_nvim.lua, which is optional.
-- The errors name the full path because Lua shortens long ones in its messages.
local function load_work_config(profile)
  local work_nvim_path = WORK_CONFIG_PATH .. "/companies/" .. profile .. "/work_nvim.lua"
  if vim.fn.filereadable(work_nvim_path) == 0 then
    return
  end
  local ok, work_config = pcall(dofile, work_nvim_path)
  if not ok then
    error(work_nvim_path .. ": " .. tostring(work_config), 0)
  end
  if type(work_config) ~= "table" or type(work_config.setup) ~= "function" then
    error(work_nvim_path .. " does not return a table with a setup() function", 0)
  end
  local setup_ok, err = pcall(work_config.setup)
  if not setup_ok then
    error(work_nvim_path .. ": " .. tostring(err), 0)
  end
end

-- Apply work-specific overrides
-- Returns true when they are applied, false when loading them failed (the error has been
-- shown), and nil when this machine has no work profile
function M.apply_overrides()
  -- Check if private repo exists
  if vim.fn.isdirectory(WORK_CONFIG_PATH) == 0 then
    -- Silently return - private repo is optional
    return nil
  end

  local profile = get_work_profile()
  if not profile then
    -- No profile matches this hostname
    return nil
  end

  -- Set global indicators
  vim.g.work_profile = profile
  vim.g.work_config_dir = WORK_CONFIG_PATH

  -- Load work-specific configurations with error handling
  local ok, err = pcall(load_work_config, profile)
  if not ok then
    vim.notify("Failed to load work profile: " .. tostring(err), vim.log.levels.ERROR)
    return false
  end

  -- Don't log here - the work_nvim.lua will handle the notification
  return true
end

-- Get current work profile info
function M.get_profile()
  return {
    profile = vim.g.work_profile,
    config_dir = vim.g.work_config_dir,
  }
end

-- Check if running in work environment
function M.is_work_env()
  return vim.g.work_profile ~= nil
end

-- Force reload work configuration (useful for debugging)
function M.reload()
  -- Says whether the work config runs the language servers. That is settled when lsp.lua starts
  -- them, which a reload does not repeat, so a work_nvim.lua that sets the flag has no say here.
  local lsp_override = vim.g.work_lsp_override

  -- Clear existing work indicators
  vim.g.work_profile = nil
  vim.g.work_config_dir = nil

  require("work-init").refresh()

  -- Reapply overrides
  local applied = M.apply_overrides()
  vim.g.work_lsp_override = lsp_override

  if applied then
    vim.notify("Work configuration reloaded: " .. vim.g.work_profile, vim.log.levels.INFO)
  elseif applied == nil then
    vim.notify("No work profile detected for this machine", vim.log.levels.WARN)
  end
end

-- Create user command for easy reloading
vim.api.nvim_create_user_command("WorkReload", function()
  M.reload()
end, { desc = "Reload work-specific configuration" })

-- Create user command to check work status
vim.api.nvim_create_user_command("WorkStatus", function()
  if M.is_work_env() then
    local info = M.get_profile()
    vim.notify(
      string.format(
        "Work Profile: %s\nConfig Dir: %s\nLSP Override: %s",
        info.profile or "none",
        info.config_dir or "none",
        vim.g.work_lsp_override and "active" or "inactive"
      ),
      vim.log.levels.INFO,
      { title = "Work Environment Status" }
    )
  else
    vim.notify("No work environment detected", vim.log.levels.INFO)
  end
end, { desc = "Show work environment status" })

return M
