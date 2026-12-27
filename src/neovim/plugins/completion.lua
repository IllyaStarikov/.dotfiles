-- Optimized blink.cmp configuration
-- Based on best practices for performance and functionality

-- Whether Minuet can be loaded. Its directory alone does not tell: it stays behind on a machine
-- where the plugin is disabled, and a source without its module breaks insert mode.
local function has_minuet()
  local ok, lazy = pcall(require, "lazy.core.config")
  local minuet = ok and lazy.plugins["minuet-ai.nvim"]
  return minuet and minuet._.installed or false
end

-- Snippet triggers include plain words (test, with, if), so a snippet offered in a comment or a
-- string is one Enter away from replacing the last word. Only the innermost node counts: code
-- interpolated into a string still gets snippets.
local function in_comment_or_string(ctx)
  -- Highlighted buffers already keep a syntax tree; do not start parsing the others.
  local highlighter = vim.treesitter.highlighter.active[ctx.bufnr]
  if not highlighter then
    return false
  end

  local row, col = ctx.cursor[1] - 1, math.max(ctx.cursor[2] - 1, 0)
  local range = { row, col, row, col }

  -- Every language at the cursor is asked: a comment in embedded code is one only to that code's
  -- parser, and its text may in turn belong to the "comment" parser.
  local function is_prose(tree)
    local node = tree:node_for_range(range, { ignore_injections = true })
    local node_type = node and node:type() or ""
    -- YAML calls every word without quotes a "string_scalar", keys and values alike.
    local is_string = node_type:find("string", 1, true) and node_type ~= "string_scalar"
    if is_string or node_type:find("comment", 1, true) then
      return true
    end
    for _, child in pairs(tree:children()) do
      if child:contains(range) and is_prose(child) then
        return true
      end
    end
    return false
  end

  highlighter.tree:parse({ row, row + 1 })
  return is_prose(highlighter.tree)
end

-- Filetypes where a line often ends in a plain word that is also a snippet trigger: "it" and "sum"
-- in TeX prose, "dev" and "date" in YAML values. There Enter takes a snippet only after it was
-- chosen from the menu; Tab still takes the first entry.
local enter_ends_line = { tex = true, yaml = true }

local function accept_with_enter(cmp)
  local item = cmp.get_selected_item()
  if
    enter_ends_line[vim.bo.filetype]
    and item
    and item.source_id == "snippets"
    and not require("blink.cmp.completion.list").is_explicitly_selected
  then
    return
  end
  return cmp.accept()
end

local function previous_snippet_choice()
  local luasnip = require("luasnip")
  -- A choice stays active after the cursor has left its snippet.
  if luasnip.in_snippet() and luasnip.choice_active() then
    -- blink.cmp maps its keys as expressions, which must not change the text themselves.
    vim.schedule(function()
      luasnip.change_choice(-1)
    end)
    return true
  end
end

-- blink.cmp's own command takes the key even where nothing can answer it. Without a server that
-- has signature help, <C-k> starts a digraph as usual.
local function show_signature(cmp)
  if #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/signatureHelp" }) > 0 then
    return cmp.show_signature()
  end
end

