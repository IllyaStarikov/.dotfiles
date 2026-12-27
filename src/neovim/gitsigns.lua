-- gitsigns.lua

local M = {}

function M.setup()
  require("gitsigns").setup({
    signs = {
      add = { text = "│" },
      change = { text = "│" },
      delete = { text = "_" },
      topdelete = { text = "‾" },
      changedelete = { text = "~" },
    },
    watch_gitdir = {
      follow_files = true,
    },
    current_line_blame_opts = {
      virt_text = true,
      virt_text_pos = "eol",
      delay = 1000,
    },
    current_line_blame_formatter = "<author>, <author_time:%Y-%m-%d> - <summary>",
    max_file_length = 40000,
    preview_config = {
      border = "single",
      style = "minimal",
      relative = "cursor",
      row = 0,
      col = 1,
    },

    on_attach = function(bufnr)
      local gs = package.loaded.gitsigns

      local function map(mode, l, r, opts)
        opts = opts or {}
        opts.buffer = bufnr
        vim.keymap.set(mode, l, r, opts)
      end

      -- Navigation
      map("n", "]c", function()
        if vim.wo.diff then
          return "]c"
        end
        vim.schedule(function()
          gs.nav_hunk("next")
        end)
        return "<Ignore>"
      end, { expr = true, desc = "Next hunk" })

      map("n", "[c", function()
        if vim.wo.diff then
          return "[c"
        end
        vim.schedule(function()
          gs.nav_hunk("prev")
        end)
        return "<Ignore>"
      end, { expr = true, desc = "Previous hunk" })

      -- Actions. Not mode "v": it covers Select mode, where a typed space replaces the selection.
      map({ "n", "x" }, "<leader>hs", ":Gitsigns stage_hunk<CR>", { desc = "Stage hunk" })
      map({ "n", "x" }, "<leader>hr", ":Gitsigns reset_hunk<CR>", { desc = "Reset hunk" })
      map("n", "<leader>hS", gs.stage_buffer, { desc = "Stage buffer" })
      -- gitsigns v1+: `stage_hunk` now toggles, replacing `undo_stage_hunk`.
      map("n", "<leader>hu", gs.stage_hunk, { desc = "Unstage hunk" })
      map("n", "<leader>hR", gs.reset_buffer, { desc = "Reset buffer" })
      map("n", "<leader>hp", gs.preview_hunk, { desc = "Preview hunk" })
      map("n", "<leader>hb", function()
        gs.blame_line({ full = true })
      end, { desc = "Blame line" })
      map("n", "<leader>hB", gs.toggle_current_line_blame, { desc = "Toggle line blame" })
      map("n", "<leader>hd", gs.diffthis, { desc = "Diff against index" })
      map("n", "<leader>hD", function()
        gs.diffthis("~")
      end, { desc = "Diff against the commit before HEAD" })
      -- gitsigns v1+: `toggle_deleted` is gone; use the equivalent
      -- preview_hunk_inline (shows the deleted lines inline).
      map("n", "<leader>td", gs.preview_hunk_inline, { desc = "Preview hunk inline" })

      -- Text object
      map({ "o", "x" }, "ih", ":<C-U>Gitsigns select_hunk<CR>", { desc = "Select hunk" })
    end,
  })
end

return M
