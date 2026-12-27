-- Fixy formatter integration for Neovim
-- Provides async formatting with the fixy script
-- Saves unsaved edits first, and never replaces text typed while the formatter runs

local M = {}

-- Configuration
local config = {
  enabled = false, -- Auto-format disabled by default (must be explicitly enabled)
  cmd = vim.g.dotfiles .. "/src/scripts/fixy",
  timeout = 5000, -- 5 seconds timeout
  notifications = false, -- Disable notifications for silent operation
  notify_on_error = true, -- Still notify on errors
  debug = false, -- logs to /tmp/fixy.log when enabled
}

-- Debug logging helper
local function debug_log(msg)
  if config.debug then
    local file = io.open("/tmp/fixy.log", "a")
    if file then
      file:write(os.date("%Y-%m-%d %H:%M:%S") .. " - " .. msg .. "\n")
      file:close()
    end
  end
end

-- Check if fixy command exists
local function fixy_exists()
  return vim.fn.executable(config.cmd) == 1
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

-- Load the file from disk into an unmodified buffer with `command`. That is one undoable change
-- and keeps marks. Neovim keeps the line of the cursor by itself, but :edit! can scroll the current
-- window, and both commands forget the column that j and k aim for, such as the end of the line
-- after $. So save the view of every window that shows the buffer.
local function reload(bufnr, command)
  local views = {}
  for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
    views[win] = vim.api.nvim_win_call(win, vim.fn.winsaveview)
  end

  vim.api.nvim_buf_call(bufnr, function()
    vim.cmd(command)
  end)

  for win, view in pairs(views) do
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_call(win, function()
        vim.fn.winrestview(view)
      end)
    end
  end
end

-- Format the current buffer with fixy
function M.format_buffer()
  -- Validate environment first
  if not fixy_exists() then
    if config.notify_on_error then
      vim.notify("Fixy not found at: " .. config.cmd, vim.log.levels.ERROR)
    end
    return
  end

  -- Don't format if another format is already in progress on this buffer
  local bufnr = vim.api.nvim_get_current_buf()
  if vim.b[bufnr]._fixy_formatting then
    debug_log("Format already in progress for buffer " .. bufnr)
    return
  end

  -- Special buffers have no file to format, and saving one can have side effects.
  local filepath = vim.fn.expand("%:p")
  if filepath == "" or vim.bo[bufnr].buftype ~= "" then
    if config.notify_on_error then
      vim.notify("No file to format", vim.log.levels.WARN)
    end
    return
  end

  -- Set before the save below: with auto-format on, its BufWritePost calls this function again.
  -- autocmds.lua also reads the flag, to keep quiet about the reload.
  vim.b[bufnr]._fixy_formatting = true

  local group = vim.api.nvim_create_augroup("FixyFormat" .. bufnr, { clear = true })
  local timeout_timer
  local autoread = vim.bo[bufnr].autoread -- nil when the buffer follows the global option

  -- Every path out of a format goes through here.
  local function finish()
    if timeout_timer and not timeout_timer:is_closing() then
      timeout_timer:stop()
      timeout_timer:close()
    end
    pcall(vim.api.nvim_del_augroup_by_id, group)
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.b[bufnr]._fixy_formatting = nil
      vim.bo[bufnr].autoread = autoread
    end
    debug_log("Format finished for buffer " .. bufnr)
  end

  -- fixy formats the file on disk, so unsaved edits have to be there first.
  if vim.bo[bufnr].modified then
    local ok, err = pcall(vim.cmd, "silent update")
    if not ok or vim.bo[bufnr].modified then
      finish()
      vim.notify(
        "Not formatted, the buffer could not be saved" .. (ok and "" or ": " .. tostring(err)),
        vim.log.levels.WARN
      )
      return
    end
  end

  debug_log("Starting format for buffer " .. bufnr .. " file: " .. filepath)

  -- What the last save left on disk. A save while fixy runs moves this on.
  local saved_content = read_file(filepath)
  local saved_during_format = false
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    buffer = bufnr,
    callback = function()
      saved_content = read_file(filepath)
      saved_during_format = true
    end,
  })

  -- fixy writes the file once per step, and each reload would be an undo step of its own. So hold
  -- reloads back until it is done: without 'autoread' the file watcher of Neovim 0.13 stops, and
  -- a :checktime leaves the decision to this event.
  local job_done = false
  local change_held_back = false
  vim.bo[bufnr].autoread = false
  vim.api.nvim_create_autocmd("FileChangedShell", {
    group = group,
    buffer = bufnr,
    callback = function()
      vim.v.fcs_choice = job_done and "reload" or ""
      change_held_back = not job_done
    end,
  })

  -- Bring the buffer up to date with the file that fixy worked on
  local function apply()
    if not vim.api.nvim_buf_is_loaded(bufnr) then
      return
    end

    local content = read_file(filepath)
    local content_changed = content ~= saved_content
    if not (vim.bo[bufnr].modified or saved_during_format) then
      job_done = true
      -- :checktime does not report a change again that was held back. Without a file, :edit!
      -- would empty the buffer.
      local edit = change_held_back and content ~= nil
      reload(bufnr, edit and "silent edit!" or "silent! checktime " .. bufnr)
      if config.notifications and content_changed then
        vim.notify("Formatted with fixy", vim.log.levels.INFO)
      end
    elseif content_changed then
      -- The buffer has edits that the file lacks. Keep it, and mark it modified so
      -- that 'autoread' does not replace it either.
      vim.bo[bufnr].modified = true
      vim.notify(
        "Fixy changed the file on disk, but the buffer has newer edits and was left alone",
        vim.log.levels.WARN
      )
    end
  end

  local timed_out = false
  local job_id = vim.fn.jobstart({ config.cmd, filepath }, {
    on_exit = function(_, exit_code, _)
      vim.schedule(function()
        -- Also after a failure or a timeout: the steps before it may have changed the file.
        local ok, err = pcall(apply)
        if not ok then
          vim.notify("Fixy: " .. tostring(err), vim.log.levels.ERROR)
        end
        if timed_out then
          debug_log("Stopped the timed out format for buffer " .. bufnr)
        elseif exit_code ~= 0 then
          debug_log("Fixy formatting failed with exit code: " .. exit_code)
          if config.notify_on_error then
            vim.notify(
              "Fixy formatting failed (exit code: " .. exit_code .. ")",
              vim.log.levels.ERROR
            )
          end
        end
        finish()
      end)
    end,
    on_stderr = function(_, data, _)
      if data and #data > 0 and data[1] ~= "" then
        vim.schedule(function()
          local error_msg = vim.trim(table.concat(data, "\n"))
          debug_log("Fixy stderr: " .. error_msg)
          if config.notify_on_error then
            vim.notify("Fixy error: " .. error_msg, vim.log.levels.ERROR)
          end
        end)
      end
    end,
  })

  if job_id <= 0 then
    finish()
    debug_log("Failed to start fixy job")
    if config.notify_on_error then
      vim.notify("Failed to start fixy", vim.log.levels.ERROR)
    end
    return
  end

  debug_log("Fixy job started with ID: " .. job_id)

  -- The job still counts as running until it has exited: it may be writing the file.
  timeout_timer = vim.defer_fn(function()
    timed_out = true
    vim.fn.jobstop(job_id)
    debug_log("Format job timed out for buffer " .. bufnr)
    if config.notify_on_error then
      vim.notify("Fixy formatting timed out", vim.log.levels.WARN)
    end
  end, config.timeout)
