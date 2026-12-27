--
-- plugins.lua
-- Plugin configuration using lazy.nvim (modern plugin manager)
--

-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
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

-- Plugins that exist only at the owner's company come from the private repository. The lockfile
-- in src/neovim is public and lazy.nvim records every installed plugin in it, so a machine with
-- such plugins keeps its own copy. That copy starts from the tracked pins: delete it to pick up
-- newer ones.
local work_specs = {}
local lockfile = vim.fn.stdpath("config") .. "/lazy-lock.json"
if vim.g.work_profile then
  local work_plugins = ("%s/.dotfiles.private/companies/%s/neovim/%s-plugins.lua"):format(
    vim.g.dotfiles,
    vim.g.work_profile,
    vim.g.work_profile
  )
  if vim.fn.filereadable(work_plugins) == 1 then
    local ok, result = pcall(function()
      return dofile(work_plugins).get_specs() or {}
    end)
    if ok then
      work_specs = result
    else
      vim.notify("Failed to load the work plugins: " .. tostring(result), vim.log.levels.ERROR)
    end
  end
  if #work_specs > 0 then
    local tracked = lockfile
    lockfile = vim.fn.stdpath("state") .. "/lazy-lock.json"
    if vim.fn.filereadable(lockfile) == 0 then
      vim.fn.mkdir(vim.fn.stdpath("state"), "p")
      vim.uv.fs_copyfile(tracked, lockfile)
    end
  end
end

