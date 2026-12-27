--
-- keymaps/lsp.lua
-- LSP and diagnostic mappings
--

local map = vim.keymap.set

-- Every jump to another diagnostic shows its message. This is also for Neovim's own keys: [d, ]d,
-- [D and ]D.
vim.diagnostic.config({
  jump = {
    on_jump = function(_, bufnr)
      vim.diagnostic.open_float({ bufnr = bufnr, scope = "cursor", focus = false })
    end,
  },
})

local function jump(direction, severity)
  return function()
    vim.diagnostic.jump({ count = direction * vim.v.count1, severity = severity })
  end
end

map("n", "[W", jump(-1, vim.diagnostic.severity.ERROR), { desc = "Go to previous error" })
map("n", "[w", jump(-1), { desc = "Go to previous diagnostic" })
map("n", "]w", jump(1), { desc = "Go to next diagnostic" })
map("n", "]W", jump(1, vim.diagnostic.severity.ERROR), { desc = "Go to next error" })

-- LSP functionality (Ctrl shortcuts)
-- No <C-[> mapping: a plain terminal sends 0x1B for Ctrl+[, which Neovim
-- decodes as <Esc>, so it only ever fired under CSI-u terminals. K hovers.
-- No <C-]> mapping either: Neovim points 'tagfunc' at the language server when one attaches, so
-- the builtin key goes to the definition there and still follows tags and help links elsewhere.
map("n", "<C-\\>", vim.lsp.buf.references, { desc = "Find references" })