end

-- Format on save if auto-format is enabled
function M.format_on_save()
  if config.enabled then
    M.format_buffer()
  end
end

-- Toggle auto-formatting
function M.toggle_auto()
  config.enabled = not config.enabled
  local status = config.enabled and "enabled" or "disabled"
  -- Always show toggle notifications (user action)
  vim.notify("Fixy auto-format " .. status, vim.log.levels.INFO)
end

-- Enable auto-formatting
function M.enable_auto()
  config.enabled = true
  -- Always show enable notifications (user action)
  vim.notify("Fixy auto-format enabled", vim.log.levels.INFO)
end

-- Disable auto-formatting
function M.disable_auto()
  config.enabled = false
  -- Always show disable notifications (user action)
  vim.notify("Fixy auto-format disabled", vim.log.levels.INFO)
end

-- Toggle debug mode
function M.toggle_debug()
  config.debug = not config.debug
  local status = config.debug and "enabled" or "disabled"
  vim.notify(
    "Fixy debug mode " .. status .. (config.debug and " (logs to /tmp/fixy.log)" or ""),
    vim.log.levels.INFO
  )
end

-- Setup function to initialize fixy integration
function M.setup(opts)
  opts = opts or {}

  -- Merge user config
  config = vim.tbl_deep_extend("force", config, opts)

  -- Validate configuration
  if config.timeout < 1000 then
    config.timeout = 1000 -- Minimum 1 second timeout
  elseif config.timeout > 60000 then
    config.timeout = 60000 -- Maximum 60 seconds timeout
  end

  -- Create commands
  vim.api.nvim_create_user_command("Fixy", function()
    M.format_buffer()
  end, { desc = "Format current file with fixy" })

  vim.api.nvim_create_user_command("FixyAuto", function()
    M.toggle_auto()
  end, { desc = "Toggle fixy auto-format on save" })

  vim.api.nvim_create_user_command("FixyAutoOn", function()
    M.enable_auto()
  end, { desc = "Enable fixy auto-format on save" })

  vim.api.nvim_create_user_command("FixyAutoOff", function()
    M.disable_auto()
  end, { desc = "Disable fixy auto-format on save" })

  vim.api.nvim_create_user_command("FixyStatus", function()
    local status = config.enabled and "enabled" or "disabled"
    local debug = config.debug and " (debug mode on)" or ""
    vim.notify("Fixy auto-format is " .. status .. debug, vim.log.levels.INFO)
  end, { desc = "Show fixy auto-format status" })

  vim.api.nvim_create_user_command("FixyDebug", function()
    M.toggle_debug()
  end, { desc = "Toggle fixy debug mode" })

  -- Set up autocommand for format on save
  local augroup = vim.api.nvim_create_augroup("FixyAutoFormat", { clear = true })

  vim.api.nvim_create_autocmd("BufWritePost", {
    group = augroup,
    pattern = "*",
    callback = function()
      -- Skip certain file types and special buffers
      local ft = vim.bo.filetype
      local buftype = vim.bo.buftype

      -- Skip special buffers
      if buftype ~= "" then
        return
      end

      -- Skip certain filetypes (you can customize this list)
      local skip_filetypes = {
        "gitcommit",
        "gitrebase",
        "svn",
        "hgcommit",
        "oil",
        "TelescopePrompt",
        "TelescopeResults",
        "dashboard",
        "alpha",
        "NvimTree",
        "neo-tree",
      }

      for _, skip_ft in ipairs(skip_filetypes) do
        if ft == skip_ft then
          return
        end
      end

      -- Format the file
      M.format_on_save()
    end,
    desc = "Auto-format with fixy on save",
  })

  -- Optionally set up keybinding
  vim.keymap.set("n", "<leader>cf", M.format_buffer, { desc = "Format with fixy" })
end

-- Auto-initialize on module load
M.setup()

return M
