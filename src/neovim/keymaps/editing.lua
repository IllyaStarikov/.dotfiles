--
-- keymaps/editing.lua
-- Text editing enhancements
--

local map = vim.keymap.set

-- Better indenting (stay in visual mode)
map("x", "<", "<gv", { silent = true, desc = "Indent left and keep the selection" })
map("x", ">", ">gv", { silent = true, desc = "Indent right and keep the selection" })

-- Move lines up and down
map("n", "<A-j>", ":m .+1<CR>==", { silent = true, desc = "Move line down" })
map("n", "<A-k>", ":m .-2<CR>==", { silent = true, desc = "Move line up" })
map("x", "<A-j>", ":m '>+1<CR>gv=gv", { silent = true, desc = "Move selection down" })
map("x", "<A-k>", ":m '<-2<CR>gv=gv", { silent = true, desc = "Move selection up" })

-- Move lines with J and K in visual mode
map("x", "J", ":m '>+1<CR>gv=gv", { silent = true, desc = "Move selection down" })
map("x", "K", ":m '<-2<CR>gv=gv", { silent = true, desc = "Move selection up" })

-- Paste without yanking in visual mode
map("x", "p", "P", { silent = true, desc = "Paste without yanking" })

-- Select to end of line
map("n", "<leader><leader>", "v$h", { silent = true, desc = "Select to end of line" })