return {
  -- Enable blink.cmp
  enabled = function()
    return true
  end,
  -- Configure snippet preset for LuaSnip
  snippets = {
    preset = "luasnip",
    -- The preset asks whether any snippet can be jumped in, which stays true after leaving one
    -- half filled in. Tab would then move the cursor back there instead of indenting.
    active = function(filter)
      return require("luasnip").locally_jumpable(filter and filter.direction or 1)
    end,
  },
  -- Keymap preset with custom Tab handling
  keymap = {
    preset = "default",
    ["<C-Space>"] = { "show", "show_documentation", "hide_documentation" },
    ["<C-e>"] = { "hide", "fallback" },
    ["<Tab>"] = { "accept", "snippet_forward", "fallback" },
    ["<S-Tab>"] = { "snippet_backward", "fallback" },
    ["<CR>"] = { accept_with_enter, "fallback" },
    ["<C-k>"] = {
      previous_snippet_choice,
      show_signature,
      "hide_signature",
      "fallback",
    },
    ["<C-p>"] = { "select_prev", "fallback" },
    ["<C-n>"] = { "select_next", "fallback" },
    ["<Up>"] = { "select_prev", "fallback" },
    ["<Down>"] = { "select_next", "fallback" },
  },

  -- Appearance settings
  appearance = {
    use_nvim_cmp_as_default = true, -- Use nvim-cmp highlights as fallback
    nerd_font_variant = "mono", -- Use mono variant for consistent width
  },

  -- Completion behavior configuration
  completion = {
    -- Keyword matching settings
    keyword = {
      range = "prefix", -- More efficient than 'full'
    },

    -- Trigger settings for when to show completions
    trigger = {
      show_on_keyword = true,
      show_on_trigger_character = true,
      show_on_insert_on_trigger_character = true,
      show_in_snippet = true,
      show_on_accept_on_trigger_character = true,
      prefetch_on_insert = false,
      show_on_blocked_trigger_characters = {}, -- Don't block any characters
      show_on_x_blocked_trigger_characters = {}, -- Don't block any characters
    },

    -- List configuration
    list = {
      max_items = 200,
      selection = {
        preselect = true,
        auto_insert = true,
      },
    },

    -- Accept behavior
    accept = {
      create_undo_point = true,
      auto_brackets = {
        enabled = true,
        default_brackets = { "(", ")" },
      },
    },

    -- Menu appearance
    menu = {
      max_height = 10,
      draw = {
        columns = {
          { "kind_icon" },
          { "label", "label_description", gap = 1 },
        },
      },
    },

    -- Documentation window
    documentation = {
      auto_show = true,
      auto_show_delay_ms = 500,
      treesitter_highlighting = true,
    },
  },

  -- Fuzzy matching configuration
  fuzzy = {
    -- With CI set, the config downloads nothing: bugreport and the tests start it that way. For the
    -- Rust matcher, blink.cmp fetches a library and writes into the directory of the plugin.
    implementation = vim.env.CI and "lua" or "prefer_rust_with_warning",
    use_proximity = true,
    sorts = { "score", "sort_text" },
  },

  -- Signature help
  signature = {
    enabled = true,
    window = {
      border = "rounded",
    },
  },

  -- Source configuration with performance optimizations
  sources = {
    -- Minimum keyword length to trigger completion. Prose (markdown) waits
    -- for 3 chars so the menu doesn't pop on every word while writing.
    min_keyword_length = function(ctx)
      return vim.bo[ctx.bufnr].filetype == "markdown" and 3 or 0
    end,

    -- Default sources for all filetypes
    default = has_minuet() and { "lsp", "path", "snippets", "buffer", "minuet" }
      or { "lsp", "path", "snippets", "buffer" },

    -- Markdown drops the minuet AI source: prose completion interruptions
    -- outweigh its value there. LSP keeps marksman links + render-markdown
    -- checkbox/callout completions.
    per_filetype = {
      markdown = { "lsp", "path", "snippets", "buffer" },
    },

    -- Provider-specific settings
    providers = {
      lsp = {
        name = "LSP",
        module = "blink.cmp.sources.lsp",
        enabled = true,
        async = true, -- Keep async for performance
        timeout_ms = 5000, -- Increase timeout for LSP requests
        score_offset = 0, -- Boost score for LSP items
        min_keyword_length = 0, -- Show completions immediately after dot
        should_show_items = true,
        fallbacks = {}, -- No fallbacks for LSP
        opts = {
          -- Specific options for LSP source
        },
      },
      snippets = {
        should_show_items = function(ctx)
          return not in_comment_or_string(ctx)
        end,
      },
      buffer = {
        name = "Buffer",
        module = "blink.cmp.sources.buffer",
        enabled = true,
        max_items = 5, -- Limit buffer completions for performance
        score_offset = -3, -- Lower priority than LSP
        opts = {
          -- Only search visible buffers
          get_bufnrs = function()
            return vim
              .iter(vim.api.nvim_list_wins())
              :map(function(win)
                return vim.api.nvim_win_get_buf(win)
              end)
              :filter(function(buf)
                return vim.bo[buf].buftype ~= "nofile"
              end)
              :totable()
          end,
        },
      },
      path = {
        name = "Path",
        module = "blink.cmp.sources.path",
        enabled = true,
        async = false, -- Path completion is fast enough to be sync
        score_offset = 3,
        opts = {
          trailing_slash = true,
          label_trailing_slash = true,
          show_hidden_files_by_default = false,
        },
      },
      minuet = {
        name = "minuet",
        module = "minuet.blink",
        -- Ghost text and this source would cancel each other's requests, so buffers with ghost
        -- text leave it out.
        enabled = function()
          return not vim.b.minuet_virtual_text_auto_trigger
            and not require("plugins.minuet").is_sensitive_buffer()
            and require("minuet.blink"):enabled()
        end,
        async = true,
        timeout_ms = 5000,
        score_offset = 50,
      },
    },
  },
}
