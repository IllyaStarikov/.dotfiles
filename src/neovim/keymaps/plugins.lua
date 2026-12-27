--
-- keymaps/plugins.lua
-- Plugin-specific mappings organized by logical category
--
-- Prefix Guide:
--   a = AI (CodeCompanion)
--   b = Buffer
--   c = Code (symbols, LSP, run)
--   d = Debug (see debug.lua)
--   e = Editor (zen, toggles)
--   f = Find (Telescope)
--   g = Git
--   l = Language (filetype-specific)
--   m = Minuet (AI completion)
--   n = Notes (notifications)
--   o = Open (explorer, terminal)
--   q = Quickfix
--   w = Window
--   x = Scratch
--

local map = vim.keymap.set

-- Snacks helper
local function get_snacks()
  local ok, snacks = pcall(require, "snacks")
  if ok then
    return snacks
  end
  return nil
end

-- Telescope helper. Telescope writes into the options it gets, so each call has its own copy.
local function telescope_builtin(picker, opts_override)
  return function()
    local ok, builtin = pcall(require, "telescope.builtin")
    if ok and builtin[picker] then
      builtin[picker](vim.deepcopy(opts_override))
    else
      vim.notify("Telescope not available", vim.log.levels.WARN)
    end
  end
end

-- ============================================================================
-- AI (<leader>a) - CodeCompanion
-- ============================================================================
-- plugins.lua loads CodeCompanion only on a personal machine
if (vim.g.work_profile or "personal") == "personal" then
  local ok, ai_config = pcall(require, "plugins.ai")
  if not ok then
    ai_config = {}
  end

  -- Chat and interaction
  map("n", "<leader>ac", "<cmd>CodeCompanionChat<cr>", { desc = "AI Chat" })
  map("x", "<leader>ac", "<cmd>CodeCompanionChat<cr>", { desc = "AI Chat with selection" })
  map("n", "<leader>aa", "<cmd>CodeCompanionActions<cr>", { desc = "AI Actions" })
  map("x", "<leader>aa", "<cmd>CodeCompanionActions<cr>", { desc = "AI Actions" })
  map("n", "<leader>ai", "<cmd>CodeCompanion<cr>", { desc = "AI Inline" })
  map("x", "<leader>ai", ":CodeCompanion<cr>", { silent = true, desc = "AI Inline with selection" })

  -- Quick code actions. ":" puts the selection's range in front of the command.
  local function selection_action(lhs, command, desc)
    map("x", lhs, ":" .. command .. "<cr>", { silent = true, desc = desc })
  end

  -- Prompts that ship with CodeCompanion
  selection_action("<leader>ae", "CodeCompanion /explain", "AI Explain")
  selection_action("<leader>af", "CodeCompanion /fix", "AI Fix")

  -- A chat that is sent with the selection attached. The words add, changes, toggle and
  -- refreshcache are subcommands wherever they stand, so a prompt cannot contain them.
  selection_action(
    "<leader>ar",
    "CodeCompanionChat Review this code for bugs, unclear naming and missed edge cases.",
    "AI Review"
  )
  selection_action(
    "<leader>ao",
    "CodeCompanionChat Optimize this code and explain what each optimization gains.",
    "AI Optimize"
  )
  selection_action(
    "<leader>at",
    "CodeCompanionChat Write unit tests for this code, including its edge cases.",
    "AI Tests"
  )
  selection_action(
    "<leader>am",
    "CodeCompanionChat Write comments for this code that explain why it is the way it is.",
    "AI Comments"
  )

  -- Chat management
  map("n", "<leader>an", "<cmd>CodeCompanionChat<cr>", { desc = "AI New Chat" })
  map("n", "<leader>al", "<cmd>CodeCompanionChat Toggle<cr>", { desc = "AI Toggle Chat" })
  map("n", "<leader>as", function()
    local loaded, codecompanion = pcall(require, "codecompanion")
    local chat = loaded and codecompanion.last_chat()
    if chat then
      chat:stop()
    end
  end, { desc = "AI Stop" })

  -- Model switching
  map("n", "<leader>a1", function()
    ai_config.use_small_model()
  end, { desc = "AI Small Model" })
  map("n", "<leader>a2", function()
    ai_config.use_medium_model()
  end, { desc = "AI Medium Model" })
  map("n", "<leader>a3", function()
    ai_config.use_large_model()
  end, { desc = "AI Large Model" })
  map("n", "<leader>a?", function()
    ai_config.list_models()
  end, { desc = "AI List Models" })

  -- macOS: MLX/Ollama switching
  if vim.fn.has("mac") == 1 then
    map("n", "<leader>aM", function()
      ai_config.use_mlx()
    end, { desc = "AI Use MLX" })
    map("n", "<leader>aO", function()
      ai_config.use_ollama()
    end, { desc = "AI Use Ollama" })
    map("n", "<leader>aX", function()
      ai_config.start_mlx_server()
    end, { desc = "AI Start MLX" })
  end
