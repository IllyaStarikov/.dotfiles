--
-- commands.lua
-- Custom commands and utilities for enhanced productivity
--

local api = vim.api
local fn = vim.fn

-- =============================================================================
-- BUFFER UTILITIES
-- =============================================================================

-- Delete the listed buffers for which `wanted` returns true, except those with unsaved changes
-- or a running terminal job. Returns how many it kept.
local function delete_buffers(wanted)
  local kept = 0
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted and wanted(buf) then
      local running = vim.bo[buf].buftype == "terminal"
        and fn.jobwait({ vim.bo[buf].channel }, 0)[1] == -1
      if vim.bo[buf].modified or running then
        kept = kept + 1
      else
        api.nvim_buf_delete(buf, { force = false })
      end
    end
  end
  return kept
end

-- Delete all buffers except current
api.nvim_create_user_command("BufOnly", function()
  local current = api.nvim_get_current_buf()
  local kept = delete_buffers(function(buf)
    return buf ~= current
  end)
  if kept > 0 then
    local message = "BufOnly: kept %d with unsaved changes or a running job"
    vim.notify(message:format(kept), vim.log.levels.WARN)
  end
end, { desc = "Delete all buffers except current and unsaved ones" })

-- Delete all unmodified buffers
api.nvim_create_user_command("BufClean", function()
  delete_buffers(function()
    return true
  end)
end, { desc = "Delete all unmodified buffers" })

-- =============================================================================
-- FILE UTILITIES
-- =============================================================================

-- Copy current file path
api.nvim_create_user_command("CopyPath", function()
  local path = fn.expand("%:p")
  fn.setreg("+", path)
end, { desc = "Copy full file path to clipboard" })

-- Copy relative file path
api.nvim_create_user_command("CopyRelPath", function()
  local path = fn.expand("%")
  fn.setreg("+", path)
end, { desc = "Copy relative file path to clipboard" })

-- Copy file name only
api.nvim_create_user_command("CopyFileName", function()
  local name = fn.expand("%:t")
  fn.setreg("+", name)
end, { desc = "Copy file name to clipboard" })

-- =============================================================================
-- SEARCH UTILITIES
-- =============================================================================

-- Search for word under cursor in project
api.nvim_create_user_command("SearchProject", function()
  local word = fn.expand("<cword>")
  local ok, builtin = pcall(require, "telescope.builtin")
  if ok then
    builtin.grep_string({ search = word })
  else
    vim.notify("Telescope not available", vim.log.levels.WARN)
  end
end, { desc = "Search word under cursor in project" })

-- Search for visual selection in project
api.nvim_create_user_command("SearchSelection", function()
  local selection = require("utils").get_visual_selection()
  if #selection ~= 1 then
    -- ripgrep searches line by line, so text with a line break never matches
    vim.notify("Select text within one line to search for it", vim.log.levels.WARN)
    return
  end
  local ok, builtin = pcall(require, "telescope.builtin")
  if ok then
    builtin.grep_string({ search = selection[1] })
  else
    vim.notify("Telescope not available", vim.log.levels.WARN)
  end
end, { range = true, desc = "Search visual selection in project" })

-- =============================================================================
-- HEALTH CHECK
-- =============================================================================

-- =============================================================================
-- FORMATTING UTILITIES
-- =============================================================================

