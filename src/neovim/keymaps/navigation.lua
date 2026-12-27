--
-- keymaps/navigation.lua
-- Non-leader navigation keymaps (Ctrl, brackets, arrows)
--

local map = vim.keymap.set

-- ============================================================================
-- WINDOW NAVIGATION (Ctrl + hjkl)
-- ============================================================================
map("n", "<C-h>", "<C-w>h", { silent = true, desc = "Go to left window" })
map("n", "<C-j>", "<C-w>j", { silent = true, desc = "Go to lower window" })
map("n", "<C-k>", "<C-w>k", { silent = true, desc = "Go to upper window" })
map("n", "<C-l>", "<C-w>l", { silent = true, desc = "Go to right window" })

-- Arrow keys also work
map("n", "<up>", "<C-w><up>", { silent = true, desc = "Go to upper window" })
map("n", "<down>", "<C-w><down>", { silent = true, desc = "Go to lower window" })
map("n", "<left>", "<C-w><left>", { silent = true, desc = "Go to left window" })
map("n", "<right>", "<C-w><right>", { silent = true, desc = "Go to right window" })

-- ============================================================================
-- WINDOW RESIZING (Shift + arrows)
-- ============================================================================
map("n", "<S-Up>", ":resize +2<CR>", { silent = true, desc = "Increase window height" })
map("n", "<S-Down>", ":resize -2<CR>", { silent = true, desc = "Decrease window height" })
map("n", "<S-Left>", ":vertical resize -2<CR>", { silent = true, desc = "Decrease window width" })
map("n", "<S-Right>", ":vertical resize +2<CR>", { silent = true, desc = "Increase window width" })

-- ============================================================================
-- BUFFER NAVIGATION (Shift+HL, brackets, Tab)
-- ============================================================================
-- <S-h>, <S-l>, [b, ]b, <Tab> and <S-Tab> are in the bufferline.nvim spec in plugins.lua. Do not
-- map them here as well: lazy.nvim replaces such maps at startup.

-- Tab and quickfix bracket navigation ([t, ]t, [q, ]q) are handled by
-- todo-comments.nvim and trouble.nvim respectively in plugins.lua

-- ============================================================================
-- LOCATION (brackets)
-- ============================================================================
map("n", "[l", ":lprevious<CR>", { desc = "Previous Location" })
map("n", "]l", ":lnext<CR>", { desc = "Next Location" })

-- ============================================================================
-- SCROLL CENTERING
-- ============================================================================
map("n", "<C-d>", "<C-d>zz", { silent = true, desc = "Scroll down and center" })
map("n", "<C-u>", "<C-u>zz", { silent = true, desc = "Scroll up and center" })
map("n", "n", "nzzzv", { silent = true, desc = "Next match, centered" })
map("n", "N", "Nzzzv", { silent = true, desc = "Previous match, centered" })
map("n", "*", "*zz", { silent = true, desc = "Search word forward" })
map("n", "#", "#zz", { silent = true, desc = "Search word backward" })
map("n", "g*", "g*zz", { silent = true, desc = "Search partial word forward" })
map("n", "g#", "g#zz", { silent = true, desc = "Search partial word backward" })

-- ============================================================================
-- FILE NAVIGATION (gf enhanced with vim-fetch)
-- ============================================================================
-- vim-fetch maps gF, not gf, so these keys have to go through its mapping to keep the column of
-- a "file:line:col" reference.
map("n", "gf", "gF", { remap = true, desc = "Go to file at line and column" })

-- Open the file under the cursor in the window that `command` makes. When there is no such file,
-- close that window again.
local function open_file_in(command)
  return function()
    local keys = vim.v.count1 .. "gF"
    local origin = vim.api.nvim_get_current_win()
    vim.cmd(command)
    local win = vim.api.nvim_get_current_win()
    local ok, err = pcall(vim.cmd.normal, keys) -- without a bang, so that gF is the mapping
    if not ok then
      vim.api.nvim_win_close(win, true)
      vim.api.nvim_set_current_win(origin)
      vim.notify(tostring(err):match("E%d+:.*") or tostring(err), vim.log.levels.ERROR)
    end
  end
end

map("n", "gw", open_file_in("tab split"), { desc = "Open file in new tab" })
map("n", "gv", open_file_in("vsplit"), { desc = "Open file in vertical split" })
map("n", "gs", open_file_in("split"), { desc = "Open file in horizontal split" })
map("n", "gt", open_file_in("tab split"), { desc = "Open file in new tab" })