-- Plugin specifications
require("lazy").setup({
  -- Telescope fuzzy finder
  {
    "nvim-telescope/telescope.nvim",
    cmd = "Telescope",
    dependencies = {
      "nvim-lua/plenary.nvim",
      "nvim-telescope/telescope-symbols.nvim", -- Emoji, math, LaTeX and gitmoji for <leader>fi*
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
    config = function()
      local persistence = require("persistence")
      persistence.setup()
      -- A script that runs Neovim on a file must not replace the session of the directory. This
      -- is not asked at exit: there is no UI left when the terminal was closed.
      if #vim.api.nvim_list_uis() == 0 then
        persistence.stop()
        vim.api.nvim_create_autocmd("UIEnter", {
          once = true,
          callback = function()
            persistence.start()
          end,
        })
      end
    end,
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
      -- keep-sorted start
      "G",
      "GBrowse",
      "GDelete",
      "GMove",
      "GRemove",
      "GRename",
      "GUnlink",
      "Gcd",
      "Gclog",
      "Gdiffsplit",
      "Gdrop",
      "Ge",
      "Gedit",
      "Ggrep",
      "Ghdiffsplit",
      "Git",
      "Glcd",
      "Glgrep",
      "Gllog",
      "Gpedit",
      "Gr",
      "Gread",
      "Gsplit",
      "Gtabedit",
      "Gvdiffsplit",
      "Gvsplit",
      "Gw",
      "Gwq",
      "Gwrite",
      -- keep-sorted end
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

      -- The one statusline (globalstatus) is as wide as the screen, however it is split.
      local function hide_in_width()
        return vim.o.columns > 80
      end

      local function wide_window()
        return vim.o.columns > 100
      end

      -- The foreground of a highlight group of the current theme, light or dark. It is read when
      -- the statusline is drawn, so it follows a theme switch.
      local function theme_fg(group, gui)
        return function()
          local fg = vim.api.nvim_get_hl(0, { name = group, link = false }).fg
          -- lualine reads a bare number as a terminal colour
          return { fg = fg and ("#%06x"):format(fg), gui = gui }
        end
      end
      local modified_color = theme_fg("DiagnosticWarn", "bold")

      -- lualine's theme for a colorscheme it does not know, with text that can be read: it would
      -- take the colour of the branch name from the background of the selected menu item. lualine
      -- calls this again when the colorscheme changes.
      local function readable_theme()
        local function colors_of(group)
          local hl = vim.api.nvim_get_hl(0, { name = group, link = false })
          return {
            fg = hl.fg and ("#%06x"):format(hl.fg),
            bg = hl.bg and ("#%06x"):format(hl.bg),
          }
        end
        local theme = vim.deepcopy(require("lualine.utils.loader").load_theme("auto"))
        for _, sections in pairs(theme) do
          sections.c = colors_of("StatusLine")
        end
        theme.normal.b = colors_of("Normal")
        theme.inactive = theme.normal
        return theme
      end

      -- The characters of the selection, line breaks included, as in wordcount().visual_chars.
      -- That reads the whole buffer, which is slow in a large file.
      local function selected_chars(mode)
        if mode == "\22" then
          -- getregion() pads the lines of a block with spaces when 'virtualedit' has "block"
          return vim.fn.wordcount().visual_chars
        end
        local from, to = vim.fn.getpos("v"), vim.fn.getpos(".")
        local lines = vim.fn.getregion(from, to, { type = mode })
        if from[2] > to[2] or (from[2] == to[2] and from[3] > to[3]) then
          to = from
        end
        local has_last_break = mode == "V" or to[3] > #vim.fn.getline(to[2])
        local breaks = has_last_break and #lines or #lines - 1
        return vim.fn.strchars(table.concat(lines), true) + breaks
      end

      require("lualine").setup({
        options = {
          icons_enabled = true,
          theme = readable_theme,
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
                return vim.bo.modified and modified_color() or nil
              end,
            },
            -- Macro recording indicator
            {
              function()
                local reg = vim.fn.reg_recording()
                return reg ~= "" and ("\u{f044b} @" .. reg) or ""
              end,
              color = theme_fg("DiagnosticError", "bold"),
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
                  return "\u{f0ce} " .. lines .. "L " .. selected_chars(mode) .. "C"
                end
                return ""
              end,
              color = theme_fg("Statement", "bold"),
            },
            -- DAP debug status. Never require("dap") here: that would load the whole debugger
            -- as soon as the statusline is drawn.
            {
              function()
                return "\u{f188} " .. (package.loaded["dap"].session().config.name or "Debug")
              end,
              color = theme_fg("DiagnosticWarn", "bold"),
              cond = function()
                local dap = package.loaded["dap"]
                return dap ~= nil and dap.session() ~= nil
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
              color = theme_fg("Function"),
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
    "nvim-mini/mini.nvim",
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
      -- In Visual mode "ys" would make every plain y wait for 'timeoutlen'. Use S there, as
      -- vim-surround does (:h MiniSurround-vim-surround-config).
      vim.keymap.del("x", "ys")
      vim.keymap.set("x", "S", [[:<C-u>lua MiniSurround.add("visual")<CR>]], {
        silent = true,
        desc = "Add surrounding to selection",
      })
      vim.keymap.set("n", "yss", "ys_", { remap = true, desc = "Add surrounding to line" })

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
        strategy = {
          [""] = rainbow_delimiters.strategy["global"],
          vim = rainbow_delimiters.strategy["local"],
        },
        query = {
          [""] = "rainbow-delimiters",
          lua = "rainbow-blocks",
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
        -- The plugin's name for the languages (not file types) that it leaves alone
        blacklist = { "markdown", "latex" },
      })
    end,
  },

  -- Bufferline - Better buffer management
  {
    "akinsho/bufferline.nvim",
    version = "*",
    dependencies = "nvim-tree/nvim-web-devicons",
    event = { "BufReadPre", "BufNewFile" },
    init = function()
      -- A map of <Tab> alone also catches <C-i>, the jump forward (:help <Tab>). This cannot go
      -- in `keys`: lazy.nvim takes the two for the same key and would drop <Tab>.
      vim.keymap.set("n", "<C-i>", "<C-i>", { desc = "Jump Forward" })
    end,
    -- No `highlights`: the colorscheme defines the BufferLine groups.
    opts = {
      options = {
        separator_style = "slope",
        always_show_bufferline = false,
        show_buffer_close_icons = false,
        show_close_icon = false,
      },
    },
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
      "DiffviewFileHistory",
      "DiffviewRefresh",
      "DiffviewLog",
    },
    dependencies = { "nvim-lua/plenary.nvim" },
  },

  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    opts = {
      -- The names of the leader prefixes, as in keymaps/KEYMAPS.md
      spec = {
        mode = { "n", "x" },
        { "<leader>a", group = "AI" },
        { "<leader>b", group = "Buffer" },
        { "<leader>c", group = "Code" },
        { "<leader>d", group = "Debug" },
        { "<leader>e", group = "Editor" },
        { "<leader>f", group = "Find" },
        { "<leader>fi", group = "Insert symbol" },
        { "<leader>g", group = "Git" },
        { "<leader>h", group = "Hunks" },
        { "<leader>l", group = "Language" },
        { "<leader>ll", group = "LaTeX" },
        { "<leader>lm", group = "Markdown" },
        { "<leader>m", group = "Minuet" },
        { "<leader>n", group = "Notes" },
        { "<leader>o", group = "Open" },
        { "<leader>q", group = "Quickfix" },
        { "<leader>r", group = "Rename" },
        { "<leader>s", group = "Search and snippets" },
        { "<leader>t", group = "Trouble" },
        { "<leader>w", group = "Window" },
        { "<leader>x", group = "Scratch" },
        { "<leader>y", group = "Yank", mode = "n" },
      },
    },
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
      keywords = {
        FIX = { alt = { "BUG", "FIXIT", "ISSUE" } }, -- without FIXME, which has its own entry
        -- Personal notes, complementary to TODO
        FIXME = { icon = "\u{f188} ", color = "fixme" },
        -- Special code area marker
        MARK = { icon = "\u{f02e} ", color = "mark" },
      },
      -- Both patterns also find a keyword that has no colon after it
      highlight = { pattern = [[.*<(KEYWORDS)>\s*:?]] },
      search = { pattern = [[\b(KEYWORDS)\b:?]] },
      colors = {
        fixme = { "DiagnosticHint", "#00CED1" }, -- Dark Turquoise - complementary to TODO's blue
        mark = { "DiagnosticWarn", "#FFD700" }, -- Gold - stands out for special areas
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
    -- Not :Format, which commands.lua defines: lazy.nvim deletes the commands named here when
    -- the plugin loads.
    cmd = { "ConformInfo" },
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
          require("menu").open("default", { mouse = true })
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
    opts = {},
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
    cmd = {
      "AerialToggle",
      "AerialOpen",
      "AerialOpenAll",
      "AerialClose",
      "AerialCloseAll",
      "AerialNext",
      "AerialPrev",
      "AerialGo",
      "AerialInfo",
      "AerialNavToggle",
      "AerialNavOpen",
      "AerialNavClose",
    },
  },

  -- Language specific
  -- Its C syntax is not used: treesitter highlights C.
  { "justinmk/vim-syntax-extra", ft = { "lex", "yacc" } },
  { "keith/swift.vim", ft = "swift" },

  -- LaTeX support with vimtex
  {
    "lervag/vimtex",
    -- VimTeX loads its parts on demand itself. A PDF viewer jumps back to the source by starting
    -- Neovim with :VimtexInverseSearch, which has to exist before any TeX file is open.
    lazy = false,
    init = function()
      require("plugins.vimtex").setup()
    end,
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
    event = "BufNewFile */.vscode/launch.json", -- nvim-dap starts this file with a template
    cmd = {
      -- keep-sorted start
      "DapClearBreakpoints",
      "DapContinue",
      "DapDisconnect",
      "DapEval",
      "DapInstall",
      "DapNew",
      "DapPause",
      "DapRestartFrame",
      "DapSetLogLevel",
      "DapShowLog",
      "DapStepInto",
      "DapStepOut",
      "DapStepOver",
      "DapTerminate",
      "DapToggleBreakpoint",
      "DapToggleRepl",
      "DapUninstall",
      "DapVirtualTextDisable",
      "DapVirtualTextEnable",
      "DapVirtualTextForceRefresh",
      "DapVirtualTextToggle",
      -- keep-sorted end
    },
    config = function()
      -- The interpreter to debug a Python program with: the active environment, then a virtual
      -- environment at or above the file, then python3 from PATH.
      local function debug_python()
        local active = vim.env.VIRTUAL_ENV or vim.env.CONDA_PREFIX
        if active then
          return active .. "/bin/python"
        end
        local venv = vim.fs.find(function(name, path)
          return (name == ".venv" or name == "venv")
            and vim.fn.executable(vim.fs.joinpath(path, name, "bin/python")) == 1
        end, { upward = true, path = vim.fn.expand("%:p:h") })[1]
        return venv and venv .. "/bin/python" or vim.fn.exepath("python3")
      end

      -- The program that Cargo has built from the package of the current file
      local function cargo_program()
        local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
        if not file or vim.bo.filetype ~= "rust" then
          return nil
        end
        local metadata
        pcall(function()
          local cargo = { "cargo", "metadata", "--no-deps", "--offline", "--format-version", "1" }
          local options = { cwd = vim.fs.dirname(file), text = true, timeout = 5000 }
          metadata = vim.json.decode(vim.system(cargo, options):wait().stdout)
        end)
        local package_dir, targets = "", {}
        for _, package in ipairs(metadata and metadata.packages or {}) do
          local dir = vim.fs.dirname(package.manifest_path)
          if vim.fs.relpath(dir, file) and #dir > #package_dir then
            package_dir, targets = dir, package.targets
          end
        end
        local name
        for _, target in ipairs(targets) do
          if vim.list_contains(target.kind, "bin") then
            name = target.src_path == file and target.name or name or target.name
          end
        end
        local program = name and vim.fs.joinpath(metadata.target_directory, "debug", name)
        return program and vim.fn.executable(program) == 1 and program or nil
      end

      -- Asks for the program to debug. The prompt starts with the last answer for the same Cargo
      -- program or, in other languages, for the same working directory.
      local last_programs = {}
      local function debug_program()
        local cwd = vim.fn.getcwd() .. "/"
        local suggestion = cargo_program() or cwd
        local default = last_programs[suggestion] or suggestion
        local program = vim.fn.input("Path to executable: ", default, "file")
        if program == "" then
          return require("dap").ABORT
        end
        last_programs[suggestion] = program
        last_programs[cwd] = program
        return program
      end

      -- Set up dap-ui
      local dapui_ok, dapui = pcall(require, "dapui")
      if dapui_ok then
        dapui.setup()
        -- dap-ui sends the program's terminal to its own console window, so a program that asks
        -- for input seems to hang unless the windows are open. They stay open after the session:
        -- closing them would hide the output of a short program. <leader>du closes them.
        local dap = require("dap")
        dap.listeners.before.launch.open_dapui = function()
          dapui.open()
        end
        dap.listeners.before.attach.open_dapui = function()
          dapui.open()
        end
      end

      -- Set up virtual text
      local vt_ok, dap_vt = pcall(require, "nvim-dap-virtual-text")
      if vt_ok then
        dap_vt.setup()
      end

      -- Install the debug adapters the first time the debugger is used, and set them up
      local mason_dap_ok, mason_dap = pcall(require, "mason-nvim-dap")
      if mason_dap_ok then
        mason_dap.setup({
          ensure_installed = vim.g.work_lsp_override and {} or { "python", "codelldb", "js" },
          handlers = {
            -- Without a pythonPath debugpy runs the program with its own interpreter, which
            -- has none of the project's packages.
            python = function(config)
              for _, configuration in ipairs(config.configurations) do
                configuration.pythonPath = debug_python
              end
              mason_dap.default_setup(config)
              -- What VS Code calls it in .vscode/launch.json, which nvim-dap reads too
              local adapters = require("dap").adapters
              adapters.debugpy = adapters.python
            end,
            codelldb = function(config)
              for _, configuration in ipairs(config.configurations) do
                configuration.program = debug_program
              end
              mason_dap.default_setup(config)
              local adapters = require("dap").adapters
              adapters.lldb = adapters.codelldb
            end,
            -- mason-nvim-dap installs this adapter but has no setup for it
            js = function()
              local dap = require("dap")
              dap.adapters["pwa-node"] = {
                type = "server",
                host = "localhost",
                port = "${port}",
                executable = { command = "js-debug-adapter", args = { "${port}" } },
              }
              -- The adapter only knows the new name of the type; launch.json may have the old one
              dap.adapters.node = function(callback, config)
                config.type = "pwa-node"
                callback(dap.adapters["pwa-node"])
              end
              for _, filetype in ipairs({ "javascript", "typescript" }) do
                dap.configurations[filetype] = {
                  {
                    type = "pwa-node",
                    request = "launch",
                    name = "Node: Launch file",
                    program = "${file}",
                    cwd = "${workspaceFolder}",
                  },
                }
              end
            end,
          },
        })
      end
    end,
    -- Every key needs its action here. lazy.nvim deletes a key that has only a description once
    -- the plugin is loaded, and <leader>d alone deletes text (keymaps/core.lua).
    keys = {
      -- Breakpoints
      {
        "<leader>db",
        function()
          require("dap").toggle_breakpoint()
        end,
        desc = "Toggle Breakpoint",
      },
      {
        "<leader>dB",
        function()
          local condition = vim.fn.input("Breakpoint condition: ")
          if condition ~= "" then -- which is also what a cancelled prompt returns
            require("dap").set_breakpoint(condition)
          end
        end,
        desc = "Set Conditional Breakpoint",
      },
      {
        "<leader>dlp",
        function()
          local message = vim.fn.input("Log point message: ")
          if message ~= "" then
            require("dap").set_breakpoint(nil, nil, message)
          end
        end,
        desc = "Set Log Point",
      },
      {
        "<leader>dbc",
        function()
          require("dap").clear_breakpoints()
        end,
        desc = "Clear All Breakpoints",
      },
      {
        "<leader>dbl",
        function()
          require("dap").list_breakpoints(true) -- true opens the quickfix window
        end,
        desc = "List Breakpoints",
      },
      -- Session
      {
        "<leader>dc",
        function()
          require("dap").continue()
        end,
        desc = "Continue/Start Debugging",
      },
      {
        "<leader>dr",
        function()
          require("dap").restart()
        end,
        desc = "Restart Debug Session",
      },
      {
        "<leader>drl",
        function()
          require("dap").run_last()
        end,
        desc = "Run Last Configuration",
      },
      {
        "<leader>dro",
        function()
          require("dap").run_to_cursor()
        end,
        desc = "Run to Cursor",
      },
      {
        "<leader>dt",
        function()
          require("dap").terminate()
        end,
        desc = "Terminate Debug Session",
      },
      {
        "<leader>dq",
        function()
          require("dap").close()
        end,
        desc = "Close Debug Session",
      },
      -- Stepping
      {
        "<leader>ds",
        function()
          require("dap").step_over()
        end,
        desc = "Step Over",
      },
      {
        "<leader>di",
        function()
          require("dap").step_into()
        end,
        desc = "Step Into",
      },
      {
        "<leader>do",
        function()
          require("dap").step_out()
        end,
        desc = "Step Out",
      },
      {
        "<F10>",
        function()
          require("dap").step_over()
        end,
        desc = "DAP Step Over",
      },
      {
        "<F11>",
        function()
          require("dap").step_into()
        end,
        desc = "DAP Step Into",
      },
      {
        "<F12>",
        function()
          require("dap").step_out()
        end,
        desc = "DAP Step Out",
      },
      {
        "<leader>dj",
        function()
          require("dap").down()
        end,
        desc = "Go Down Stack Frame",
      },
      {
        "<leader>dk",
        function()
          require("dap").up()
        end,
        desc = "Go Up Stack Frame",
      },
      -- Inspecting
      {
        "<leader>dR",
        function()
          require("dap").repl.open()
        end,
        desc = "Open REPL",
      },
      {
        "<leader>dE",
        function()
          vim.ui.input({ prompt = "Expression: " }, function(expr)
            if expr then
              require("dapui").eval(expr)
            end
          end)
        end,
        desc = "Evaluate Expression",
      },
      {
        "<leader>de",
        function()
          require("dap.ui.widgets").hover()
        end,
        mode = { "n", "x" },
        desc = "Evaluate Under Cursor or Selection",
      },
      {
        "<leader>dh",
        function()
          require("dap.ui.widgets").hover()
        end,
        desc = "Hover Variables",
      },
      {
        "<leader>dp",
        function()
          require("dap.ui.widgets").preview()
        end,
        desc = "Preview Variables",
      },
      {
        "<leader>dS",
        function()
          local widgets = require("dap.ui.widgets")
          widgets.sidebar(widgets.scopes).open()
        end,
        desc = "Open Sidebar (Scopes)",
      },
      {
        "<leader>dF",
        function()
          local widgets = require("dap.ui.widgets")
          widgets.sidebar(widgets.frames).open()
        end,
        desc = "Open Sidebar (Frames)",
      },
      {
        "<leader>dvt",
        function()
          require("nvim-dap-virtual-text").toggle()
        end,
        desc = "Toggle Virtual Text",
      },
      -- Debug UI
      {
        "<leader>du",
        function()
          require("dapui").toggle()
        end,
        desc = "Toggle DAP UI",
      },
      {
        "<leader>dU",
        function()
          require("dapui").open()
        end,
        desc = "Open DAP UI",
      },
      {
        "<leader>dC",
        function()
          require("dapui").close()
        end,
        desc = "Close DAP UI",
      },
    },
  },

  -- LSP and completion plugins
  {
    "neovim/nvim-lspconfig",
    dependencies = { "saghen/blink.cmp" },
    config = function()
      require("lsp").setup()
      -- The language servers and formatters that Mason installed have to be found before Mason
      -- itself is loaded.
      if not vim.g.work_lsp_override then
        vim.env.PATH = vim.fn.stdpath("data") .. "/mason/bin:" .. vim.env.PATH
      end
    end,
  },
  {
    "mason-org/mason.nvim",
    event = "VeryLazy",
    -- Mason defines these in setup(). VeryLazy never comes without a UI, so src/setup/update.sh
    -- needs the commands to load it.
    cmd = {
      "Mason",
      "MasonInstall",
      "MasonLog",
      "MasonUninstall",
      "MasonUninstallAll",
      "MasonUpdate",
    },
    build = ":MasonUpdate",
    opts = {
      ui = {
        border = "rounded",
        icons = {
          package_installed = "✓",
          package_pending = "➜",
          package_uninstalled = "✗",
        },
      },
      -- Not an option of Mason: config below installs those that nothing else provides
      ensure_installed = {
        "stylua",
        "shfmt",
        "shellcheck",
      },
    },
    config = function(_, opts)
      -- A company that sets up its own language servers does without Mason. This is asked here
      -- and not in `cond` because lsp.lua clears the flag when the company has none.
      if vim.g.work_lsp_override then
        return
      end
      -- setup() registers the package registry. A refresh before it runs with no registry and
      -- leaves a cache that makes every start download the registry again.
      require("mason").setup({ ui = opts.ui, PATH = "skip" })
      local mr = require("mason-registry")
      -- Mason's directory comes first in PATH, so its copy of a tool that is installed some other
      -- way would make Neovim lint and format with another version than the shell.
      local mason_bin = vim.fn.stdpath("data") .. "/mason/bin"
      local function provided_elsewhere(tool)
        return vim.iter(vim.split(vim.env.PATH, ":")):any(function(dir)
          return dir ~= mason_bin and vim.fn.executable(dir .. "/" .. tool) == 1
        end)
      end
      local function ensure_installed()
        for _, tool in ipairs(opts.ensure_installed) do
          if not provided_elsewhere(tool) then
            local p = mr.get_package(tool)
            if not p:is_installed() then
              p:install()
            end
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
    "mason-org/mason-lspconfig.nvim",
    event = "VeryLazy",
    cmd = { "LspInstall", "LspUninstall" },
    -- nvim-lspconfig first: its config decides whether this machine uses Mason
    dependencies = { "neovim/nvim-lspconfig", "mason-org/mason.nvim" },
    config = function()
      if vim.g.work_lsp_override then
        return
      end
      require("mason-lspconfig").setup({
        ensure_installed = require("lsp").mason_servers,
        -- lsp.lua enables the servers itself
        automatic_enable = false,
      })
    end,
  },

  -- Snippet Engine
  {
    "L3MON4D3/LuaSnip",
    version = "v2.*", -- Use stable v2 releases
    event = "InsertEnter",
    dependencies = {
      "rafamadriz/friendly-snippets", -- Preconfigured snippets
    },
    -- jsregexp build removed: optional feature, times out in CI Docker containers
    config = function()
      require("plugins.snippets").setup()
    end,
    keys = {
      -- <Tab>, <S-Tab> and <C-k> (previous choice) belong to blink.cmp: plugins/completion.lua
      { "<C-j>", mode = { "i", "s" }, desc = "Next choice in snippet" },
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
    -- Its snippet source is LuaSnip, which is not a dependency because it would load at startup
    -- with this plugin.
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

  -- AI Code Companion (disabled on work machines)
  {
    "olimorris/codecompanion.nvim",
    cond = function()
      return (vim.g.work_profile or "personal") == "personal"
    end,
    cmd = {
      "CodeCompanion",
      "CodeCompanionActions",
      "CodeCompanionChat",
      "CodeCompanionCLI",
      "CodeCompanionCmd",
      "CodeCompanionCodeReview",
    },
    dependencies = {
      "nvim-lua/plenary.nvim",
      "nvim-treesitter/nvim-treesitter",
      "saghen/blink.cmp", -- Modern completion for slash commands and variables
      "nvim-telescope/telescope.nvim", -- Optional: For using slash commands
      -- vim.ui.select/input come from snacks.nvim (plugins/snacks.lua); the archived
      -- dressing.nvim used to be listed here and overrode them when this loaded.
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
    cmd = "Minuet",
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
    -- main branch needs Neovim 0.12+ and tree-sitter-cli 0.26.1+ (brew, not npm)
    branch = "main",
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
          local stats = vim.uv.fs_stat(vim.api.nvim_buf_get_name(buf))
          if stats and stats.size > max_filesize then
            return
          end
          -- Escape hatch for pathological markdown buffers (see :TSReset).
          if args.match == "markdown" and vim.b[buf].ts_disable_markdown then
            return
          end
          -- VimTeX needs its own syntax rules to find math and to conceal macros
          -- (:h vimtex-faq-treesitter).
          if args.match == "tex" or args.match == "plaintex" then
            return
          end
          local lang = vim.treesitter.language.get_lang(args.match) or args.match
          -- No parser or no highlights query for this filetype → keep regex highlighting.
          -- vim.treesitter.start() only needs the parser: without a query it would turn regex
          -- highlighting off and put nothing in its place.
          local query_ok, query = pcall(vim.treesitter.query.get, lang, "highlights")
          if query_ok and query then
            pcall(vim.treesitter.start, buf, lang)
            return
          end
          -- snacks.quickfile starts treesitter for the first file without that check, and does so
          -- after this event. Stopping it brings regex highlighting back.
          vim.schedule(function()
            local active = vim.treesitter.highlighter.active[buf]
            if active and active.tree:lang() == lang then
              vim.treesitter.stop(buf)
            end
          end)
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
  -- (<leader>lmP). The build step downloads a prebuilt binary so no node
  -- toolchain is required.
  {
    "iamcco/markdown-preview.nvim",
    -- The plugin defines its commands per buffer when a markdown file is opened
    ft = "markdown",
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
  -- Replaces Neovim's own gx, which knows no plugin names, GitHub issues or web searches
  {
    "chrishrb/gx.nvim",
    keys = { { "gx", "<cmd>Browse<cr>", mode = { "n", "x" } } },
    cmd = { "Browse" },
    dependencies = { "nvim-lua/plenary.nvim" },
    config = function()
      -- Every handler is on unless it is set to false, and gx.nvim picks the program that opens
      -- links for the operating system.
      require("gx").setup({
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
      -- Comment.nvim expects vim.treesitter.get_parser() to throw when there is no parser. It
      -- returns nil since Neovim 0.12, which made gcc fail in every such filetype.
      local ft = require("Comment.ft")
      local calculate = ft.calculate
      ft.calculate = function(ctx)
        if not vim.treesitter.get_parser(0, nil, { error = false }) then
          return ft.get(vim.bo.filetype, ctx.ctype)
        end
        return calculate(ctx)
      end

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
    cmd = { "SnipRun", "SnipInfo", "SnipReset", "SnipClose", "SnipReplMemoryClean" },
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
      -- Not mode "v": that includes Select mode, where a typed space replaces a placeholder
      { "<leader>cr", ":SnipRun<cr>", mode = "x", desc = "Run selection" },
      { "<leader>cl", "<cmd>SnipRun<cr>", desc = "Run line" },
      { "<leader>cc", "<cmd>SnipClose<cr>", desc = "Clear output" },
      { "<leader>cR", "<cmd>SnipReset<cr>", desc = "Reset runner" },
    },
    config = function(_, opts)
      require("sniprun").setup(opts)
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

  work_specs,
}, {
  -- Lazy.nvim options
  lockfile = lockfile,
  defaults = {
    lazy = false, -- Default to not lazy for now, until all plugins are properly configured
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
  -- It would hold up the UI and fetch every plugin hourly, only to list the updates in :Lazy.
  -- :Lazy check does that on demand.
  checker = {
    enabled = false,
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
        -- "matchparen", -- Re-enable for bracket matching
        "netrwPlugin",
        "tarPlugin",
        "tutor",
        "zip",
        "zipPlugin", -- the name of zip before Neovim 0.13
      },
    },
  },
})
