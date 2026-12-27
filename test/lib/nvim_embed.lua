-- Drives an embedded Neovim from a test, so that keys go through real mappings and a UI is
-- attached. Loaded by nvim_embed.zsh; run with `nvim -l`.
--
-- The child starts without the user's config. A test loads the installed plugins it names and
-- the config modules it covers, which keeps other plugins, the network and AI requests out.

local M = {}

local TIMEOUT_MS = 5000
local RUN_LIMIT_MS = 60000

-- A child that waits at a prompt answers no request, and the test would wait for ever.
vim.uv.new_timer():start(RUN_LIMIT_MS, 0, function()
  io.stderr:write("the embedded Neovim did not answer\n")
  -- os.exit is not allowed in a timer callback.
  vim.uv.kill(vim.uv.os_getpid(), "sigkill")
end)

--- Start a child Neovim with the named plugins on its runtimepath.
---@param plugins string[] directory names under the lazy.nvim plugin root
function M.start(plugins)
  local cmd = { vim.v.progpath, "--headless", "--embed", "-i", "NONE", "-n", "-u", "NONE" }
  local job = vim.fn.jobstart(cmd, { rpc = true })
  assert(job > 0, "could not start the child Neovim")

  local child = {}

  --- Run Lua in the child and return its result.
  function child.lua(code, ...)
    return vim.fn.rpcrequest(job, "nvim_exec_lua", code, { ... })
  end

  --- Type keys as a user would. Returns before they are processed: follow with wait_for.
  function child.keys(keys)
    vim.fn.rpcrequest(job, "nvim_input", keys)
  end

  --- Poll a Lua expression until it equals `expected`; print and return its last value.
  --- The caller asserts on the printed value, so a timeout shows what was there instead.
  function child.report(label, expr, expected)
    local value
    vim.wait(TIMEOUT_MS, function()
      value = child.lua("return " .. expr)
      return vim.deep_equal(value, expected)
    end, 10)
    print(label .. "=" .. (type(value) == "string" and value or vim.json.encode(value)))
    return value
  end

  --- Poll a Lua expression until it is truthy; abort the test when it never is.
  function child.wait_for(expr)
    local done = vim.wait(TIMEOUT_MS, function()
      local value = child.lua("return " .. expr)
      return value and value ~= vim.NIL
    end, 10)
    if not done then
      print("timed out waiting for: " .. expr)
      os.exit(1)
    end
  end

  function child.stop()
    vim.fn.jobstop(job)
  end

  vim.fn.rpcrequest(job, "nvim_ui_attach", 120, 40, { rgb = true })
  child.lua(
    [[
      local data, config, plugins = ...
      vim.opt.runtimepath:append(data .. "/site")
      for _, name in ipairs(plugins) do
        local root = data .. "/lazy/" .. name
        vim.opt.runtimepath:prepend(root)
        for _, file in ipairs(vim.fn.glob(root .. "/plugin/**/*.{vim,lua}", false, true)) do
          vim.cmd.source(file)
        end
      end
      package.path = package.path .. ";" .. config .. "/?.lua;" .. config .. "/?/init.lua"
      vim.cmd("filetype plugin on | syntax on")
      -- Messages are kept for tests that check them.
      _G.messages = {}
      vim.notify = function(message)
        table.insert(_G.messages, message)
      end
      function _G.text()
        return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|")
      end
    ]],
    assert(os.getenv("NVIM_TEST_DATA")),
    assert(os.getenv("DOTFILES_DIR")) .. "/src/neovim",
    plugins
  )
  return child
end

return M
