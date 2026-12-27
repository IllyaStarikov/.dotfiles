--
-- LuaSnip Configuration
-- Advanced snippet engine setup with custom snippets
--
-- IMPORTANT: We exclude languages from friendly-snippets where we have custom
-- snippets to avoid duplicates. Custom snippets take priority and are more
-- tailored to our workflow and Google Style Guide compliance.
--

local M = {}

-- Show the text of LuaSnip's snippet list in a split. LuaSnip's own display function needs
-- vim.diagnostic.disable(), which Neovim 0.13 no longer has.
local function show_snippet_list(text)
  local name = "LuaSnip://Snippets"
  pcall(vim.cmd.bwipeout, name) -- a list that is still open keeps the name taken

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, "\n"))
  vim.diagnostic.enable(false, { bufnr = buf })
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = false

  local win = vim.api.nvim_open_win(buf, true, { split = "right", win = -1 })
  vim.wo[win][0].foldmethod = "indent"
  vim.bo[buf].filetype = "lua"
end

function M.setup()
  local ok, luasnip = pcall(require, "luasnip")
  if not ok then
    vim.notify("LuaSnip not found", vim.log.levels.ERROR)
    return
  end

  -- Configure LuaSnip
  luasnip.config.set_config({
    -- Keep a snippet after leaving it, so that <C-h> can go back into it from the same line
    keep_roots = true,
    link_roots = true,
    link_children = true,
    exit_roots = false,

    -- Dynamic snippets update as you type
    update_events = "TextChanged,TextChangedI",

    -- Autosnippets
    enable_autosnippets = true,

    -- Leave a snippet when the cursor moves out of it
    region_check_events = "CursorMoved",
  })

  -- Filetypes that also use the snippets of a related one. typescriptreact leaves out
  -- "typescript": friendly-snippets already gives it that set.
  for ft, related in pairs({
    bash = "sh",
    zsh = "sh",
    javascriptreact = "javascript",
    typescript = "javascript",
    typescriptreact = "javascript",
  }) do
    luasnip.filetype_extend(ft, { related })
  end

  -- Load snippets from friendly-snippets
  -- Exclude languages where we have custom snippets to avoid duplicates
  require("luasnip.loaders.from_vscode").lazy_load({
    exclude = {
      "python",
      "cpp",
      "c",
      "java",
      "javascript",
      "html",
      "sh",
      "zsh",
      "markdown",
      "tex",
    },
  })

  -- Load custom snippets (config dir is a symlink into src/neovim/)
  local snippet_path = vim.fn.stdpath("config") .. "/snippets"

  -- Load Lua snippets (these take priority over VSCode snippets)
  require("luasnip.loaders.from_lua").lazy_load({
    paths = { snippet_path },
  })

  -- Keymaps for snippet navigation
  -- NOTE: Tab/S-Tab are now handled by blink.cmp to avoid conflicts
  -- Blink.cmp will call LuaSnip for snippet expansion/jumping automatically

  -- The original meaning of a key. It goes before keys that are already waiting, such as the
  -- rest of a macro.
  local function feed_original(key)
    vim.api.nvim_feedkeys(vim.keycode(key), "in", false)
  end

  -- Alternative keys for snippet navigation. LuaSnip remembers the last snippet of the buffer, so
  -- each key first asks whether the cursor is on a line of it. Elsewhere <C-l> does nothing: the
  -- original key would insert a form feed.
  vim.keymap.set({ "i", "s" }, "<C-l>", function()
    if luasnip.expand_or_locally_jumpable() then
      luasnip.expand_or_jump()
    end
  end, { silent = true, desc = "Expand snippet or jump forward" })

  vim.keymap.set({ "i", "s" }, "<C-h>", function()
    if luasnip.locally_jumpable(-1) then
      luasnip.jump(-1)
    else
      feed_original("<C-h>")
    end
  end, { silent = true, desc = "Jump backward in snippet" })

  -- Choice selection. <C-k>, the previous choice, is shared with signature help and mapped in
  -- plugins/completion.lua.
  vim.keymap.set({ "i", "s" }, "<C-j>", function()
    if luasnip.in_snippet() and luasnip.choice_active() then
      luasnip.change_choice(1)
    else
      feed_original("<C-j>")
    end
  end, { silent = true, desc = "Next choice in snippet" })

  vim.keymap.set("n", "<leader>sl", function()
    require("luasnip.extras.snippet_list").open({ display = show_snippet_list })
  end, { desc = "Show available snippets" })
end

return M