end

-- ============================================================================
-- BUFFER (<leader>b)
-- ============================================================================
map("n", "<leader>bd", function()
  local s = get_snacks()
  if s then
    s.bufdelete()
  end
end, { desc = "Buffer Delete" })

map("n", "<leader>bD", function()
  local s = get_snacks()
  if s then
    s.bufdelete.all()
  end
end, { desc = "Buffer Delete All" })

map("n", "<leader>bO", function()
  local s = get_snacks()
  if s then
    s.bufdelete.other()
  end
end, { desc = "Buffer Delete Others (Snacks)" })

map("n", "<leader>bb", telescope_builtin("buffers"), { desc = "Buffer List" })

-- Buffers by their place in the tab line, counting the ones that do not fit on the screen
for i = 1, 9 do
  map("n", "<leader>b" .. i, function()
    local bufferline = require("bufferline")
    if bufferline.get_elements().elements[i] then
      bufferline.go_to(i, true)
    else -- go_to would take the last buffer
      vim.notify("No buffer " .. i .. " in the tab line", vim.log.levels.WARN)
    end
  end, { desc = "Buffer " .. i .. " in the Tab Line" })
end

-- ============================================================================
-- CODE (<leader>c) - Symbols, LSP, Run
-- ============================================================================
-- Run (sniprun - keymaps defined in plugin spec with retry logic)

-- Make targets
map("n", "<leader>cm", "<cmd>MakePicker<cr>", { desc = "Code Make (pick target)" })
map("n", "<leader>cM", "<cmd>Make<cr>", { desc = "Code Make (default)" })

-- Symbol navigation (Aerial). All keys take a count. In a large file Aerial still reads the
-- symbols in the background when the first jump comes, and drops it: wait for them here.
local function symbol_jump(lhs, action, desc)
  map("n", lhs, function()
    local count = vim.v.count1
    local aerial = require("aerial")
    aerial.sync_load()
    local backends = require("aerial.backends")
    local backend = backends.get(0)
    if not backend then
      backends.log_support_err()
      return
    end
    if aerial.num_symbols(0) == 0 then
      backend.fetch_symbols_sync(0, { timeout = 1000 })
    end
    aerial[action](action == "select" and { index = count } or count)
  end, { desc = desc })
end

symbol_jump("<leader>cn", "next", "Code Next Symbol")
symbol_jump("<leader>cp", "prev", "Code Prev Symbol")
symbol_jump("<leader>cN", "next_up", "Code Next Symbol (up)")
symbol_jump("<leader>cP", "prev_up", "Code Prev Symbol (up)")
symbol_jump("<leader>cg", "select", "Code Go to Symbol")

-- Telescope symbol search
map("n", "<leader>cF", function()
  local ok, telescope = pcall(require, "telescope")
  if ok then
    telescope.extensions.aerial.aerial()
  else
    vim.notify("Telescope aerial extension not available", vim.log.levels.WARN)
  end
end, { desc = "Code Find Symbols (Telescope)" })

-- LSP actions (buffer-local in lsp.lua, but global fallbacks here)
map("n", "<leader>ca", vim.lsp.buf.code_action, { desc = "Code Action" })
map("n", "<leader>rn", vim.lsp.buf.rename, { desc = "Rename Symbol" })
map("n", "<leader>ch", vim.lsp.buf.hover, { desc = "Code Hover" })
map("n", "<leader>cd", vim.lsp.buf.definition, { desc = "Code Definition" })
map("n", "<leader>cD", vim.lsp.buf.declaration, { desc = "Code Declaration" })
map("n", "<leader>ci", vim.lsp.buf.implementation, { desc = "Code Implementation" })
map("n", "<leader>ct", vim.lsp.buf.type_definition, { desc = "Code Type Definition" })

