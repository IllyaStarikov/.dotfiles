--
-- render-markdown.nvim configuration
-- Clean markdown rendering with anti-conceal (raw markdown on cursor line)
--
-- Heading colors (RenderMarkdownH1-6 / RenderMarkdownH1-6Bg) are owned by the
-- generated colorschemes (src/theme/templates/neovim.lua), which blend each
-- palette's accents over its background — correct in light and dark themes.
--

require("render-markdown").setup({
  file_types = { "markdown", "quarto", "rmd" },
  -- "i" keeps the buffer rendered while typing; anti_conceal below reveals
  -- raw markdown on the cursor line only.
  render_modes = { "n", "c", "i", "v", "V" },

  -- Show raw markdown only on the cursor line, but keep the backgrounds
  anti_conceal = {
    ignore = {
      head_background = true,
    },
  },

  -- Headings — chevron icons on a block of at least 100 columns
  heading = {
    sign = false,
    icons = {
      "❯ ",
      "❯❯ ",
      "❯❯❯ ",
      "❯❯❯❯ ",
      "❯❯❯❯❯ ",
      "❯❯❯❯❯❯ ",
    },
    width = "block",
    min_width = 100,
  },

  -- Code blocks — full background with language labels
  code = {
    sign = false,
    position = "right",
    left_pad = 2,
    right_pad = 2,
    min_width = 100,
    border = "none",
    highlight_border = false,
  },

  -- Tables — rounded borders, overlay mode
  pipe_table = {
    preset = "round",
    cell = "overlay",
  },

  -- Bullet points
  bullet = {
    icons = { "✦", "▪", "◆", "●" },
  },

  -- Checkboxes
  checkbox = {
    unchecked = { icon = "□ " },
    checked = { icon = "✓ ", scope_highlight = "@markup.strikethrough" },
    custom = {
      todo = { rendered = "◐ " },
    },
  },

  quote = { repeat_linebreak = true },

  -- No latex2text/utftex on this machine; browser preview (<leader>lmP)
  -- renders math via KaTeX instead. Disabling silences checkhealth.
  latex = { enabled = false },

  link = { hyperlink = "◉ " },

  sign = { enabled = false },

  completions = {
    lsp = { enabled = true },
  },
})

-- Toggle keybinding
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "markdown", "quarto", "rmd" },
  group = vim.api.nvim_create_augroup("RenderMarkdownKeys", { clear = true }),
  callback = function()
    vim.keymap.set("n", "<leader>lmp", "<Cmd>RenderMarkdown toggle<CR>", {
      buffer = true,
      desc = "Toggle markdown rendering",
    })
  end,
})
