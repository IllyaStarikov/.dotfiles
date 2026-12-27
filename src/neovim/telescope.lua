--
-- telescope.lua
-- Telescope fuzzy finder configuration - modern replacement for FZF
--

local M = {}

function M.setup()
  local telescope_ok, telescope = pcall(require, "telescope")
  if not telescope_ok then
    return
  end

  local actions_ok, actions = pcall(require, "telescope.actions")
  local state_ok, action_state = pcall(require, "telescope.actions.state")

  if not actions_ok or not state_ok then
    return
  end

  -- Open every marked entry, or run the picker's own action when nothing is marked. That action
  -- also handles entries that are not files, such as commands or commits.
  local function open_selected(prompt_bufnr)
    local marked = action_state.get_current_picker(prompt_bufnr):get_multi_selection()
    local entries = vim.tbl_filter(function(entry)
      return entry.path or entry.filename or entry.bufnr
    end, marked)
    if #entries == 0 then
      return actions.select_default(prompt_bufnr)
    end

    actions.close(prompt_bufnr)
    for _, entry in ipairs(entries) do
      if entry.bufnr and vim.api.nvim_buf_is_valid(entry.bufnr) then
        vim.bo[entry.bufnr].buflisted = true
        vim.cmd.buffer(entry.bufnr)
      else
        -- `path` is absolute; the entry's text is relative to the directory of the picker.
        vim.cmd.edit(vim.fn.fnameescape(entry.path or entry.filename))
      end
      if entry.lnum then
        pcall(vim.api.nvim_win_set_cursor, 0, { entry.lnum, math.max((entry.col or 1) - 1, 0) })
      end
    end
  end

  -- PERFORMANCE & UI SETTINGS
  ---@diagnostic disable-next-line: redundant-parameter
  telescope.setup({
    defaults = {
      -- UI Configuration
      prompt_prefix = "🔍 ",
      selection_caret = "▶ ",
      entry_prefix = "  ",
      initial_mode = "insert",
      selection_strategy = "reset",
      -- "ascending" pairs with prompt_position = "top" below: best matches
      -- sort toward the prompt and selection starts there.
      sorting_strategy = "ascending",
      layout_strategy = "horizontal",

      -- Lua patterns (not globs) matched against the whole path with find().
      file_ignore_patterns = {
        "node_modules/",
        "%.git/",
        "%.DS_Store$",
        "%.o$",
        "%.exe$",
        "%.dll$",
        "%.so$",
        "%.dylib$",
        "__pycache__/",
        "%.pyc$",
        "%.venv/",
        "venv/",
        "%.env$",
        "build/",
        "dist/",
        "target/",
        "%.jpg$",
        "%.jpeg$",
        "%.png$",
        "%.gif$",
        "%.pdf$",
        "%.zip$",
        "%.tar%.gz$",
      },

      -- Telescope's own arguments, plus --context=0: rg also reads the user's ripgreprc, and
      -- context lines from there would be listed as results that lead nowhere.
      vimgrep_arguments = {
        "rg",
        "--color=never",
        "--no-heading",
        "--with-filename",
        "--line-number",
        "--column",
        "--smart-case",
        "--context=0",
      },

      -- Layout configuration
      layout_config = {
        horizontal = {
          mirror = false,
          width = 0.87,
          height = 0.80,
          preview_cutoff = 120,
          prompt_position = "top",
          preview_width = function(_, cols, _)
            if cols > 200 then
              return math.floor(cols * 0.4)
            else
              return math.floor(cols * 0.6)
            end
          end,
        },
        vertical = {
          mirror = false,
          width = 0.87,
          height = 0.80,
          preview_cutoff = 40,
          prompt_position = "top",
        },
        flex = {
          horizontal = {
            preview_width = 0.9,
          },
        },
      },

      -- Keymaps within Telescope
      mappings = {
        i = {
          -- Insert mode mappings
          -- Note: Use Tab to select multiple files, then Enter to open all
          ["<C-n>"] = actions.move_selection_next,
          ["<C-p>"] = actions.move_selection_previous,
          ["<C-j>"] = actions.move_selection_next,
          ["<C-k>"] = actions.move_selection_previous,

          ["<C-c>"] = actions.close,
          ["<Esc>"] = actions.close,

          ["<CR>"] = open_selected,
          ["<C-x>"] = actions.select_horizontal,
          ["<C-v>"] = actions.select_vertical,
          ["<C-t>"] = actions.select_tab,

          ["<C-u>"] = actions.preview_scrolling_up,
          ["<C-d>"] = actions.preview_scrolling_down,

          ["<PageUp>"] = actions.results_scrolling_up,
          ["<PageDown>"] = actions.results_scrolling_down,

          ["<Tab>"] = actions.toggle_selection + actions.move_selection_worse,
          ["<S-Tab>"] = actions.toggle_selection + actions.move_selection_better,
          ["<C-q>"] = actions.send_to_qflist + actions.open_qflist,
          ["<M-q>"] = actions.send_selected_to_qflist + actions.open_qflist,

          -- Custom actions
          ["<C-l>"] = actions.complete_tag,
          ["<C-_>"] = actions.which_key, -- keys from pressing <C-/>
        },
        n = {
          -- Normal mode mappings
          ["<Esc>"] = actions.close,
          ["<CR>"] = open_selected,
          ["<C-x>"] = actions.select_horizontal,
          ["<C-v>"] = actions.select_vertical,
          ["<C-t>"] = actions.select_tab,

          ["<Tab>"] = actions.toggle_selection + actions.move_selection_worse,
          ["<S-Tab>"] = actions.toggle_selection + actions.move_selection_better,
          ["<C-q>"] = actions.send_to_qflist + actions.open_qflist,
          ["<M-q>"] = actions.send_selected_to_qflist + actions.open_qflist,

          ["j"] = actions.move_selection_next,
          ["k"] = actions.move_selection_previous,
          ["H"] = actions.move_to_top,
          ["M"] = actions.move_to_middle,
          ["L"] = actions.move_to_bottom,

          ["<Down>"] = actions.move_selection_next,
          ["<Up>"] = actions.move_selection_previous,
          ["gg"] = actions.move_to_top,
          ["G"] = actions.move_to_bottom,

          ["<C-u>"] = actions.preview_scrolling_up,
          ["<C-d>"] = actions.preview_scrolling_down,

          ["<PageUp>"] = actions.results_scrolling_up,
          ["<PageDown>"] = actions.results_scrolling_down,

          ["?"] = actions.which_key,
        },
      },

      -- Sorters: defaults are fine here; the fzf-native extension below
      -- overrides both the file and generic sorters anyway.

      -- Path display configuration
      path_display = { "truncate" },

      -- Window options
      winblend = 0,
      border = true,
      borderchars = { "─", "│", "─", "│", "╭", "╮", "╯", "╰" },
      color_devicons = true,
      set_env = { ["COLORTERM"] = "truecolor" }, -- default = nil,
    },

    -- PICKER-SPECIFIC CONFIGURATIONS
    pickers = {
      -- File pickers
      find_files = {
        theme = "dropdown",
        previewer = false,
        hidden = false,
        -- No find_command: Telescope would append the options of each search to the one table.
        -- Its default is `rg --files`, where rg is installed.
      },

      live_grep = {
        ---@diagnostic disable-next-line: unused-local
        additional_args = function(opts)
          return { "--hidden" }
        end,
        glob_pattern = "!**/.git/*",
      },

      grep_string = {
        ---@diagnostic disable-next-line: unused-local
        additional_args = function(opts)
          return { "--hidden" }
        end,
      },

      -- Buffer picker
      buffers = {
        theme = "dropdown",
        previewer = false,
        initial_mode = "normal",
        mappings = {
          i = {
            ["<C-d>"] = actions.delete_buffer,
          },
          n = {
            ["dd"] = actions.delete_buffer,
          },
        },
      },

      -- Recent files
      oldfiles = {
        theme = "dropdown",
        previewer = false,
      },

      -- Command picker
      commands = {
        theme = "dropdown",
        previewer = false,
      },

      -- Help tags
      help_tags = {
        theme = "ivy",
      },

      -- Git pickers
      git_files = {
        theme = "dropdown",
        previewer = false,
        recurse_submodules = true,
      },

      git_commits = {
        layout_config = {
          horizontal = {
            preview_width = 0.55,
          },
        },
      },

      git_bcommits = {
        layout_config = {
          horizontal = {
            preview_width = 0.55,
          },
        },
      },

      -- LSP pickers
      lsp_references = {
        theme = "cursor",
        initial_mode = "normal",
      },

      lsp_definitions = {
        theme = "cursor",
        initial_mode = "normal",
      },

      lsp_document_symbols = {
        theme = "dropdown",
      },

      lsp_workspace_symbols = {
        theme = "dropdown",
      },

      -- Diagnostic picker
      diagnostics = {
        theme = "ivy",
        initial_mode = "normal",
      },
    },

    -- EXTENSIONS CONFIGURATION
    extensions = {
      fzf = {
        fuzzy = true,
        override_generic_sorter = true,
        override_file_sorter = true,
        case_mode = "smart_case",
      },
    },
  })

  -- LOAD EXTENSIONS
  -- Load fzf native extension for better performance
  pcall(telescope.load_extension, "fzf")
end

return M