-- ============================================================================
-- EDITOR (<leader>e) - Zen, Toggles
-- ============================================================================
-- Zen mode
map("n", "<leader>ez", function()
  local s = get_snacks()
  if s then
    s.zen()
  end
end, { desc = "Editor Zen Mode" })

map("n", "<leader>eZ", function()
  local s = get_snacks()
  if s then
    s.zen.zoom()
  end
end, { desc = "Editor Zen Zoom" })

-- Toggles
map("n", "<leader>ew", function()
  local s = get_snacks()
  if s then
    s.toggle.option("wrap", { name = "Wrap" }):toggle()
  end
end, { desc = "Editor Toggle Wrap" })

map("n", "<leader>es", function()
  local s = get_snacks()
  if s then
    s.toggle.option("spell", { name = "Spell" }):toggle()
  end
end, { desc = "Editor Toggle Spell" })

map("n", "<leader>en", function()
  local s = get_snacks()
  if s then
    s.toggle.option("number", { name = "Number" }):toggle()
  end
end, { desc = "Editor Toggle Numbers" })

map("n", "<leader>er", function()
  local s = get_snacks()
  if s then
    s.toggle.option("relativenumber", { name = "Relative Number" }):toggle()
  end
end, { desc = "Editor Toggle Relative" })

map("n", "<leader>eh", function()
  local s = get_snacks()
  if s then
    s.toggle.option("hlsearch"):toggle()
  end
end, { desc = "Editor Toggle Highlight" })

map("n", "<leader>ed", function()
  local s = get_snacks()
  if s then
    s.toggle.diagnostics():toggle()
  end
end, { desc = "Editor Toggle Diagnostics" })

map("n", "<leader>ec", function()
  local s = get_snacks()
  if s then
    s.toggle.option("conceallevel", { off = 0, on = 2, name = "Conceal" }):toggle()
  end
end, { desc = "Editor Toggle Conceal" })

-- ============================================================================
-- FIND (<leader>f) - Telescope
-- ============================================================================
-- <C-p> and <leader>ff, fr, fp, fg (Normal mode), fb, fh and fc are in the telescope.nvim spec in
-- ../plugins.lua. Do not map them here as well: lazy.nvim replaces such maps at startup.

-- Files
map(
  "n",
  "<leader>fF",
  telescope_builtin("find_files", { hidden = true }),
  { desc = "Find Files (+hidden)" }
)
map(
  "n",
  "<leader>fd",
  telescope_builtin("find_files", { cwd = vim.fn.stdpath("config") }),
  { desc = "Find Dotfiles" }
)

-- Grep
map(
  "n",
  "<leader>fG",
  telescope_builtin("live_grep", { additional_args = { "--hidden" } }),
  { desc = "Find Grep (+hidden)" }
)
map("n", "<leader>f/", telescope_builtin("grep_string"), { desc = "Find Word" })
map("x", "<leader>fg", function()
  local selection = require("utils").get_visual_selection()
  if #selection ~= 1 then
    -- ripgrep searches line by line, so text with a line break never matches
    vim.notify("Select text within one line to search for it", vim.log.levels.WARN)
    return
  end
  local ok, builtin = pcall(require, "telescope.builtin")
  if ok and builtin.grep_string then
    builtin.grep_string({ search = selection[1] })
  else
    vim.notify("Telescope not available", vim.log.levels.WARN)
  end
end, { desc = "Find Grep Selection" })

-- Navigation
map("n", "<leader>fm", telescope_builtin("marks"), { desc = "Find Marks" })
map("n", "<leader>fj", telescope_builtin("jumplist"), { desc = "Find Jumps" })
map("n", "<leader>f;", telescope_builtin("resume"), { desc = "Find Resume" })
map("n", "<leader>f:", telescope_builtin("command_history"), { desc = "Find Command History" })

-- Help
map("n", "<leader>fk", telescope_builtin("keymaps"), { desc = "Find Keymaps" })

-- Symbols
map("n", "<leader>fs", telescope_builtin("lsp_document_symbols"), { desc = "Find Symbols (doc)" })
map(
  "n",
  "<leader>fS",
  telescope_builtin("lsp_workspace_symbols"),
  { desc = "Find Symbols (workspace)" }
)