-- Remove trailing whitespace
api.nvim_create_user_command("RemoveTrailingWhitespace", function()
  local save = fn.winsaveview()
  vim.cmd([[keeppatterns %s/\s\+$//e]])
  fn.winrestview(save)
end, { desc = "Remove trailing whitespace from file" })

-- Convert tabs to spaces
api.nvim_create_user_command("TabsToSpaces", function()
  local save = fn.winsaveview()
  vim.bo.expandtab = true -- makes :retab write spaces, up to the same column as the tab did
  vim.cmd("retab")
  fn.winrestview(save)
end, { desc = "Convert tabs to spaces" })

-- Format JSON
api.nvim_create_user_command("FormatJSON", function()
  local ok, result = pcall(function()
    return vim
      .system({ "python3", "-m", "json.tool", "--no-ensure-ascii" }, {
        stdin = api.nvim_buf_get_lines(0, 0, -1, false),
        text = true,
      })
      :wait()
  end)
  if not ok or result.code ~= 0 then
    local reason = ok and vim.trim(result.stderr) or tostring(result)
    vim.notify("FormatJSON failed: " .. reason, vim.log.levels.ERROR)
    return
  end
  local save = fn.winsaveview()
  local lines = vim.split(result.stdout, "\n", { plain = true, trimempty = true })
  api.nvim_buf_set_lines(0, 0, -1, false, lines)
  fn.winrestview(save)
end, { desc = "Format JSON file" })

-- =============================================================================
-- DIAGNOSTIC UTILITIES
-- =============================================================================

-- Toggle diagnostics
api.nvim_create_user_command("DiagnosticsToggle", function()
  vim.diagnostic.enable(not vim.diagnostic.is_enabled())
end, { desc = "Toggle diagnostics" })

-- =============================================================================
-- DIFF UTILITIES
-- =============================================================================

-- The buffer that :DiffSaved made last, and the window it was compared with
local saved_version = { buf = -1, win = -1 }

-- Diff with saved file
api.nvim_create_user_command("DiffSaved", function()
  if api.nvim_buf_is_valid(saved_version.buf) then
    local repeated = api.nvim_get_current_buf() == saved_version.buf
    if api.nvim_win_is_valid(saved_version.win) then
      api.nvim_win_call(saved_version.win, function()
        vim.cmd("diffoff")
      end)
      if repeated then
        api.nvim_set_current_win(saved_version.win)
      end
    end
    api.nvim_buf_delete(saved_version.buf, { force = true })
  end

  local file = fn.expand("%:p")
  if vim.bo.buftype ~= "" or fn.filereadable(file) == 0 then
    vim.notify("DiffSaved: this buffer has no saved file", vim.log.levels.WARN)
    return
  end
  local filetype = vim.bo.filetype
  saved_version.win = api.nvim_get_current_win()
  vim.cmd("diffthis")
  vim.cmd("vnew | r # | normal! 1Gdd")
  vim.cmd("diffthis")
  vim.bo.filetype = filetype
  vim.bo.buftype = "nofile"
  vim.bo.bufhidden = "wipe"
  vim.bo.buflisted = false
  vim.bo.swapfile = false
  vim.bo.readonly = true
  api.nvim_buf_set_name(0, "Saved version")
  saved_version.buf = api.nvim_get_current_buf()
end, { desc = "Show diff with saved file" })

-- =============================================================================
-- PROFILING UTILITIES
-- =============================================================================

-- Profile startup time
api.nvim_create_user_command("StartupTime", function()
  vim.notify("Use :Lazy profile for accurate startup timing", vim.log.levels.INFO)
end, { desc = "Show startup profiling instructions" })

-- Install the newest version of every outdated Mason package. :MasonUpdate only
-- refreshes the registries; this does the upgrade. Headless (src/setup/update.sh)
-- it blocks until done and exits non-zero if the refresh or an install fails.
api.nvim_create_user_command("MasonUpgradeAll", function()
  local headless = #api.nvim_list_uis() == 0
  local function report(msg)
    if headless then
      io.stdout:write(msg .. "\n") -- vim.notify is swallowed without a UI
    else
      vim.notify(msg)
    end
  end
  local ok, registry = pcall(require, "mason-registry")
  local ok_cmd, mason_cmd = pcall(require, "mason.api.command")
  if not (ok and ok_cmd) then
    vim.notify("mason.nvim is not available", vim.log.levels.WARN)
    return
  end
  local refreshed, refresh_error = registry.refresh()
  if not refreshed then
    -- Without the current registry, every package would look up to date.
    local message = "Mason registry refresh failed: " .. tostring(refresh_error)
    if headless then
      report(message)
      vim.cmd("1cquit")
    end
    vim.notify(message, vim.log.levels.ERROR)
    return
  end
  local outdated = {}
  for _, pkg in ipairs(registry.get_installed_packages()) do
    local has_latest, latest = pcall(pkg.get_latest_version, pkg)
    local installed = pkg:get_installed_version()
    if has_latest and installed ~= latest then
      table.insert(outdated, pkg.name)
      report(("  %s %s -> %s"):format(pkg.name, installed or "?", latest))
    end
  end
  if #outdated == 0 then
    report("Mason packages are up to date")
    return
  end
  table.sort(outdated)
  report("Upgrading " .. #outdated .. " Mason package(s)")
  -- Call the Lua function, not vim.cmd("MasonInstall ..."): inside vim.cmd Mason's
  -- stderr progress lines are raised as errors and abort the headless run.
  mason_cmd.MasonInstall(outdated, { quiet = headless })
end, { desc = "Upgrade all outdated Mason packages" })

-- =============================================================================
-- WORKSPACE UTILITIES
-- =============================================================================

-- Change to project root
api.nvim_create_user_command("ProjectRoot", function()
  local root_patterns = { ".git", "package.json", "Makefile", "go.mod", "Cargo.toml" }
  local root = vim.fs.find(root_patterns, {
    upward = true,
    path = vim.fn.expand("%:p:h"),
  })[1]

  if root then
    local dir = vim.fn.fnamemodify(root, ":h")
    api.nvim_set_current_dir(dir) -- unlike :cd, it leaves % and # alone
    vim.notify("Changed to: " .. dir)
  else
    vim.notify("Project root not found", vim.log.levels.WARN)
  end
end, { desc = "Change to project root directory" })

-- =============================================================================
-- MANUAL FORMATTING
-- =============================================================================

-- Read a buffer's file again, keeping the view of every window that shows it.
local function reload_buffer(bufnr)
  local views = {}
  for _, win in ipairs(fn.win_findbuf(bufnr)) do
    views[win] = api.nvim_win_call(win, fn.winsaveview)
  end
  api.nvim_buf_call(bufnr, function()
    vim.cmd("silent edit!")
  end)
  for win, view in pairs(views) do
    api.nvim_win_call(win, function()
      fn.winrestview(view)
    end)
  end
end

-- Unified format command using external script. The formatter runs asynchronously, so by the
-- time it finishes the user may have typed more or moved to another buffer: only the buffer
-- that was formatted is reloaded, and only if that loses nothing.
api.nvim_create_user_command("Format", function(opts)
  local bufnr = api.nvim_get_current_buf()
  if vim.bo[bufnr].buftype ~= "" or api.nvim_buf_get_name(bufnr) == "" then
    vim.notify("Format: this buffer has no file to format", vim.log.levels.WARN)
    return
  end
  local written, write_error = pcall(vim.cmd, "write")
  if not written then
    vim.notify("Format: not run, " .. tostring(write_error), vim.log.levels.ERROR)
    return
  end

  local format_script = vim.g.dotfiles .. "/src/scripts/fixy"
  local current_file = vim.fn.expand("%:p")
  local cmd = { format_script }

  local args = opts.args
  if args ~= "" then
    if args:find("trailing") then
      table.insert(cmd, "-t")
    end
    if args:find("tabs") then
      table.insert(cmd, "-T")
    end
    if args:find("quotes") then
      table.insert(cmd, "-q")
    end
    if args:find("formatters") then
      table.insert(cmd, "-f")
    end
    if args:find("all") then
      table.insert(cmd, "-a")
    end
  else
    table.insert(cmd, "-a")
  end
  table.insert(cmd, current_file)

  vim.notify("Format: running…", vim.log.levels.INFO)
  vim.system(cmd, { text = true }, function(result)
    vim.schedule(function()
      local loaded = api.nvim_buf_is_loaded(bufnr)
      if result.code ~= 0 then
        if loaded then
          vim.cmd("checktime " .. bufnr) -- it may have rewritten the file before it failed
        end
        local msg = (result.stderr ~= "" and result.stderr)
          or result.stdout
          or "exit code " .. result.code
        vim.notify("Format failed: " .. msg, vim.log.levels.ERROR)
      elseif loaded and vim.bo[bufnr].modified then
        vim.notify("Format: buffer changed while formatting, not reloaded", vim.log.levels.WARN)
      else
        if loaded then
          reload_buffer(bufnr)
        end
        vim.notify("Format: completed successfully", vim.log.levels.INFO)
      end
    end)
  end)
end, {
  nargs = "?",
  desc = "Format buffer with external script: trailing, tabs, quotes, formatters, all (default: all)",
  complete = function()
    return { "all", "trailing", "tabs", "quotes", "formatters" }
  end,
})

-- =============================================================================
-- CLIPBOARD UTILITIES
-- =============================================================================

-- Debug clipboard settings
api.nvim_create_user_command("ClipboardInfo", function()
  print("Clipboard setting: " .. vim.o.clipboard)
  print("Has clipboard: " .. tostring(vim.fn.has("clipboard") == 1))
  print("Has unnamedplus: " .. tostring(vim.fn.has("unnamedplus") == 1))
  print("Clipboard global: " .. tostring(vim.g.clipboard))
  print("Loaded clipboard provider: " .. tostring(vim.g.loaded_clipboard_provider))
end, { desc = "Show clipboard configuration info" })

-- Debug yank performance
api.nvim_create_user_command("YankDebug", function()
  ---@diagnostic disable: undefined-field
  -- Test internal yank
  local uv = vim.uv
  local start = uv.hrtime()
  vim.cmd("normal! yy")
  local internal_time = (uv.hrtime() - start) / 1e6
  ---@diagnostic enable: undefined-field

  print(string.format("Internal yank took: %.2fms", internal_time))
  print("Clipboard: " .. vim.o.clipboard)
  print(
    "Timeout settings: timeout="
      .. tostring(vim.o.timeout)
      .. " timeoutlen="
      .. vim.o.timeoutlen
      .. " ttimeoutlen="
      .. vim.o.ttimeoutlen
  )
end, { desc = "Debug yank performance" })

-- =============================================================================
-- CODE EXECUTION (uses sniprun plugin for inline output)
-- =============================================================================

-- Run a make target
api.nvim_create_user_command("Make", function(opts)
  local target = opts.args ~= "" and opts.args or ""
  vim.cmd("write")
  vim.cmd("botright new")
  vim.cmd("resize 15")
  vim.cmd("terminal make " .. target)
  vim.cmd("startinsert")
end, {
  nargs = "?",
  desc = "Run make target",
  complete = function()
    -- Parse Makefile for targets
    local makefile = vim.fn.getcwd() .. "/Makefile"
    if vim.fn.filereadable(makefile) == 0 then
      return {}
    end
    local targets = {}
    for line in io.lines(makefile) do
      -- Match target definitions (name: or name::), skip variables and comments
      local target = line:match("^([a-zA-Z_][a-zA-Z0-9_-]*)%s*:")
      if target and not line:match("^%s*#") and not line:match(":=") then
        table.insert(targets, target)
      end
    end
    return targets
  end,
})

-- Telescope picker for make targets
api.nvim_create_user_command("MakePicker", function()
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  -- Find Makefile
  local makefile = vim.fn.getcwd() .. "/Makefile"
  if vim.fn.filereadable(makefile) == 0 then
    vim.notify("No Makefile found in current directory", vim.log.levels.WARN)
    return
  end

  -- Parse targets with comments
  local targets = {}
  local prev_comment = nil
  for line in io.lines(makefile) do
    -- Capture comments that might describe the next target
    local comment = line:match("^#%s*(.+)$")
    if comment then
      prev_comment = comment
    else
      local target = line:match("^([a-zA-Z_][a-zA-Z0-9_-]*)%s*:")
      if target and not line:match(":=") then
        table.insert(targets, { target = target, desc = prev_comment or "" })
        prev_comment = nil
      elseif not line:match("^%s*$") then
        prev_comment = nil
      end
    end
  end

  if #targets == 0 then
    vim.notify("No targets found in Makefile", vim.log.levels.WARN)
    return
  end

  pickers
    .new({}, {
      prompt_title = "Make Targets",
      finder = finders.new_table({
        results = targets,
        entry_maker = function(entry)
          local display = entry.desc ~= "" and (entry.target .. " - " .. entry.desc) or entry.target
          return {
            value = entry.target,
            display = display,
            ordinal = entry.target .. " " .. entry.desc,
          }
        end,
      }),
      sorter = conf.generic_sorter({}),
      attach_mappings = function(prompt_bufnr)
        actions.select_default:replace(function()
          actions.close(prompt_bufnr)
          local selection = action_state.get_selected_entry()
          if selection then
            vim.cmd("Make " .. selection.value)
          end
        end)
        return true
      end,
    })
    :find()
end, { desc = "Pick make target with Telescope" })

-- =============================================================================
-- MESSAGES UTILITIES
-- =============================================================================

-- Clear messages
api.nvim_create_user_command("ClearMessages", function()
  vim.cmd("messages clear")
end, { desc = "Clear command messages" })

-- The buffer that :Messages made last; it is gone once no window shows it
local messages_buf = -1

-- Show messages in buffer. Use the `log` filetype rather than `vim` so the
-- :messages dump isn't highlighted as Vimscript (which produced misleading
-- syntax errors on plain output lines).
api.nvim_create_user_command("Messages", function()
  local messages = fn.execute("messages")
  local existing = api.nvim_buf_is_valid(messages_buf)
  if not existing then
    messages_buf = api.nvim_create_buf(false, true)
  end
  api.nvim_buf_set_lines(messages_buf, 0, -1, false, vim.split(messages, "\n"))
  if existing then
    api.nvim_set_current_win(fn.win_findbuf(messages_buf)[1])
    return
  end
  vim.bo[messages_buf].buftype = "nofile"
  vim.bo[messages_buf].bufhidden = "wipe"
  vim.bo[messages_buf].filetype = "log"
  api.nvim_buf_set_name(messages_buf, "Messages")
  api.nvim_set_current_buf(messages_buf)
end, { desc = "Show messages in buffer" })

-- Tabline debugging is now handled by bufferline.nvim plugin
-- Use :BufferLineDebug for buffer line debugging

-- Bufferline refresh command
api.nvim_create_user_command("BufferLineRefresh", function()
  -- Force reload bufferline with current theme colors
  if pcall(require, "bufferline") then
    -- Check if theme is available and force re-setup
    local theme_ok, theme = pcall(require, "tokyonight.colors")
    if theme_ok then
      -- Initialize theme colors (side effect updates global state)
      theme.setup()
      -- Force re-setup
      vim.schedule(function()
        vim.cmd("Lazy reload bufferline.nvim")
      end)
    end
    vim.notify("Bufferline refreshed with current theme")
  else
    vim.notify("Bufferline not loaded", vim.log.levels.WARN)
  end
end, { desc = "Refresh bufferline with current theme colors" })

-- =============================================================================
-- AI MODEL COMMANDS
-- =============================================================================

-- CodeCompanion AI Model Commands
local function setup_ai_commands()
  -- plugins.lua loads CodeCompanion only on a personal machine
  if (vim.g.work_profile or "personal") ~= "personal" then
    return
  end

  local ok, ai_config = pcall(require, "plugins.ai")
  if not ok then
    return
  end

  -- Model size commands
  api.nvim_create_user_command("AISmall", function()
    ai_config.use_small_model()
  end, { desc = "Use small AI model (1-3B)" })

  api.nvim_create_user_command("AIMedium", function()
    ai_config.use_medium_model()
  end, { desc = "Use medium AI model (7B)" })

  api.nvim_create_user_command("AILarge", function()
    ai_config.use_large_model()
  end, { desc = "Use large AI model (32B/70B)" })

  -- List models command
  api.nvim_create_user_command("AIModels", function()
    ai_config.list_models()
  end, { desc = "List available AI models" })

  -- Custom model command with completion
  api.nvim_create_user_command("AIModel", function(opts)
    local model = opts.args
    if model and model ~= "" then
      ai_config.switch_model(model)
    else
      ai_config.list_models()
    end
  end, {
    nargs = "?",
    desc = "Switch to specific AI model",
    complete = function()
      local is_macos = vim.fn.has("mac") == 1
      if is_macos then
        return {
          -- MLX models (American companies)
          "mlx-community/Meta-Llama-3.1-8B-Instruct-4bit",
          "mlx-community/Meta-Llama-3.1-70B-Instruct-4bit",
          "mlx-community/Meta-Llama-3-8B-Instruct-4bit",
          "mlx-community/Phi-3.5-mini-instruct-4bit",
          "mlx-community/Phi-3-mini-4k-instruct-4bit",
          "mlx-community/Phi-3-medium-4k-instruct-4bit",
          "mlx-community/codellama-7b-instruct-4bit",
          "mlx-community/codellama-13b-instruct-4bit",
          "mlx-community/codellama-34b-instruct-4bit",
          "mlx-community/gemma-2b-it-4bit",
          "mlx-community/gemma-7b-it-4bit",
          "mlx-community/Mistral-7B-Instruct-v0.3-4bit",
          -- Ollama models (fallback)
          "llama3.2:latest",
          "llama3.1:70b",
        }
      else
        return {
          -- Ollama models (American companies)
          "llama3.2:latest",
          "llama3.1:8b",
          "llama3.1:70b",
          "llama3:8b",
          "codellama:7b",
          "codellama:34b",
          "codellama:70b",
          "phi3:mini",
          "phi3:medium",
          "phi3.5:latest",
          "gemma2:2b",
          "gemma2:9b",
          "gemma2:27b",
          "mistral:7b",
          "mixtral:8x7b",
          "starcoder2:3b",
        }
      end
    end,
  })

  -- macOS specific commands
  if vim.fn.has("mac") == 1 then
    api.nvim_create_user_command("AIMLX", function()
      ai_config.use_mlx()
    end, { desc = "Switch to MLX adapter (macOS)" })

    api.nvim_create_user_command("AIOllama", function()
      ai_config.use_ollama()
    end, { desc = "Switch to Ollama adapter" })

    api.nvim_create_user_command("AIMLXStart", function()
      ai_config.start_mlx_server()
    end, { desc = "Start MLX server" })
  end

  -- Quick info command
  api.nvim_create_user_command("AIInfo", function()
    local adapter = vim.g.codecompanion_adapter or "unknown"
    local model = vim.g.codecompanion_model or "unknown"
    local is_macos = vim.fn.has("mac") == 1

    local info = {
      "CodeCompanion AI Configuration:",
      "================================",
      "OS: " .. (is_macos and "macOS" or "Linux"),
      "Adapter: " .. adapter,
      "Model: " .. model,
      "",
      "Quick Commands:",
      "  :AISmall    - Use small model (fast)",
      "  :AIMedium   - Use medium model (balanced)",
      "  :AILarge    - Use large model (best quality)",
      "  :AIModels   - List all available models",
      "  :AIModel <name> - Switch to specific model",
    }

    if is_macos then
      table.insert(info, "  :AIMLX      - Use MLX (Apple Silicon optimized)")
      table.insert(info, "  :AIOllama   - Use Ollama")
      table.insert(info, "  :AIMLXStart - Start MLX server")
    end

    table.insert(info, "")
    table.insert(info, "Keybindings:")
    table.insert(info, "  <leader>a1  - Small model")
    table.insert(info, "  <leader>a2  - Medium model")
    table.insert(info, "  <leader>a3  - Large model")
    table.insert(info, "  <leader>a?  - List models")
    table.insert(info, "  <leader>ac  - Open chat")
    table.insert(info, "  <leader>aa  - Actions palette (visual mode)")

    vim.notify(table.concat(info, "\n"), vim.log.levels.INFO)
  end, { desc = "Show AI configuration info" })
end

-- Set up AI commands after plugins are loaded. `once = true` so we don't
-- re-register the same user commands every time VeryLazy fires (which
-- happens whenever the lazy.nvim event runs, not just on first load).
vim.api.nvim_create_autocmd("User", {
  pattern = "VeryLazy",
  once = true,
  callback = setup_ai_commands,
})

-- =============================================================================
-- CONFIG RELOAD
-- =============================================================================

-- Restart Neovim to pick up configuration changes. Sourcing init.lua again cannot do that: it
-- would skip modules that are already loaded, and duplicate their autocommands and timers.
api.nvim_create_user_command("ReloadConfig", function()
  -- Without a UI to attach to it, the new process would be left behind.
  if fn.exists(":restart") ~= 2 or #api.nvim_list_uis() == 0 then
    vim.notify("Quit and start Neovim again to reload the config", vim.log.levels.WARN)
    return
  end
  local ok, err = pcall(vim.cmd, "restart")
  if not ok then
    vim.notify("Restart failed: " .. tostring(err), vim.log.levels.ERROR)
  end
end, { desc = "Restart Neovim to reload its configuration" })

-- Load this module from init.lua with: require('commands')
