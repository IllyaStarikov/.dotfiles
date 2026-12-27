-- Starts the complete Neovim configuration with a UI and drives it. Loaded by nvim_full.zsh,
-- which prepares the environment; run with `nvim -l`.

local M = {}

-- Long, because a busy machine needs it. A wait ends as soon as its condition holds.
local WAIT_MS = 20000
-- nvim_full_run sets the limit of the whole session.
local RUN_LIMIT_MS = assert(tonumber(vim.env.NVIM_FULL_LIMIT)) * 1000

-- A child that waits at a prompt answers no request, and the test would wait for ever.
vim.uv.new_timer():start(RUN_LIMIT_MS, 0, function()
  io.stderr:write("Neovim did not answer\n")
  -- os.exit is not allowed in a timer callback.
  vim.uv.kill(vim.uv.os_getpid(), "sigkill")
end)

-- Runs in the child before the configuration.
local OFFLINE = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/nvim_offline.lua"
local PRELUDE = ("lua dofile(%q).setup()"):format(OFFLINE)

--- Start Neovim on some files, below the current directory.
---@param files string[]
function M.start(files)
  local cmd = { vim.v.progpath, "--embed", "-i", "NONE", "-n", "--cmd", PRELUDE }
  local job = vim.fn.jobstart(vim.list_extend(cmd, files), { rpc = true })
  assert(job > 0, "could not start Neovim")

  local child = {}

  --- Type keys as a user would. Returns before they are processed: follow with wait_for.
  function child.keys(keys)
    vim.fn.rpcrequest(job, "nvim_input", keys)
  end

  --- Run Lua in the child and return its result.
  function child.lua(code, ...)
    -- nvim_get_mode is answered even where Neovim waits for a key and nothing else is.
    local answers = vim.wait(WAIT_MS, function()
      return not vim.fn.rpcrequest(job, "nvim_get_mode").blocking
    end, 10)
    if not answers then
      child.keys("<CR>")
      vim.wait(200)
      local at_prompt = vim.fn.rpcrequest(job, "nvim_get_mode").blocking
      error("Neovim waits for a key. " .. (at_prompt and "" or child.lua([[
        return "Its messages: " .. vim.fn.execute("messages")
      ]])), 0)
    end
    return vim.fn.rpcrequest(job, "nvim_exec_lua", code, { ... })
  end

  --- Evaluate a Lua expression until it is true, and return its value.
  --- Returns "(timed out)" when that does not happen.
  function child.wait_for(expr, limit_ms)
    local value
    local done = vim.wait(limit_ms or WAIT_MS, function()
      value = child.lua("return " .. expr)
      return value and value ~= vim.NIL
    end, 20)
    return done and value or "(timed out)"
  end

  --- Print one fact for the zsh side, on one line.
  function child.report(key, value)
    io.stdout:write(key, "=", (tostring(value):gsub("\n", "|")), "\n")
  end

  function child.stop()
    vim.fn.jobstop(job)
  end

  -- Neovim waits for this before it reads the configuration.
  vim.fn.rpcrequest(job, "nvim_ui_attach", 120, 40, { rgb = true })
  assert(child.wait_for("vim.v.vim_did_enter == 1") == true, "Neovim did not start")
  return child
end

return M