-- Insert symbols
map(
  "n",
  "<leader>fie",
  telescope_builtin("symbols", { sources = { "emoji" } }),
  { desc = "Find Insert Emoji" }
)
map(
  "n",
  "<leader>fim",
  telescope_builtin("symbols", { sources = { "math", "latex" } }),
  { desc = "Find Insert Math" }
)
map(
  "n",
  "<leader>fig",
  telescope_builtin("symbols", { sources = { "gitmoji" } }),
  { desc = "Find Insert Gitmoji" }
)

-- ============================================================================
-- GIT (<leader>g)
-- ============================================================================
-- Lazygit
map("n", "<leader>gg", function()
  local s = get_snacks()
  if s then
    s.lazygit()
  end
end, { desc = "Git Lazygit" })

map("n", "<leader>gG", function()
  local s = get_snacks()
  if s then
    s.lazygit({ cwd = vim.fn.expand("%:p:h") })
  end
end, { desc = "Git Lazygit (file dir)" })

-- Browse/Blame
map("n", "<leader>gl", function()
  local s = get_snacks()
  if s then
    s.git.blame_line()
  end
end, { desc = "Git Blame Line (inline)" })

map("n", "<leader>gB", function()
  local s = get_snacks()
  if s then
    s.gitbrowse()
  end
end, { desc = "Git Browse" })

-- Telescope git pickers
map("n", "<leader>gf", telescope_builtin("git_files"), { desc = "Git Files" })
map("n", "<leader>gS", telescope_builtin("git_status"), { desc = "Git Status (Telescope)" })
map("n", "<leader>gc", telescope_builtin("git_commits"), { desc = "Git Commits" })
map("n", "<leader>gC", telescope_builtin("git_bcommits"), { desc = "Git Buffer Commits" })
map("n", "<leader>gD", "<cmd>Gitsigns diffthis<cr>", { desc = "Git Diff (Gitsigns)" })

-- ============================================================================
-- LANGUAGE (<leader>l) - Filetype-specific
-- ============================================================================

-- LaTeX (<leader>ll*)
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "tex", "latex", "plaintex" },
  callback = function()
    local buf_opts = { buffer = true, silent = true }
    map(
      "n",
      "<leader>llc",
      "<cmd>VimtexCompile<cr>",
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX Compile" })
    )
    map(
      "n",
      "<leader>llv",
      "<cmd>VimtexView<cr>",
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX View" })
    )
    map(
      "n",
      "<leader>lls",
      "<cmd>VimtexStop<cr>",
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX Stop" })
    )
    map(
      "n",
      "<leader>llt",
      "<cmd>VimtexTocToggle<cr>",
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX TOC" })
    )
    map(
      "n",
      "<leader>llk",
      "<cmd>VimtexClean<cr>",
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX Clean" })
    )
    map(
      "n",
      "<leader>llK",
      "<cmd>VimtexClean!<cr>",
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX Clean All" })
    )
    map(
      "n",
      "<leader>lli",
      "<cmd>VimtexInfo<cr>",
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX Info" })
    )
    -- Formatting
    map(
      "x",
      "<leader>llb",
      'c\\textbf{<C-r>"}<Esc>',
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX Bold" })
    )
    map(
      "x",
      "<leader>lli",
      'c\\textit{<C-r>"}<Esc>',
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX Italic" })
    )
    map(
      "x",
      "<leader>ll$",
      'c$<C-r>"$<Esc>',
      vim.tbl_extend("force", buf_opts, { desc = "LaTeX Math" })
    )
    -- No ]] or [[ here: VimTeX brings its own section motions.
  end,
})

-- ============================================================================
-- MINUET (<leader>m) - AI Inline Completion
-- ============================================================================
-- Runs a :Minuet subcommand. The plugin defines the command when it loads, which requiring it
-- does; otherwise it waits for Insert mode. Returns false where the plugin is disabled.
local function minuet(subcommand)
  if pcall(require, "minuet") and pcall(vim.cmd, "Minuet " .. subcommand) then
    return true
  end
  vim.notify("Minuet not available", vim.log.levels.WARN)
  return false
end

