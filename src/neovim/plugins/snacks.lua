--
-- snacks.lua
-- HIGH-PERFORMANCE snacks.nvim configuration
-- Comprehensive productivity and quality-of-life features
--

local M = {}

function M.setup()
  -- Enable Snacks.nvim with file explorer support
  local ok, snacks = pcall(require, "snacks")
  if not ok then
    vim.notify("Failed to load snacks.nvim", vim.log.levels.WARN)
    return
  end

  ---@diagnostic disable-next-line: redundant-parameter
  snacks.setup({
    -- Core modules
    bigfile = { enabled = true },

    -- Picker configuration with vim.ui overrides
    picker = {
      enabled = true,
    },

    explorer = {
      enabled = true,
      replace_netrw = true, -- Replace netrw with Snacks explorer
    },

    -- Dashboard configuration with proper setup
    dashboard = {
      enabled = true,
      width = 60,
      preset = {
        keys = {
          { icon = "\u{f15b}", key = "n", desc = "New File", action = ":enew" },
          {
            icon = "󰎚",
            key = "x",
            desc = "Scratch",
            action = function()
              Snacks.scratch()
            end,
          },
          {
            icon = "\u{f1da}",
            key = "s",
            desc = "Restore Session",
            action = function()
              require("persistence").load()
            end,
          },
          { icon = "\u{f487}", key = "l", desc = "Lazy", action = ":Lazy" },
        },
      },
      sections = {
        { section = "header" },
        { section = "keys", gap = 1, padding = 1 },
        {
          icon = " ",
          title = "Files",
          section = "recent_files",
          limit = 9,
          padding = 1,
        },
        {
          icon = " ",
          title = "Projects",
          section = "projects",
          limit = 5,
          padding = 1,
        },
        { icon = "\u{f135} ", section = "startup" },
      },
    },

    -- Enable only safe modules that don't use picker
    indent = {
      enabled = true,
      scope = { enabled = true, underline = false },
      chunk = { enabled = true },
    },
    scroll = { enabled = false }, -- Disabled for instant scrolling
    notifier = {
      enabled = true,
      timeout = 5000,
      style = "compact",
    },
    statuscolumn = { enabled = true },
    words = { enabled = true },
    terminal = { enabled = true },
    toggle = { enabled = true },

    -- Input with vim.ui.input override
    input = {
      enabled = true,
    },

    git = { enabled = true },
    rename = { enabled = true },
    bufdelete = { enabled = true },
    scratch = {
      enabled = true,
      name = "Scratch",
      root = vim.fn.stdpath("data") .. "/scratch",
      autowrite = true,
      filekey = {
        cwd = false, -- Don't scope by directory
        branch = false, -- Don't scope by git branch
        count = true, -- Allow numbered scratches (1x, 2x, etc.)
      },
      -- Add <cr> to run code with sniprun for non-Lua filetypes
      -- (Lua already has built-in Snacks.debug.run() on <cr>)
      win_by_ft = {
        python = {
          keys = {
            ["source"] = {
              "<cr>",
              function()
                vim.cmd("SnipRun")
              end,
              desc = "Run code",
              mode = { "n", "x" },
            },
          },
        },
        javascript = {
          keys = {
            ["source"] = {
              "<cr>",
              function()
                vim.cmd("SnipRun")
              end,
              desc = "Run code",
              mode = { "n", "x" },
            },
          },
        },
        typescript = {
          keys = {
            ["source"] = {
              "<cr>",
              function()
                vim.cmd("SnipRun")
              end,
              desc = "Run code",
              mode = { "n", "x" },
            },
          },
        },
        sh = {
          keys = {
            ["source"] = {
              "<cr>",
              function()
                vim.cmd("SnipRun")
              end,
              desc = "Run code",
              mode = { "n", "x" },
            },
          },
        },
        go = {
          keys = {
            ["source"] = {
              "<cr>",
              function()
                vim.cmd("SnipRun")
              end,
              desc = "Run code",
              mode = { "n", "x" },
            },
          },
        },
        rust = {
          keys = {
            ["source"] = {
              "<cr>",
              function()
                vim.cmd("SnipRun")
              end,
              desc = "Run code",
              mode = { "n", "x" },
            },
          },
        },
      },
    },
    lazygit = { enabled = true },

    -- Git browse - open files in GitHub/GitLab
    gitbrowse = { enabled = true },

    -- Dim inactive code scopes for focus
    dim = { enabled = true },

    -- Scope detection with text objects and navigation
    scope = { enabled = true },

    -- Fast file rendering before plugins load
    quickfile = { enabled = true },

    -- Image display in terminal (WezTerm supports Kitty protocol)
    image = { enabled = true },

    -- Zen mode for distraction-free writing (iA Writer-style)
    zen = {
      enabled = true,
      toggles = {
        dim = false,
        git_signs = false,
        mini_diff_signs = false,
        diagnostics = false,
        inlay_hints = false,
      },
      center = true,
      show = {
        statusline = true,
        tabline = true,
      },
      win = {
        style = "zen",
        width = 100, -- 100 column centered width for writing
      },
    },
  })

  -- Set up vim.ui overrides after setup (dressing.nvim was archived and removed).
  -- Use the functions themselves: :checkhealth snacks compares against
  -- Snacks.picker.select and Snacks.input.input (the module table only works via __call).
  vim.ui.select = snacks.picker.select
  vim.ui.input = snacks.input.input
end

return M
