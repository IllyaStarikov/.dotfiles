--
-- plugins.lua
-- Plugin configuration using lazy.nvim (modern plugin manager)
--

-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
---@diagnostic disable-next-line: undefined-field
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local out = vim.fn.system({
    "git",
    "clone",
    "--filter=blob:none",
    "--branch=stable",
    lazyrepo,
    lazypath,
  })
  if vim.v.shell_error ~= 0 then
    -- In headless mode, don't wait for input
    if #vim.api.nvim_list_uis() == 0 then
      io.stderr:write("Failed to clone lazy.nvim: " .. out .. "\n")
      os.exit(1)
    else
      vim.api.nvim_echo({
        { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
        { out, "WarningMsg" },
        { "\nPress any key to exit..." },
      }, true, {})
      vim.fn.getchar()
      os.exit(1)
    end
  end
end
vim.opt.runtimepath:prepend(lazypath)

-- Plugin specifications
require("lazy").setup({
  -- Telescope fuzzy finder
  {
    "nvim-telescope/telescope.nvim",
    dependencies = {
      "nvim-lua/plenary.nvim",
      {
        "nvim-telescope/telescope-fzf-native.nvim",
        build = "make",
        cond = function()
          return vim.fn.executable("make") == 1
        end,
      },
    },
    config = function()
      -- require("telescope") resolves to the PLUGIN module (rtp wins over the
      -- package.path entries init.lua adds), so load_config("telescope") used
      -- to call the plugin's own setup() with no arguments and our config
      -- file never ran. Load the local file by explicit path instead.
      local cfg = vim.fn.stdpath("config") .. "/telescope.lua"
      if vim.fn.filereadable(cfg) == 0 then
        cfg = vim.g.dotfiles .. "/src/neovim/telescope.lua"
      end
      dofile(cfg).setup()
    end,
    keys = {
      {
        "<C-p>",
        function()
          local ok, builtin = pcall(require, "telescope.builtin")
          if ok then
            builtin.find_files()
          end
        end,
        desc = "Find Files",
      },
      {
        "<leader>ff",
        function()
          local ok, builtin = pcall(require, "telescope.builtin")
          if ok then
            builtin.find_files()
          end
        end,
        desc = "Find Files",
      },
      {
        "<leader>fg",
        function()
          local ok, builtin = pcall(require, "telescope.builtin")
          if ok then
            builtin.live_grep()
          end
        end,
        desc = "Live Grep",
      },
      {
        "<leader>fb",
        function()
          local ok, builtin = pcall(require, "telescope.builtin")
          if ok then
            builtin.buffers()
          end
        end,
        desc = "Buffers",
      },
      {
        "<leader>fh",
        function()
          local ok, builtin = pcall(require, "telescope.builtin")
          if ok then
            builtin.help_tags()
          end
        end,
        desc = "Help Tags",
      },
      {
        "<leader>fr",
        function()
          local ok, builtin = pcall(require, "telescope.builtin")
          if ok then
            builtin.oldfiles()
          end
        end,
        desc = "Recent Files",
      },
      {
        "<leader>fc",
        function()
          local ok, builtin = pcall(require, "telescope.builtin")
          if ok then
            builtin.commands()
          end
        end,
        desc = "Commands",
      },
      {
        "<leader>fp",
        function()
          local ok, builtin = pcall(require, "telescope.builtin")
          local config_ok, lazy_config = pcall(require, "lazy.core.config")
          if ok and config_ok then
            builtin.find_files({ cwd = lazy_config.options.root })
          end
        end,
        desc = "Find Plugin File",
      },
    },
  },

  -- Telescope symbols extension for inserting emoji/symbols
  {
    "nvim-telescope/telescope-symbols.nvim",
    dependencies = { "nvim-telescope/telescope.nvim" },
    config = function()
      -- No specific setup needed, but we can add custom symbol sources here if needed
      -- The plugin provides emoji, kaomoji, gitmoji, math, and latex symbols
    end,
  },

  -- snacks.nvim - Modern QoL suite for Neovim
  {
    "folke/snacks.nvim",
    priority = 1000,
    lazy = false,
    config = function()
      local utils = require("utils")
      utils.load_config("plugins.snacks")
    end,
  },

  -- Session management (auto-saves sessions per directory)
  {
    "folke/persistence.nvim",
    event = "BufReadPre",
    opts = {},
  },

  -- UI/UX plugins
  {
    "folke/tokyonight.nvim",
    lazy = false,
    priority = 1000,
    -- No opts: the old `integrations` key doesn't exist in tokyonight (it's a
    -- catppuccin option), and the Visual on_highlights override was dead — the
    -- VisualHighlight ColorScheme autocmd in autocmds.lua always wins.
  },
  -- NOTE: Additional colorschemes are generated from colors.json into
  -- $XDG_CACHE_HOME/nvim/colors/ on demand.
  -- See src/theme/templates/neovim.lua and src/theme/generate-theme.sh
  -- No external plugin dependencies needed
  -- Undotree - Visual undo history
  {
    "mbbill/undotree",
    cmd = "UndotreeToggle",
    keys = {
      { "<leader>u", "<cmd>UndotreeToggle<cr>", desc = "Toggle Undotree" },
    },
  },
  {
    "tpope/vim-fugitive",
    -- Only commands fugitive still ships: the legacy Gstatus/Gblame/Gdiff/...
    -- family is gated behind g:fugitive_legacy_commands and no longer exists.
    cmd = {
      "Git",
      "G",
      "Gdiffsplit",
      "Gvdiffsplit",
      "Gwrite",
      "Gread",
    },
    keys = {
      { "<leader>gs", "<cmd>Git<cr>", desc = "Git status" },
      { "<leader>gb", "<cmd>Git blame<cr>", desc = "Git blame" },
      { "<leader>gd", "<cmd>Gdiffsplit<cr>", desc = "Git diff" },
    },
  },
  -- Lualine - Production-ready statusline with dynamic mode colors
  -- Inspired by: Evil Lualine, LazyVim, lualine-so-fancy.nvim
  {
    "nvim-lualine/lualine.nvim",
    dependencies = { "nvim-tree/nvim-web-devicons" },
    event = "VeryLazy",
    config = function()
      -- TokyoNight-based mode colors for dynamic mode indication
      local mode_colors = {
        n = { fg = "#1a1b26", bg = "#7aa2f7" }, -- Normal: blue
        i = { fg = "#1a1b26", bg = "#9ece6a" }, -- Insert: green
        v = { fg = "#1a1b26", bg = "#bb9af7" }, -- Visual: purple
        V = { fg = "#1a1b26", bg = "#bb9af7" }, -- V-Line: purple
        ["\22"] = { fg = "#1a1b26", bg = "#bb9af7" }, -- V-Block: purple (Ctrl-V)
        c = { fg = "#1a1b26", bg = "#e0af68" }, -- Command: yellow
        R = { fg = "#1a1b26", bg = "#f7768e" }, -- Replace: red
        s = { fg = "#1a1b26", bg = "#7dcfff" }, -- Select: cyan
        S = { fg = "#1a1b26", bg = "#7dcfff" }, -- S-Line: cyan
        t = { fg = "#1a1b26", bg = "#ff9e64" }, -- Terminal: orange
      }

      -- Responsive helpers for window width
      local function hide_in_width()
        return vim.fn.winwidth(0) > 80
      end

      local function wide_window()
        return vim.fn.winwidth(0) > 100
      end

      require("lualine").setup({
        options = {
          icons_enabled = true,
          theme = "auto",
          section_separators = { left = "", right = "" },
          component_separators = { left = "", right = "" },
          globalstatus = true,
          disabled_filetypes = {
            statusline = { "dashboard", "alpha", "lazy", "starter" },
            winbar = {},
          },
          always_divide_middle = true,
          refresh = { statusline = 500 },
        },
        sections = {
          -- Section A: Mode with dynamic colors
          lualine_a = {
            {
              "mode",
              fmt = function(str)
                local mode_map = {
                  NORMAL = "NOR",
                  INSERT = "INS",
                  VISUAL = "VIS",
                  ["V-LINE"] = "V-L",
                  ["V-BLOCK"] = "V-B",
                  COMMAND = "CMD",
                  REPLACE = "REP",
                  SELECT = "SEL",
                  TERMINAL = "TRM",
                  ["O-PENDING"] = "O-P",
                }
                return mode_map[str] or str:sub(1, 3)
              end,
              color = function()
                return mode_colors[vim.fn.mode()] or mode_colors.n
              end,
            },
          },
          -- Section B: Git branch and diff
          lualine_b = {
            { "branch", icon = "\u{e725}", cond = hide_in_width },
            {
              "diff",
              symbols = { added = "+", modified = "~", removed = "-" },
              diff_color = {
                added = { fg = "#9ece6a" },
                modified = { fg = "#e0af68" },
                removed = { fg = "#f7768e" },
              },
              source = function()
                local gs = vim.b.gitsigns_status_dict
                if gs then
                  return { added = gs.added, modified = gs.changed, removed = gs.removed }
                end
              end,
              cond = hide_in_width,
            },
          },
          -- Section C: Diagnostics, filename, macro recording
          lualine_c = {
            {
              "diagnostics",
              sources = { "nvim_diagnostic" },
              symbols = {
                error = "\u{f00d} ",
                warn = "\u{f071} ",
                info = "\u{f05a} ",
                hint = "\u{f0eb} ",
              },
              diagnostics_color = {
                error = { fg = "#f7768e" },
                warn = { fg = "#e0af68" },
                info = { fg = "#7aa2f7" },
                hint = { fg = "#7dcfff" },
              },
              update_in_insert = false,
            },
            {
              "filename",
              path = 1,
              symbols = {
                modified = " \u{f448}",
                readonly = " \u{f023}",
                unnamed = "[No Name]",
                newfile = " \u{f15b}",
              },
              color = function()
                return vim.bo.modified and { fg = "#e0af68", gui = "bold" } or nil
              end,
            },
            -- Macro recording indicator
            {
              function()
                local reg = vim.fn.reg_recording()
                return reg ~= "" and ("\u{f8d9} @" .. reg) or ""
              end,
              color = { fg = "#f7768e", gui = "bold" },
            },
          },
          -- Section X: Search, selection, DAP, LSP
          lualine_x = {
            { "searchcount", maxcount = 999, timeout = 500, cond = wide_window },
            -- Selection count (lines x chars)
            {
              function()
                local mode = vim.fn.mode()
                if mode:find("[vV\22]") then
                  local lines = math.abs(vim.fn.line("v") - vim.fn.line(".")) + 1
                  local chars = vim.fn.wordcount().visual_chars or 0
                  return "\u{f0ce} " .. lines .. "L " .. chars .. "C"
                end
                return ""
              end,
              color = { fg = "#bb9af7", gui = "bold" },
            },
            -- DAP debug status
            {
              function()
                local ok, dap = pcall(require, "dap")
                if ok and dap.session() then
                  return "\u{f188} " .. (dap.session().config.name or "Debug")
                end
                return ""
              end,
              color = { fg = "#e0af68", gui = "bold" },
              cond = function()
                local ok, dap = pcall(require, "dap")
                return ok and dap.session() ~= nil
              end,
            },
            -- LSP servers
            {
              function()
                local clients = vim.lsp.get_clients({ bufnr = 0 })
                if #clients == 0 then
                  return ""
                end
                local names = {}
                for _, c in ipairs(clients) do
                  if c.name ~= "null-ls" and c.name ~= "copilot" then
                    names[#names + 1] = c.name
                  end
                end
                return #names > 0 and ("\u{f233} " .. table.concat(names, ", ")) or ""
              end,
              color = { fg = "#7aa2f7" },
              cond = hide_in_width,
            },
          },
          -- Section Y: Filetype, encoding (conditional), fileformat (conditional)
          lualine_y = {
            { "filetype", colored = true },
            {
              "encoding",
              fmt = string.upper,
              cond = function()
                local enc = vim.bo.fileencoding
                return enc ~= "" and enc ~= "utf-8" and wide_window()
              end,
            },
            {
              "fileformat",
              symbols = { unix = "", dos = "", mac = "" },
              cond = function()
                return vim.bo.fileformat ~= "unix" and wide_window()
              end,
            },
          },
          -- Section Z: Location (line/total, col/total) with mode color
          lualine_z = {
            {
              function()
                local line = vim.fn.line(".")
                local total_lines = vim.fn.line("$")
                local col = vim.fn.col(".")
                local total_cols = vim.fn.col("$") - 1
                return "\u{f063} "
                  .. line
                  .. "/"
                  .. total_lines
                  .. " \u{f061} "
                  .. col
                  .. "/"
                  .. total_cols
              end,
              color = function()
                return mode_colors[vim.fn.mode()] or mode_colors.n
              end,
            },
          },
        },
        inactive_sections = {
          lualine_a = {},
          lualine_b = {},
          lualine_c = {
            {
              "filename",
              path = 1,
              symbols = { modified = " \u{f448}", readonly = " \u{f023}" },
            },
          },
          lualine_x = { "location" },
          lualine_y = {},
          lualine_z = {},
        },
        extensions = {
          "neo-tree",
          "toggleterm",
          "quickfix",
          "fugitive",
          "lazy",
          "trouble",
          "aerial",
          "man",
        },
      })
    end,
  },
  -- Mini.nvim suite - Modern Neovim plugins
  {
    "echasnovski/mini.nvim",
    version = false,
    event = "VeryLazy",
    config = function()
      local utils = require("utils")

      -- mini.surround - Better surround operations
      utils.setup_plugin("mini.surround", {
        mappings = {
          add = "ys",
          delete = "ds",
          find = "",
          find_left = "",
          highlight = "",
          replace = "cs",
          update_n_lines = "",
        },
      })

      -- mini.align - Easy alignment
      utils.setup_plugin("mini.align", {
        mappings = {
          start = "ga",
          start_with_preview = "gA",
        },
      })

      -- mini.pairs - Auto pairs and bracket highlighting
      utils.setup_plugin("mini.pairs", {
        modes = { insert = true, command = false, terminal = false },
        mappings = {
          ["("] = { action = "open", pair = "()", neigh_pattern = "[^\\]." },
          ["["] = { action = "open", pair = "[]", neigh_pattern = "[^\\]." },
          ["{"] = { action = "open", pair = "{}", neigh_pattern = "[^\\]." },

          [")"] = { action = "close", pair = "()", neigh_pattern = "[^\\]." },
          ["]"] = { action = "close", pair = "[]", neigh_pattern = "[^\\]." },
          ["}"] = { action = "close", pair = "{}", neigh_pattern = "[^\\]." },

          ['"'] = {
            action = "closeopen",
            pair = '""',
            neigh_pattern = "[^\\].",
            register = { cr = false },
          },
          ["'"] = {
            action = "closeopen",
            pair = "''",
            neigh_pattern = "[^%a\\].",
            register = { cr = false },
          },
          -- [^\\`]: don't open a new pair right after a backtick, so typing
          -- ``` for a fenced code block yields three backticks, not four.
          ["`"] = {
            action = "closeopen",
            pair = "``",
            neigh_pattern = "[^\\`].",
            register = { cr = false },
          },
        },
      })

      -- mini.ai - Enhanced text objects
      local ai_ok, ai = pcall(require, "mini.ai")
      if ai_ok then
        utils.setup_plugin("mini.ai", {
          n_lines = 500,
          custom_textobjects = {
            o = ai.gen_spec.treesitter({
              a = { "@block.outer", "@conditional.outer", "@loop.outer" },
              i = { "@block.inner", "@conditional.inner", "@loop.inner" },
            }),
            f = ai.gen_spec.treesitter({
              a = "@function.outer",
              i = "@function.inner",
            }),
            c = ai.gen_spec.treesitter({
              a = "@class.outer",
              i = "@class.inner",
            }),
          },
        })
      end
    end,
  },

  -- Kwbd.vim removed: snacks.bufdelete (already configured below) provides
  -- the same "keep window on buffer delete" behavior with a faster, native
  -- implementation. Use `:lua Snacks.bufdelete()` or `<leader>bd`.

  -- Rainbow delimiters for better bracket visualization
  {
    "HiPhish/rainbow-delimiters.nvim",
    event = { "BufReadPre", "BufNewFile" },
    config = function()
      local rainbow_delimiters = require("rainbow-delimiters")

      require("rainbow-delimiters.setup").setup({
        -- Only attach when a treesitter parser is actually installed (Neovim 0.12+
        -- returns nil from get_parser instead of throwing, which crashes the plugin)
        condition = function(bufnr)
          local ft = vim.bo[bufnr].filetype
          if not ft or ft == "" then
            return false
          end
          local lang = vim.treesitter.language.get_lang(ft)
          if not lang then
            return false
          end
          local ok = pcall(vim.treesitter.language.inspect, lang)
          return ok
        end,
        strategy = {
          [""] = rainbow_delimiters.strategy["global"],
          vim = rainbow_delimiters.strategy["local"],
          -- Disable for markdown to avoid conflicts with markview's LaTeX parsing
          markdown = rainbow_delimiters.strategy["noop"],
          markdown_inline = rainbow_delimiters.strategy["noop"],
        },
        query = {
          [""] = "rainbow-delimiters",
          lua = "rainbow-blocks",
          -- Explicitly disable for markdown
          markdown = "",
          markdown_inline = "",
        },
        highlight = {
          "RainbowDelimiterRed",
          "RainbowDelimiterYellow",
          "RainbowDelimiterBlue",
          "RainbowDelimiterOrange",
          "RainbowDelimiterGreen",
          "RainbowDelimiterViolet",
          "RainbowDelimiterCyan",
        },
        -- Exclude filetypes where parser exists but rainbow is unwanted
        blacklist = { -- plugin API name; means "exclude list"
          "markdown",
          "md",
          "mdx",
          "tex",
          "latex",
        },
      })
    end,
  },

  -- Bufferline - Better buffer management
  {
    "akinsho/bufferline.nvim",
    version = "*",
    dependencies = "nvim-tree/nvim-web-devicons",
    event = { "BufReadPre", "BufNewFile" },
    config = function()
      -- Function to get Tokyo Night colors
      local function get_tokyonight_colors()
        local colors = {}
        local has_tokyonight, tokyonight_colors = pcall(require, "tokyonight.colors")

        if has_tokyonight then
          colors = tokyonight_colors.setup()
        else
          -- Default fallback colors
          colors = {
            bg = "#1a1b26",
            bg_dark = "#16161e",
            bg_highlight = "#292e42",
            fg = "#c0caf5",
            fg_dark = "#a9b1d6",
            blue = "#7aa2f7",
          }
        end

        return colors
      end

      -- Setup bufferline with dynamic colors
      local function setup_bufferline()
        local colors = get_tokyonight_colors()

        require("bufferline").setup({
          options = {
            mode = "buffers",
            separator_style = "slope",
            always_show_bufferline = false,
            show_buffer_close_icons = false,
            show_close_icon = false,
            color_icons = true,
            themable = true,
            indicator = {
              style = "icon",
              icon = "▎",
            },
            modified_icon = "●",
            left_trunc_marker = "",
            right_trunc_marker = "",
            offsets = {
              {
                filetype = "neo-tree",
                text = "File Explorer",
                text_align = "center",
                separator = true,
              },
            },
          },
          highlights = {
            fill = {
              bg = colors.bg_dark,
            },
            background = {
              fg = colors.fg,
              bg = colors.bg_dark,
            },
            buffer_visible = {
              fg = colors.fg,
              bg = colors.bg_dark,
            },
            buffer_selected = {
              fg = colors.fg,
              bg = colors.bg,
              bold = true,
              italic = false,
            },
            separator = {
              fg = colors.bg_dark,
              bg = colors.bg_dark,
            },
            separator_visible = {
              fg = colors.bg_dark,
              bg = colors.bg_dark,
            },
            separator_selected = {
              fg = colors.bg_dark,
              bg = colors.bg,
            },
            indicator_selected = {
              fg = colors.blue,
              bg = colors.bg,
            },
            modified = {
              fg = colors.yellow or colors.fg,
              bg = colors.bg_dark,
            },
            modified_selected = {
              fg = colors.yellow or colors.fg,
              bg = colors.bg,
            },
            trunc_marker = {
              fg = colors.blue,
              bg = colors.bg_dark,
              bold = true,
            },
            numbers = {
              fg = colors.blue,
              bg = colors.bg_dark,
              bold = true,
            },
            numbers_visible = {
              fg = colors.blue,
              bg = colors.bg_dark,
              bold = true,
            },
            numbers_selected = {
              fg = colors.blue,
              bg = colors.bg,
              bold = true,
            },
            tab = {
              fg = colors.blue,
              bg = colors.bg_dark,
              bold = true,
            },
            tab_selected = {
              fg = colors.fg,
              bg = colors.bg,
              bold = true,
            },
            tab_close = {
              fg = colors.blue,
              bg = colors.bg_dark,
            },
          },
        })

        -- Force bright colors for bufferline indicators using theme-aware colors
        local function get_hl_color(group, attr)
          local hl = vim.api.nvim_get_hl(0, { name = group, link = false })
          return hl[attr] and string.format("#%06x", hl[attr]) or nil
        end

        local accent = get_hl_color("Function", "fg") or colors.blue or "#7aa2f7"
        local fg_color = get_hl_color("Normal", "fg") or colors.fg or "#c0caf5"

        vim.api.nvim_set_hl(0, "BufferLineNumbers", { fg = accent, bold = true })
        vim.api.nvim_set_hl(0, "BufferLineNumbersVisible", { fg = accent, bold = true })
        vim.api.nvim_set_hl(0, "BufferLineTruncMarker", { fg = accent, bold = true })
        vim.api.nvim_set_hl(0, "BufferLineTab", { fg = fg_color, bold = true })
        vim.api.nvim_set_hl(0, "BufferLineTabClose", { fg = accent, bold = true })
        vim.api.nvim_set_hl(0, "BufferLineOffsetSeparator", { fg = accent, bold = true })
      end

      -- Initial setup
      vim.defer_fn(setup_bufferline, 100)

      -- Reload on colorscheme change (supports all 43 themes)
      vim.api.nvim_create_autocmd("ColorScheme", {
        pattern = "*",
        callback = function()
          vim.defer_fn(setup_bufferline, 100)
        end,
      })
    end,
    keys = {
      { "<S-h>", "<cmd>BufferLineCyclePrev<cr>", desc = "Previous Buffer" },
      { "<S-l>", "<cmd>BufferLineCycleNext<cr>", desc = "Next Buffer" },
      { "[b", "<cmd>BufferLineCyclePrev<cr>", desc = "Previous Buffer" },
      { "]b", "<cmd>BufferLineCycleNext<cr>", desc = "Next Buffer" },
      { "<leader>bp", "<cmd>BufferLineTogglePin<cr>", desc = "Pin Buffer" },
      {
        "<leader>bP",
        "<cmd>BufferLineGroupClose ungrouped<cr>",
        desc = "Close Unpinned Buffers",
      },
      {
        "<leader>bo",
        "<cmd>BufferLineCloseOthers<cr>",
        desc = "Close Other Buffers",
      },
      {
        "<leader>br",
        "<cmd>BufferLineCloseRight<cr>",
        desc = "Close Buffers to Right",
      },
      {
        "<leader>bl",
        "<cmd>BufferLineCloseLeft<cr>",
        desc = "Close Buffers to Left",
      },
      { "<S-Tab>", "<cmd>BufferLineCyclePrev<cr>", desc = "Previous Buffer" },
      { "<Tab>", "<cmd>BufferLineCycleNext<cr>", desc = "Next Buffer" },
    },
  },

  -- Git integration
  {
    "lewis6991/gitsigns.nvim",
    event = { "BufReadPre", "BufNewFile" },
    config = function()
      -- require("gitsigns") resolves to the PLUGIN module (rtp wins over the
      -- package.path entries init.lua adds), so load_config("gitsigns") used
      -- to call the plugin's own setup() with no arguments and our config
      -- file never ran. Load the local file by explicit path instead.
      local cfg = vim.fn.stdpath("config") .. "/gitsigns.lua"
      if vim.fn.filereadable(cfg) == 0 then
        cfg = vim.g.dotfiles .. "/src/neovim/gitsigns.lua"
      end
      dofile(cfg).setup()
    end,
  },
  {
    "sindrets/diffview.nvim",
    cmd = {
      "DiffviewOpen",
      "DiffviewClose",
      "DiffviewToggleFiles",
      "DiffviewFocusFiles",
    },
    dependencies = { "nvim-lua/plenary.nvim" },
  },

  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    opts = {
      plugins = { spelling = true },
      defaults = {
        mode = { "n", "v" },
      },
    },
    -- lazy.nvim automatically calls setup(opts) when opts is provided
  },

  -- Virtual column line (replaces native colorcolumn with cleaner character rendering)
  {
    "lukas-reineke/virt-column.nvim",
    event = "VeryLazy",
    opts = {
      char = "│",
      virtcolumn = "100",
    },
  },

  -- Trouble.nvim v3 - Pretty diagnostics, references, quickfix, loclist
  {
    "folke/trouble.nvim",
    cmd = { "Trouble" },
    dependencies = { "nvim-tree/nvim-web-devicons" },
    opts = {},
    -- <leader>t* prefix: the old <leader>x* keys collided with the Scratch
    -- mappings in keymaps/plugins.lua (lazy's stubs registered later and won).
    keys = {
      { "<leader>tt", "<cmd>Trouble diagnostics toggle<cr>", desc = "Diagnostics (Trouble)" },
      {
        "<leader>tb",
        "<cmd>Trouble diagnostics toggle filter.buf=0<cr>",
        desc = "Buffer Diagnostics (Trouble)",
      },
      { "<leader>tq", "<cmd>Trouble qflist toggle<cr>", desc = "Quickfix List (Trouble)" },
      { "<leader>tl", "<cmd>Trouble loclist toggle<cr>", desc = "Location List (Trouble)" },
      { "<leader>tr", "<cmd>Trouble lsp_references toggle<cr>", desc = "LSP References (Trouble)" },
      { "<leader>ts", "<cmd>Trouble symbols toggle<cr>", desc = "Symbols (Trouble)" },
      { "<leader>tT", "<cmd>Trouble todo toggle<cr>", desc = "Todo Comments (Trouble)" },
      { "gR", "<cmd>Trouble lsp_references toggle<cr>", desc = "LSP References (Trouble)" },
      {
        "[q",
        function()
          if require("trouble").is_open() then
            require("trouble").prev({ skip_groups = true, jump = true })
          else
            local ok, err = pcall(vim.cmd.cprevious)
            if not ok then
              vim.notify(tostring(err), vim.log.levels.ERROR)
            end
          end
        end,
        desc = "Previous Trouble/Quickfix Item",
      },
      {
        "]q",
        function()
          if require("trouble").is_open() then
            require("trouble").next({ skip_groups = true, jump = true })
          else
            local ok, err = pcall(vim.cmd.cnext)
            if not ok then
              vim.notify(tostring(err), vim.log.levels.ERROR)
            end
          end
        end,
        desc = "Next Trouble/Quickfix Item",
      },
    },
  },

  -- Todo comments highlighting
  {
    "folke/todo-comments.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    event = { "BufReadPre", "BufNewFile" },
    opts = {
      signs = true,
      sign_priority = 8,
      keywords = {
        FIX = { icon = " ", color = "error", alt = { "BUG", "FIXIT", "ISSUE" } },
        TODO = { icon = " ", color = "info" },
        FIXME = { icon = " ", color = "fixme" }, -- Personal notes, complementary to TODO
        MARK = { icon = " ", color = "mark" }, -- Special code area marker
        HACK = { icon = " ", color = "warning" },
        WARN = { icon = " ", color = "warning", alt = { "WARNING", "XXX" } },
        PERF = { icon = " ", alt = { "OPTIM", "PERFORMANCE", "OPTIMIZE" } },
        NOTE = { icon = " ", color = "hint", alt = { "INFO" } },
        TEST = {
          icon = "⏲ ",
          color = "test",
          alt = { "TESTING", "PASSED", "FAILED" },
        },
      },
      gui_style = {
        fg = "NONE",
        bg = "BOLD",
      },
      merge_keywords = true,
      highlight = {
        multiline = true,
        multiline_pattern = "^.",
        multiline_context = 10,
        before = "",
        keyword = "wide",
        after = "fg",
        pattern = [[.*<(KEYWORDS)>\s*:?]], -- Require full word match
        comments_only = true,
        max_line_len = 400,
        exclude = {},
      },
      colors = {
        error = { "DiagnosticError", "ErrorMsg", "#DC2626" },
        warning = { "DiagnosticWarn", "WarningMsg", "#FBBF24" },
        info = { "DiagnosticInfo", "#2563EB" },
        hint = { "DiagnosticHint", "#10B981" },
        default = { "Identifier", "#7C3AED" },
        test = { "Identifier", "#FF00FF" },
        fixme = { "DiagnosticHint", "#00CED1" }, -- Dark Turquoise - complementary to TODO's blue
        mark = { "DiagnosticWarn", "#FFD700" }, -- Gold - stands out for special areas
      },
      search = {
        command = "rg",
        args = {
          "--color=never",
          "--no-heading",
          "--with-filename",
          "--line-number",
          "--column",
        },
        pattern = [[\b(KEYWORDS)\b:?]], -- Require full word match
      },
    },
    keys = {
      {
        "]t",
        function()
          require("todo-comments").jump_next()
        end,
        desc = "Next Todo Comment",
      },
      {
        "[t",
        function()
          require("todo-comments").jump_prev()
        end,
        desc = "Previous Todo Comment",
      },
      { "<leader>st", "<cmd>TodoTelescope<cr>", desc = "Search Todo Comments" },
    },
  },

  -- Formatting
  {
    "stevearc/conform.nvim",
    lazy = true,
    cmd = { "ConformInfo", "Format" },
    -- Everything in opts will be passed to setup()
    opts = {
      -- Define your formatters
      formatters_by_ft = {
        lua = { "stylua" },
        python = { "isort", "black" },
        javascript = { "prettierd", "prettier", stop_after_first = true },
        typescript = { "prettierd", "prettier", stop_after_first = true },
        html = { "prettierd", "prettier", stop_after_first = true },
        css = { "prettierd", "prettier", stop_after_first = true },
        json = { "prettierd", "prettier", stop_after_first = true },
        yaml = { "prettierd", "prettier", stop_after_first = true },
        markdown = { "prettierd", "prettier", stop_after_first = true },
      },
      -- Disable format-on-save (only manual :Format)
      format_on_save = false,
      -- Customize formatters
      formatters = {
        shfmt = {
          prepend_args = { "-i", "2" },
        },
      },
    },
  },

  -- nvzone plugins ecosystem
  { "nvzone/volt", lazy = true },
  {
    "nvzone/menu",
    lazy = true,
    dependencies = { "nvzone/volt" },
    -- No config: nvzone/menu has no setup(); its API is require("menu").open().
    -- The old desc-only key stubs (<leader>m/M/mf/mg/...) mapped nothing, named
    -- menus that don't exist, and shadowed the Minuet <leader>m* mappings.
    keys = {
      {
        "<C-t>",
        function()
          require("menu").open("default")
        end,
        desc = "Open Menu",
      },
      {
        "<RightMouse>",
        function()
          require("menu.utils").delete_old_menus()
          vim.cmd.exec('"normal! \\<RightMouse>"')
          local buf = vim.api.nvim_win_get_buf(vim.fn.getmousepos().winid)
          local options = vim.bo[buf].ft == "NvimTree" and "nvimtree" or "default"
          require("menu").open(options, { mouse = true })
        end,
        mode = { "n", "v" },
        desc = "Context Menu",
      },
    },
  },
  {
    "nvzone/typr",
    lazy = true,
    dependencies = { "nvzone/volt" },
    opts = {
      wpm_goal = 130,
      insert_on_start = false,
    },
    cmd = { "Typr", "TyprStats" },
  },

  -- Aerial.nvim - Modern code outline window
  {
    "stevearc/aerial.nvim",
    dependencies = {
      "nvim-treesitter/nvim-treesitter",
      "nvim-tree/nvim-web-devicons",
    },
    opts = {
      backends = { "treesitter", "lsp", "markdown", "man" },

      -- Markdown-specific settings
      markdown = {
        include_yaml_front_matter = false,
      },

      layout = {
        max_width = { 40, 0.2 },
        width = nil,
        min_width = 20,
        default_direction = "right",
        placement = "edge",
      },
      close_automatic_events = { "switch_buffer", "unsupported" },
      keymaps = {
        ["?"] = "actions.show_help",
        ["g?"] = "actions.show_help",
        ["<CR>"] = "actions.jump",
        ["<2-LeftMouse>"] = "actions.jump",
        ["<C-v>"] = "actions.jump_vsplit",
        ["<C-s>"] = "actions.jump_split",
        ["p"] = "actions.scroll",
        ["<C-j>"] = "actions.down_and_scroll",
        ["<C-k>"] = "actions.up_and_scroll",
        ["{"] = "actions.prev",
        ["}"] = "actions.next",
        ["[["] = "actions.prev_up",
        ["]]"] = "actions.next_up",
        ["q"] = "actions.close",
        ["o"] = "actions.tree_toggle",
        ["za"] = "actions.tree_toggle",
        ["O"] = "actions.tree_toggle_recursive",
        ["zA"] = "actions.tree_toggle_recursive",
        ["l"] = "actions.tree_open",
        ["zo"] = "actions.tree_open",
        ["L"] = "actions.tree_open_recursive",
        ["zO"] = "actions.tree_open_recursive",
        ["h"] = "actions.tree_close",
        ["zc"] = "actions.tree_close",
        ["H"] = "actions.tree_close_recursive",
        ["zC"] = "actions.tree_close_recursive",
        ["zr"] = "actions.tree_increase_fold_level",
        ["zR"] = "actions.tree_open_all",
        ["zm"] = "actions.tree_decrease_fold_level",
        ["zM"] = "actions.tree_close_all",
        ["zx"] = "actions.tree_sync_folds",
        ["zX"] = "actions.tree_sync_folds",
      },
      filter_kind = false,
      show_guides = true,
      guides = {
        mid_item = "├─",
        last_item = "└─",
        nested_top = "│ ",
        whitespace = "  ",
      },
    },
    cmd = { "AerialToggle", "AerialOpen", "AerialNavToggle" },
  },

  -- Language specific
  { "justinmk/vim-syntax-extra", ft = { "c", "cpp", "java", "javascript" } },
  { "keith/swift.vim", ft = "swift" },

  -- LaTeX support with vimtex
  {
    "lervag/vimtex",
    ft = { "tex", "latex", "plaintex" },
    config = function()
      require("plugins.vimtex").setup()
    end,
    dependencies = {
      -- Optional: Add LaTeX snippets support
      "L3MON4D3/LuaSnip",
    },
  },

  -- Debug Adapter Protocol (DAP) support
  {
    "mfussenegger/nvim-dap",
    lazy = true,
    dependencies = {
      -- DAP UI for better debugging experience
      {
        "rcarriga/nvim-dap-ui",
        dependencies = {
          "nvim-neotest/nvim-nio", -- Required for dap-ui
        },
      },
      -- Virtual text support for debugging
      "theHamsta/nvim-dap-virtual-text",
      -- Language-specific DAP adapters
      "jay-babu/mason-nvim-dap.nvim", -- Auto-install debug adapters
    },
    config = function()
      -- Set up dap-ui
      local dapui_ok, dapui = pcall(require, "dapui")
      if dapui_ok then
        dapui.setup()
      end

      -- Set up virtual text
      local vt_ok, dap_vt = pcall(require, "nvim-dap-virtual-text")
      if vt_ok then
        dap_vt.setup()
      end

      -- Set up mason-nvim-dap for auto-installing debug adapters
      local mason_dap_ok, mason_dap = pcall(require, "mason-nvim-dap")
      if mason_dap_ok then
        mason_dap.setup({
          automatic_installation = true,
          handlers = {},
        })
      end
    end,
    keys = {
      { "<leader>db", desc = "Toggle Breakpoint" },
      { "<leader>dc", desc = "Continue" },
      { "<leader>ds", desc = "Step Over" },
      { "<leader>di", desc = "Step Into" },
      { "<leader>do", desc = "Step Out" },
      { "<leader>dr", desc = "Restart" },
      { "<leader>dt", desc = "Terminate" },
      { "<leader>du", desc = "Toggle DAP UI" },
      { "<leader>de", desc = "Evaluate Expression" },
    },
  },

  -- LSP and completion plugins
  {
    "neovim/nvim-lspconfig",
    dependencies = { "saghen/blink.cmp" },
    config = function()
      require("lsp").setup()
    end,
  },
  {
    "williamboman/mason.nvim",
    cmd = "Mason",
    build = ":MasonUpdate",
    opts = {
      ensure_installed = {
        "stylua",
        "shfmt",
        "shellcheck",
      },
    },
    config = function(_, opts)
      -- mason.setup() is owned by lsp.lua (rounded-border UI config).
      -- Calling it again here would re-apply defaults over those settings,
      -- and `ensure_installed` was never a mason.setup key anyway — it is
      -- only consumed by the registry loop below.
      local mr = require("mason-registry")
      local function ensure_installed()
        for _, tool in ipairs(opts.ensure_installed) do
          local p = mr.get_package(tool)
          if not p:is_installed() then
            p:install()
          end
        end
      end
      if mr.refresh then
        mr.refresh(ensure_installed)
      else
        ensure_installed()
      end
    end,
  },
  {
    "williamboman/mason-lspconfig.nvim",
    dependencies = { "williamboman/mason.nvim", "neovim/nvim-lspconfig" },
  },

  -- Snippet Engine
  {
    "L3MON4D3/LuaSnip",
    version = "v2.*", -- Use stable v2 releases
    dependencies = {
      "rafamadriz/friendly-snippets", -- Preconfigured snippets
    },
    -- jsregexp build removed: optional feature, times out in CI Docker containers
    config = function()
      require("plugins.snippets").setup()
    end,
    keys = {
      -- Tab/S-Tab handled by blink.cmp to avoid conflicts
      { "<C-j>", mode = { "i", "s" }, desc = "Next choice in snippet" },
      { "<C-k>", mode = { "i", "s" }, desc = "Previous choice in snippet" },
      { "<C-l>", mode = { "i", "s" }, desc = "Expand/Jump in snippet" },
      { "<C-h>", mode = { "i", "s" }, desc = "Jump back in snippet" },
      { "<leader>sl", desc = "Show available snippets" },
    },
  },

  -- Modern high-performance completion
  {
    "saghen/blink.cmp",
    lazy = false,
    priority = 1000,
    dependencies = {
      "rafamadriz/friendly-snippets",
      "L3MON4D3/LuaSnip",
    },
    version = "1.*", -- Use stable releases with prebuilt binaries
    opts = function()
      return require("plugins.completion")
    end,
    -- Allow extending sources array
    opts_extend = { "sources.default" },
    config = function(_, opts)
      -- Setup blink.cmp
      require("blink.cmp").setup(opts)
    end,
  },

  -- AI Code Companion (requires Neovim 0.12+)
  {
    "olimorris/codecompanion.nvim",
    enabled = vim.fn.has("nvim-0.12") == 1,
    dependencies = {
      "nvim-lua/plenary.nvim",
      "nvim-treesitter/nvim-treesitter",
      "saghen/blink.cmp", -- Modern completion for slash commands and variables
      "nvim-telescope/telescope.nvim", -- Optional: For using slash commands
      {
        "stevearc/dressing.nvim", -- Optional: Improves `vim.ui.select`
        opts = {},
      },
    },
    config = function()
      require("plugins.ai").setup()
    end,
  },

  -- AI Inline Completion (disabled on work machines)
  {
    "milanglacier/minuet-ai.nvim",
    enabled = function()
      return (vim.g.work_profile or "personal") == "personal"
    end,
    event = "InsertEnter",
    dependencies = {
      "nvim-lua/plenary.nvim",
    },
    config = function()
      require("plugins.minuet").setup()
    end,
  },

  -- Writing and editing
  -- (markdown-preview.nvim spec lives in the markdown block below — cmd-lazy,
  -- configured via plugins/markdown-preview.lua)
  {
    "nvim-treesitter/nvim-treesitter",
    -- Pin to last commit supporting Neovim 0.11 (c82bf96f dropped 0.11).
    -- Remove this pin once Neovim is upgraded to 0.12+.
    branch = "main",
    commit = "90cd6580e720caedacb91fdd587b747a6e77d61f",
    lazy = false, -- main branch does not support lazy-loading (per upstream README)
    priority = 1000, -- High priority to load first
    build = ":TSUpdate",
    config = function()
      -- Main-branch API: setup() only takes install_dir; there are no
      -- highlight/indent modules. Neovim owns highlighting per buffer
      -- (:h treesitter-highlight), enabled via the FileType autocmd below.
      local ts_ok, ts = pcall(require, "nvim-treesitter")
      if not ts_ok then
        vim.notify("nvim-treesitter not loaded", vim.log.levels.WARN)
        return
      end

      -- Parsers to keep installed. install() is async and a no-op for parsers
      -- already on disk. Skipped in CI: the Docker harness must not hit the
      -- network (plugin steps have tight timeouts there).
      if not vim.env.CI then
        ts.install({
          "markdown",
          "markdown_inline",
          "python",
          "javascript",
          "typescript",
          "lua",
          "vim",
          "bash",
          "html",
          "css",
          "json",
          "yaml",
          "toml",
          "rust",
          "go",
          "c",
          "cpp",
          "java",
          "ruby",
          "php",
          "latex",
          "bibtex",
          "comment",
          "vimdoc",
          "regex",
          "diff",
          "gitignore",
          "query",
          "starlark",
        })
      end

      -- Enable treesitter highlighting whenever a parser exists for the
      -- buffer's filetype. Treesitter indent stays off deliberately: it is
      -- experimental upstream, and indentation here is owned by the Google
      -- style rules in autocmds.lua. Markdown folds likewise stay with the
      -- runtime ftplugin (g.markdown_folding in core/folding.lua).
      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("TreesitterHighlight", { clear = true }),
        desc = "Start treesitter highlighting when a parser is available",
        callback = function(args)
          local buf = args.buf
          -- Skip huge files: a full parse is slower than regex highlighting.
          local max_filesize = 10 * 1024 * 1024 -- 10 MB
          ---@diagnostic disable-next-line: undefined-field
          local ok, stats = pcall((vim.uv or vim.loop).fs_stat, vim.api.nvim_buf_get_name(buf))
          if ok and stats and stats.size > max_filesize then
            return
          end
          -- Escape hatch for pathological markdown buffers (see :TSReset).
          if args.match == "markdown" and vim.b[buf].ts_disable_markdown then
            return
          end
          local lang = vim.treesitter.language.get_lang(args.match) or args.match
          -- No parser for this filetype → keep regex highlighting.
          pcall(vim.treesitter.start, buf, lang)
        end,
      })
    end,
  },
  -- Markdown rendering — clean concealed preview with anti-conceal on cursor line
  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "markdown", "quarto", "rmd" },
    dependencies = {
      "nvim-treesitter/nvim-treesitter",
      "nvim-tree/nvim-web-devicons",
    },
    config = function()
      require("plugins.markdown-render")
    end,
  },
  -- Markdown editing — list continuation, checkbox toggle, TOC, inline styles
  {
    "tadmccorkle/markdown.nvim",
    ft = "markdown",
    config = function()
      require("plugins.markdown-editing")
    end,
  },
  -- Markdown browser preview — full-fidelity HTML (perfect tables, KaTeX math,
  -- mermaid, images) with live scroll sync. Complements the in-buffer
  -- render-markdown toggle (<leader>lmp) with an on-demand browser view
  -- (<leader>lmP). Loaded on demand via its commands; the build step downloads
  -- a prebuilt binary so no node toolchain is required.
  {
    "iamcco/markdown-preview.nvim",
    cmd = { "MarkdownPreview", "MarkdownPreviewStop", "MarkdownPreviewToggle" },
    build = function()
      require("lazy").load({ plugins = { "markdown-preview.nvim" } })
      vim.fn["mkdp#util#install"]()
    end,
    init = function()
      require("plugins.markdown-preview")
    end,
  },
  { "skywind3000/asyncrun.vim", cmd = { "AsyncRun", "AsyncStop" } },
  -- (vim-lion removed: its gl operator was shadowed by the LSP diagnostics
  -- float in every LSP buffer, and mini.align covers alignment via ga/gA.)

  -- File path navigation with line:column support (like foo.c:42:10)
  -- Makes files clickable in terminal output, error messages, stack traces, etc.
  {
    "wsdjeg/vim-fetch",
    lazy = false, -- Load immediately for command line usage
  },

  -- Enhanced gx command for opening files/URLs under cursor
  -- Replaces netrw's gx with a better implementation
  {
    "chrishrb/gx.nvim",
    keys = { { "gx", "<cmd>Browse<cr>", mode = { "n", "x" } } },
    cmd = { "Browse" },
    init = function()
      vim.g.netrw_nogx = 1 -- disable netrw gx
    end,
    dependencies = { "nvim-lua/plenary.nvim" },
    config = function()
      require("gx").setup({
        open_browser_app = "open", -- macOS: "open", Linux: "xdg-open", Windows: "start"
        handlers = {
          plugin = true, -- open plugin links in browser
          github = true, -- open github issues/PRs
          brewfile = true, -- open Homebrew formulae
          package_json = true, -- open npm packages
          search = true, -- search selected text
        },
        handler_options = {
          search_engine = "google", -- google, duckduckgo, bing, ecosia
        },
      })
    end,
  },

  -- Comment.nvim - Smart commenting
  {
    "numToStr/Comment.nvim",
    event = "VeryLazy",
    config = function()
      require("Comment").setup({
        padding = true,
        sticky = true,
        mappings = {
          basic = true,
          extra = true,
        },
      })
    end,
  },

  -- Sniprun - Run code snippets inline (Jupyter-style)
  {
    "michaelb/sniprun",
    build = "sh install.sh",
    lazy = false, -- Preload binary for instant first-run
    keys = {
      {
        "<leader>cr",
        function()
          local pos = vim.api.nvim_win_get_cursor(0)
          vim.cmd("%SnipRun")
          vim.api.nvim_win_set_cursor(0, pos)
        end,
        desc = "Run file",
      },
      { "<leader>cr", ":SnipRun<cr>", mode = "v", desc = "Run selection" },
      { "<leader>cl", "<cmd>SnipRun<cr>", desc = "Run line" },
      { "<leader>cc", "<cmd>SnipClose<cr>", desc = "Clear output" },
      { "<leader>cR", "<cmd>SnipReset<cr>", desc = "Reset runner" },
    },
    config = function(_, opts)
      require("sniprun").setup(opts)
      require("sniprun").start()
      -- Ensure highlights stand out from code (must survive colorscheme changes)
      local function set_sniprun_hl()
        vim.api.nvim_set_hl(
          0,
          "SniprunVirtualTextOk",
          { fg = "#1a1b26", bg = "#9ece6a", bold = true }
        )
        vim.api.nvim_set_hl(
          0,
          "SniprunVirtualTextErr",
          { fg = "#1a1b26", bg = "#f7768e", bold = true }
        )
        vim.api.nvim_set_hl(0, "SniprunFloatingWinOk", { fg = "#9ece6a", bold = true })
        vim.api.nvim_set_hl(0, "SniprunFloatingWinErr", { fg = "#f7768e", bold = true })
      end
      set_sniprun_hl()
      vim.api.nvim_create_autocmd("ColorScheme", {
        callback = function()
          vim.schedule(set_sniprun_hl)
        end,
      })
    end,
    opts = {
      -- VirtualText: inline short results; LongTempFloatingWindow: popup for multiline (tracebacks)
      display = { "VirtualText", "LongTempFloatingWindow" },
      display_options = {
        virtual_text_timeout = 0, -- Don't auto-hide output
      },
      show_no_output = { "Classic" },
      borders = "rounded",
      -- Use Python3_original (runs as file, so __name__ == "__main__" works)
      selected_interpreters = { "Python3_original" },
      repl_enable = {},
      interpreter_options = {
        Python3_original = { error_truncate = "auto" },
      },
      snipruncolors = {
        SniprunVirtualTextOk = { bg = "#9ece6a", fg = "#1a1b26", bold = true },
        SniprunVirtualTextErr = { bg = "#f7768e", fg = "#1a1b26", bold = true },
        SniprunFloatingWinOk = { fg = "#9ece6a" },
        SniprunFloatingWinErr = { fg = "#f7768e" },
      },
    },
  },
}, {
  -- Lazy.nvim options
  defaults = {
    lazy = false, -- Default to not lazy for now, until all plugins are properly configured
    -- Skip UI plugins in headless mode
    cond = function(plugin)
      if #vim.api.nvim_list_uis() == 0 then
        -- Skip UI-specific plugins in headless mode
        local skip_patterns = { "dressing", "noice", "notify", "dashboard", "alpha" }
        for _, pattern in ipairs(skip_patterns) do
          if plugin.name and plugin.name:match(pattern) then
            return false
          end
        end
      end
      return true
    end,
  },
  -- Headless mode configuration for CI
  headless = {
    process = true, -- show output from process commands
    log = true, -- show log messages
    task = true, -- show task start/end
    colors = true, -- use ANSI colors
  },
  -- Install missing plugins on startup. Gate on CI: fresh developer machines
  -- need plugins fetched on first run, but CI Docker containers time out on
  -- the network fetch (10s e2e budget). Off when CI=true, on otherwise.
  install = {
    missing = vim.env.CI ~= "true",
    colorscheme = { "tokyonight", "habamax" },
  },
  ui = {
    icons = {
      cmd = "⌘",
      config = "🛠",
      event = "📅",
      ft = "📂",
      init = "⚙",
      keys = "🗝",
      plugin = "🔌",
      runtime = "💻",
      source = "📄",
      start = "🚀",
      task = "📌",
    },
  },
  checker = {
    enabled = true,
    notify = false,
  },
  change_detection = {
    notify = false, -- Don't notify about config changes
  },
  performance = {
    cache = {
      enabled = true,
    },
    reset_packpath = true,
    rtp = {
      reset = true,
      disabled_plugins = {
        "gzip",
        "matchit",
        -- "matchparen", -- Re-enable for bracket matching
        "netrwPlugin",
        "tarPlugin",
        "tohtml",
        "tutor",
        "zipPlugin",
      },
    },
  },
})