map("n", "<leader>mo", function()
  if minuet("change_preset ollama") then
    require("plugins.minuet").probe_ollama() -- the server may have been started just now
    vim.notify("Minuet: Ollama", vim.log.levels.INFO)
  end
end, { desc = "Minuet Ollama" })

map("n", "<leader>mc", function()
  if minuet("change_preset claude") then
    vim.notify("Minuet: Claude", vim.log.levels.INFO)
  end
end, { desc = "Minuet Claude" })

map("n", "<leader>mt", function()
  minuet("virtualtext toggle")
end, { desc = "Minuet Toggle VText" })

map("n", "<leader>mb", function()
  minuet("blink toggle")
end, { desc = "Minuet Toggle Blink" })

-- ============================================================================
-- NOTES (<leader>n) - Notifications
-- ============================================================================
map("n", "<leader>nh", function()
  local s = get_snacks()
  if s then
    s.notifier.show_history()
  end
end, { desc = "Notes Notification History" })

map("n", "<leader>nd", function()
  local s = get_snacks()
  if s then
    s.notifier.hide()
  end
end, { desc = "Notes Dismiss Notifications" })

-- Dashboard
map("n", "<leader>nD", function()
  local s = get_snacks()
  if s then
    s.dashboard()
  end
end, { desc = "Notes Dashboard" })

-- ============================================================================
-- OPEN (<leader>o) - Explorer, Terminal
-- ============================================================================
-- Explorer
map("n", "<leader>oe", function()
  local s = get_snacks()
  if s then
    s.explorer()
  end
end, { desc = "Open Explorer" })

map("n", "<leader>oE", function()
  local s = get_snacks()
  if s then
    s.explorer({ cwd = vim.fn.expand("%:p:h") })
  end
end, { desc = "Open Explorer (file dir)" })

map("n", "<leader>of", function()
  local s = get_snacks()
  if s then
    s.explorer({ layout = { preset = "default" } })
  end
end, { desc = "Open Explorer Float" })

-- <leader>oo (Open Oil) removed: oil.nvim isn't installed in plugins.lua.
-- We rely on snacks.nvim explorer (above) and the `-` shortcut below.

-- Symbol outline (Aerial)
map("n", "<leader>oa", "<cmd>AerialToggle<CR>", { desc = "Open Aerial" })
map("n", "<leader>oA", "<cmd>AerialNavToggle<CR>", { desc = "Open Aerial Navigator" })

-- Shortcut: - opens explorer
map("n", "-", function()
  local s = get_snacks()
  if s then
    s.explorer()
  end
end, { desc = "Open Explorer" })

-- Terminal
map("n", "<leader>ot", function()
  local s = get_snacks()
  if s then
    s.terminal()
  end
end, { desc = "Open Terminal" })

-- Snacks tells terminals apart by command, directory, environment and count, not by position.
-- The variable gives each layout a terminal of its own.
local function layout_terminal(position)
  return function()
    local s = get_snacks()
    if s then
      s.terminal(nil, { env = { NVIM_TERM_LAYOUT = position }, win = { position = position } })
    end
  end
end

map("n", "<leader>oT", layout_terminal("float"), { desc = "Open Terminal Float" })
map("n", "<leader>os", layout_terminal("bottom"), { desc = "Open Terminal Split" })
map("n", "<leader>ov", layout_terminal("right"), { desc = "Open Terminal Vsplit" })

-- Language-specific terminals
map("n", "<leader>otp", function()
  local s = get_snacks()
  if s then
    s.terminal("python3")
  end
end, { desc = "Open Terminal Python" })

map("n", "<leader>otn", function()
  local s = get_snacks()
  if s then
    s.terminal("node")
  end
end, { desc = "Open Terminal Node" })

-- ============================================================================
-- SCRATCH (<leader>x) - Scratch buffers with filetype selection
-- ============================================================================

-- Usage tracking for sorting filetypes by frequency
local scratch_usage_file = vim.fn.stdpath("data") .. "/scratch_usage.json"

local function load_scratch_usage()
  local ok, content = pcall(vim.fn.readfile, scratch_usage_file)
  if not ok then
    return {}
  end
  -- An interrupted write leaves a damaged file. Count from zero then.
  local decoded, data = pcall(vim.json.decode, content[1] or "")
  return decoded and type(data) == "table" and data or {}
end

