--
-- keymaps/core.lua
-- Essential mappings and system fixes
--

local map = vim.keymap.set

-- Visual maps use mode "x", not "v": "v" also covers Select mode, where typed text has to
-- replace a snippet placeholder.

-- Ensure VIMRUNTIME is properly set for health checks
if not vim.env.VIMRUNTIME or vim.env.VIMRUNTIME == "" then
  local runtime_path = vim.fn.fnamemodify(vim.v.progpath, ":h:h") .. "/share/nvim/runtime"
  if vim.fn.isdirectory(runtime_path) == 1 then
    vim.env.VIMRUNTIME = runtime_path
  end
end

-- Commands typed with Shift held too long. They take the same ! and file name as the real ones.
for _, name in ipairs({ "W", "Wq" }) do
  vim.api.nvim_create_user_command(
    name,
    name:lower() .. "<bang> <args>",
    { bang = true, bar = true, nargs = "?", complete = "file" }
  )
end
for _, name in ipairs({ "Q", "Qa", "Wa", "Wqa" }) do
  vim.api.nvim_create_user_command(name, name:lower() .. "<bang>", { bang = true, bar = true })
end

-- Quick save
map({ "n", "i" }, "<C-s>", "<Cmd>write<CR>", { silent = true, desc = "Save file" })
map("x", "<C-s>", "<Cmd>write<CR><Esc>", { silent = true, desc = "Save file" })

-- Select all
map("n", "<C-a>", "ggVG", { silent = true, desc = "Select all" })

-- Clear search highlight
map("n", "<Esc>", ":noh<CR>", { silent = true, desc = "Clear search highlight" })

-- Delete without yanking
map("n", "<leader>d", '"_d', { silent = true, desc = "Delete without yanking" })
map("x", "<leader>d", '"_d', { silent = true, desc = "Delete without yanking" })
-- The same operator off the debug prefix: <leader>di, dt, db and others are debug keys, so
-- motions that start with those letters need this one.
map({ "n", "x" }, "<leader>D", '"_d', { desc = "Delete without yanking" })

-- System clipboard - next greatest remap ever : asbjornHaland
map("n", "<leader>y", [["+y]], { desc = "Yank to clipboard" })
map("x", "<leader>y", [["+y]], { desc = "Yank to clipboard" })
map("n", "<leader>Y", [["+Y]], { desc = "Yank line to clipboard" })

-- Greatest remap ever - paste without losing register
map("x", "<leader>p", "P", { desc = "Paste without yanking" })

-- Join lines and leave the cursor where it is
map("n", "J", function()
  local view = vim.fn.winsaveview()
  local joined, err = pcall(vim.cmd, "normal! " .. vim.v.count1 .. "J")
  vim.fn.winrestview(view)
  if not joined then
    -- Only the message, without the Lua traceback. gsub returns a count as well, which nvim_echo
    -- would take for a highlight group.
    local message = err:gsub("^.*Vim%(normal%):", "")
    vim.api.nvim_echo({ { message } }, true, { err = true })
  end
end, { desc = "Join lines" })

-- Wrapped line navigation. Without 'wrap', g0 and g$ would stop at the edge of the window.
map(
  "n",
  "k",
  "v:count == 0 ? 'gk' : 'k'",
  { expr = true, silent = true, desc = "Up, by screen line" }
)
map(
  "n",
  "j",
  "v:count == 0 ? 'gj' : 'j'",
  { expr = true, silent = true, desc = "Down, by screen line" }
)
map(
  "n",
  "0",
  "&wrap ? 'g0' : '0'",
  { expr = true, silent = true, desc = "Start of the screen line" }
)
map(
  "n",
  "$",
  "v:count == 0 && &wrap ? 'g$' : '$'",
  { expr = true, silent = true, desc = "End of the screen line" }
)

-- Quick macro playback
map("n", "Q", "@q", { desc = "Play macro q" })
map("x", "Q", ":norm @q<CR>", { desc = "Play macro q on selection" })

-- Terminal escape
map("t", "<Esc>", "<C-\\><C-n>", { silent = true, desc = "Leave Terminal mode" })

-- Copy filename/path
map("n", ",cs", ":let @+=expand('%')<CR>", { desc = "Copy relative path" })
map("n", ",cl", ":let @+=expand('%:p')<CR>", { desc = "Copy absolute path" })
map("n", "<Leader>yp", ":let @+=expand('%:p')<CR>", { desc = "Yank full path" })

-- Replace word under cursor
map(
  "n",
  "<leader>sw",
  [[:%s/\<<C-r><C-w>\>/<C-r><C-w>/gI<Left><Left><Left>]],
  { desc = "Replace word under cursor" }
)
