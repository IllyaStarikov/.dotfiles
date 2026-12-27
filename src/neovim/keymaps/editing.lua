--
-- keymaps/editing.lua
-- Text editing enhancements
--

local map = vim.keymap.set
local opts = { noremap = true, silent = true }

-- Better indenting (stay in visual mode)
map("x", "<", "<gv", opts)
map("x", ">", ">gv", opts)

-- Move lines up and down
map("n", "<A-j>", ":m .+1<CR>==", opts)
map("n", "<A-k>", ":m .-2<CR>==", opts)
map("x", "<A-j>", ":m '>+1<CR>gv=gv", opts)
map("x", "<A-k>", ":m '<-2<CR>gv=gv", opts)

-- Move lines with J and K in visual mode
map("x", "J", ":m '>+1<CR>gv=gv", opts)
map("x", "K", ":m '<-2<CR>gv=gv", opts)

-- Paste without yanking in visual mode
map("x", "p", "P", opts)

-- Select to end of line
map("n", "<leader><leader>", "v$h", opts)