local function save_scratch_usage(usage)
  local json = vim.json.encode(usage)
  vim.fn.writefile({ json }, scratch_usage_file)
end

local function increment_scratch_usage(ft)
  local usage = load_scratch_usage()
  usage[ft] = (usage[ft] or 0) + 1
  save_scratch_usage(usage)
end

-- Common filetypes for scratch buffers
local scratch_filetypes = {
  "markdown",
  "lua",
  "python",
  "javascript",
  "typescript",
  "json",
  "yaml",
  "toml",
  "sh",
  "zsh",
  "go",
  "rust",
  "c",
  "cpp",
  "html",
  "css",
  "sql",
  "text",
  "vim",
}

-- Sort filetypes by usage count (descending)
local function get_sorted_filetypes()
  local usage = load_scratch_usage()
  local sorted = vim.deepcopy(scratch_filetypes)
  table.sort(sorted, function(a, b)
    return (usage[a] or 0) > (usage[b] or 0)
  end)
  return sorted
end

-- Open scratch with filetype picker
local function scratch_with_picker()
  local s = get_snacks()
  if not s then
    return
  end

  local filetypes = get_sorted_filetypes()
  local usage = load_scratch_usage()

  -- Build display items with usage counts
  local display_items = {}
  for _, ft in ipairs(filetypes) do
    local count = usage[ft] or 0
    local display = count > 0 and string.format("%s (%d)", ft, count) or ft
    table.insert(display_items, display)
  end

  vim.ui.select(display_items, {
    prompt = "Scratch Filetype:",
  }, function(choice, idx)
    if choice and idx then
      local ft = filetypes[idx]
      increment_scratch_usage(ft)
      s.scratch({ ft = ft })
    end
  end)
end

-- Toggle scratch (current filetype or markdown)
map("n", "<leader>xS", function()
  local s = get_snacks()
  if s then
    s.scratch()
  end
end, { desc = "Scratch Toggle" })

-- New scratch with filetype picker
map("n", "<leader>xn", scratch_with_picker, { desc = "Scratch New (pick type)" })

-- Select from existing scratches
map("n", "<leader>xs", function()
  local s = get_snacks()
  if s then
    s.scratch.select()
  end
end, { desc = "Scratch Select" })

-- List scratches
map("n", "<leader>xL", function()
  local s = get_snacks()
  if s then
    s.scratch.select()
  end
end, { desc = "Scratch List" })

-- ============================================================================
-- QUICKFIX (<leader>q)
-- ============================================================================
map("n", "<leader>qo", "<cmd>copen<cr>", { desc = "Quickfix Open" })
map("n", "<leader>qc", "<cmd>cclose<cr>", { desc = "Quickfix Close" })
map("n", "<leader>qn", "<cmd>cnext<cr>", { desc = "Quickfix Next" })
map("n", "<leader>qp", "<cmd>cprev<cr>", { desc = "Quickfix Prev" })
map("n", "<leader>ql", "<cmd>lopen<cr>", { desc = "Location Open" })
map("n", "<leader>qL", "<cmd>lclose<cr>", { desc = "Location Close" })
map("n", "<leader>qf", telescope_builtin("quickfix"), { desc = "Quickfix Find" })

-- ============================================================================
-- WINDOW (<leader>w)
-- ============================================================================
map("n", "<leader>w-", "<cmd>split<cr>", { desc = "Window Split Horizontal" })
map("n", "<leader>w|", "<cmd>vsplit<cr>", { desc = "Window Split Vertical" })
map("n", "<leader>wd", "<cmd>close<cr>", { desc = "Window Delete" })
map("n", "<leader>wo", "<cmd>only<cr>", { desc = "Window Only" })
map("n", "<leader>w=", "<C-w>=", { desc = "Window Equal Size" })

-- Tabs
map("n", "<leader>wn", "<cmd>tabnew<cr>", { desc = "Window Tab New" })
map("n", "<leader>wc", "<cmd>tabclose<cr>", { desc = "Window Tab Close" })
map("n", "<leader>wO", "<cmd>tabonly<cr>", { desc = "Window Tab Only" })
map("n", "<leader>wl", "<cmd>tabnext<cr>", { desc = "Window Tab Next" })
map("n", "<leader>wh", "<cmd>tabprev<cr>", { desc = "Window Tab Prev" })
