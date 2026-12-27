--
-- error-handler.lua
-- Global error handling for Neovim configuration
--

local M = {}

-- Setup global error handler
function M.setup_error_handler()
  -- Handle errors in scheduled callbacks
  local schedule_wrap = vim.schedule_wrap
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.schedule_wrap = function(fn)
    return schedule_wrap(function(...)
      local ok, err = xpcall(fn, debug.traceback, ...)
      if not ok then
        vim.notify(
          string.format("Error in scheduled callback:\n%s", err),
          vim.log.levels.ERROR,
          { title = "Async Error" }
        )
      end
    end)
  end

  -- Log startup errors
  vim.api.nvim_create_autocmd("VimEnter", {
    callback = function()
      -- Scripts and tests that run Neovim headless read its output themselves
      if #vim.api.nvim_list_uis() == 0 then
        return
      end

      -- Check for any startup errors
      local messages = vim.api.nvim_exec2("messages", { output = true })
      if messages.output:match("E%d+:") or messages.output:match("Error") then
        -- Save startup errors to a file for debugging
        local error_file = vim.fn.stdpath("state") .. "/startup_errors.log"
        local file = io.open(error_file, "a")
        if file then
          file:write(string.format("\n=== Startup Errors %s ===\n", os.date()))
          file:write(messages.output)
          file:write("\n")
          file:close()
        end
      end
    end,
  })
end

-- Initialize error handling
function M.init()
  M.setup_error_handler()

  -- Add command to view error log
  vim.api.nvim_create_user_command("ErrorLog", function()
    local error_file = vim.fn.stdpath("state") .. "/startup_errors.log"
    if vim.fn.filereadable(error_file) == 1 then
      vim.cmd("split " .. error_file)
    else
      vim.notify("No error log found", vim.log.levels.INFO)
    end
  end, { desc = "View startup error log" })
end

return M
