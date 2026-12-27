--
-- utils/init.lua
-- Utility functions for error handling and common operations
--

local M = {}

-- Safe require with error handling
-- Returns the module and a success boolean
-- Usage: local module, ok = utils.safe_require("module_name")
function M.safe_require(module_name)
  local ok, module = pcall(require, module_name)
  if not ok then
    vim.notify(
      string.format("Failed to load module: %s\n%s", module_name, module),
      vim.log.levels.ERROR,
      { title = "Module Load Error" }
    )
    return nil, false
  end
  return module, true
end

-- Silent require (no error notification)
-- Useful for optional modules
function M.silent_require(module_name)
  local ok, module = pcall(require, module_name)
  if ok then
    return module, true
  end
  return nil, false
end

-- Protected function call with error notification
-- Usage: utils.protected_call(fn, "Description", arg1, arg2, ...)
function M.protected_call(fn, description, ...)
  local ok, result = pcall(fn, ...)
  if not ok then
    vim.notify(
      string.format("Error in %s:\n%s", description or "function call", result),
      vim.log.levels.ERROR,
      { title = "Runtime Error" }
    )
    return nil, false
  end
  return result, true
end

-- Setup plugin with error handling
-- Usage: utils.setup_plugin("plugin_name", config_table)
function M.setup_plugin(plugin_name, config)
  local plugin, ok = M.safe_require(plugin_name)
  if ok and plugin and plugin.setup then
    local _, setup_ok = M.protected_call(plugin.setup, plugin_name .. ".setup", config)
    if setup_ok then
      return plugin, true
    end
  end
  return nil, false
end

-- Load a config module and run its setup(), or the module itself when it is a function
-- Usage: utils.load_config("plugins.snacks")
function M.load_config(module_name)
  local module, ok = M.safe_require(module_name)
  if ok then
    if type(module) == "table" and module.setup then
      return module.setup()
    elseif type(module) == "function" then
      return module()
    end
    return module
  end
  return nil
end

-- Lines of the visual selection: the current one in Visual mode, else the last one in this
-- buffer. '< and '> only move when Visual mode ends, so they are stale while it is active.
-- Returns an empty list when nothing has been selected yet.
function M.get_visual_selection()
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    return vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
  end
  local last_mode = vim.fn.visualmode()
  if last_mode == "" then
    return {}
  end
  return vim.fn.getregion(vim.fn.getpos("'<"), vim.fn.getpos("'>"), { type = last_mode })
end

-- Require several modules; one that fails does not stop the rest
-- Returns the loaded modules by name, and a list of "name: error" strings
function M.batch_require(module_names)
  local loaded = {}
  local errors = {}

  for _, name in ipairs(module_names) do
    local ok, module = pcall(require, name)
    if ok then
      loaded[name] = module
    else
      table.insert(errors, name .. ": " .. tostring(module))
    end
  end

  if #errors > 0 then
    vim.notify(
      string.format("Failed to load modules:\n%s", table.concat(errors, "\n")),
      vim.log.levels.ERROR,
      { title = "Module Load Errors" }
    )
  end

  return loaded, errors
end

return M
