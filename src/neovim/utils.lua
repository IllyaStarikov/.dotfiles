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

-- The bytes of a file, or nil when it cannot be read
local function read_file(path)
  local file = io.open(path, "rb")
  if not file then
    return nil
  end
  local content = file:read("*a")
  file:close()
  return content
end

-- Call this when another program starts to rewrite the file of a saved buffer. It keeps Neovim
-- from loading the file again until that is done: the program may write it in several steps, and
-- each reload would show half of the work and be an undo step of its own.
--
-- Returns a function to call when the program has ended. That one loads the file as one undoable
-- change, which keeps marks and the view of every window. If the buffer was edited or saved in
-- the meantime, it keeps the text of the buffer. It returns false if the file then has other text.
function M.hold_reloads(bufnr)
  local api = vim.api
  local path = api.nvim_buf_get_name(bufnr)
  local group = api.nvim_create_augroup("HoldReloads" .. bufnr, { clear = true })
  local autoread = vim.bo[bufnr].autoread -- nil when the buffer follows the global option
  local saved_content = read_file(path)
  local saved_since = false
  local done = false
  local held_back = false

  api.nvim_create_autocmd("BufWritePost", {
    group = group,
    buffer = bufnr,
    callback = function()
      saved_content = read_file(path)
      saved_since = true
    end,
  })

  -- Without 'autoread', the file watcher of Neovim 0.13 stops, and :checktime asks this event.
  vim.bo[bufnr].autoread = false
  api.nvim_create_autocmd("FileChangedShell", {
    group = group,
    buffer = bufnr,
    callback = function()
      vim.v.fcs_choice = done and "reload" or ""
      held_back = not done
    end,
  })

  local function show_file()
    if not api.nvim_buf_is_loaded(bufnr) then
      return true
    end
    local content = read_file(path)
    if vim.bo[bufnr].modified or saved_since then
      if content == saved_content then
        return true
      end
      vim.bo[bufnr].modified = true -- or 'autoread' would replace the text after all
      return false
    end

    local views = {}
    for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
      views[win] = api.nvim_win_call(win, vim.fn.winsaveview)
    end
    -- :checktime does not report a change again that was held back. Without a file, :edit!
    -- would empty the buffer.
    local edit = held_back and content ~= nil
    api.nvim_buf_call(bufnr, function()
      vim.cmd(edit and "silent edit!" or "silent! checktime " .. bufnr)
    end)
    for win, view in pairs(views) do
      if api.nvim_win_is_valid(win) then
        api.nvim_win_call(win, function()
          vim.fn.winrestview(view)
        end)
      end
    end
    return true
  end

  return function()
    done = true
    local ok, result = pcall(show_file)
    api.nvim_del_augroup_by_id(group)
    if api.nvim_buf_is_valid(bufnr) then
      vim.bo[bufnr].autoread = autoread
    end
    if not ok then
      error(result, 0)
    end
    return result
  end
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
