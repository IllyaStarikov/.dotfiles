--
-- keymaps/debug.lua
-- F5, which runs a file or drives the debugger
--
-- The other debug keys (<leader>d*, F10-F12) are in the `keys` of the nvim-dap spec in
-- plugins.lua. Do not map them here as well: lazy.nvim replaces such maps at startup.
--

local function run_python_file()
  vim.cmd("write")
  local cmd = "python3 " .. vim.fn.shellescape(vim.fn.expand("%:p"))
  local ok, snacks = pcall(require, "snacks")
  if ok then
    snacks.terminal(cmd, {
      cwd = vim.fn.expand("%:p:h"),
      win = { position = "bottom", height = 0.3 },
    })
  else
    vim.cmd("split | terminal " .. cmd)
  end
end

-- Run a Python file, unless a debug session is waiting to be continued.
vim.keymap.set("n", "<F5>", function()
  local dap = package.loaded.dap -- a plain run does not need nvim-dap
  if vim.bo.filetype == "python" and not (dap and dap.session()) then
    run_python_file()
    return
  end

  local ok
  ok, dap = pcall(require, "dap")
  if ok then
    dap.continue()
  else
    vim.notify("nvim-dap not available", vim.log.levels.WARN)
  end
end, { desc = "Run Python file / DAP Continue" })
