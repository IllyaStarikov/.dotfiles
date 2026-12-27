-- :checkhealth dotfiles
--
-- Neovim discovers this file automatically: any `lua/<name>/health.lua` on
-- the runtimepath becomes a `:checkhealth <name>` provider. With
-- ~/.config/nvim symlinked at $DOTFILES/src/neovim, this lives at
-- $DOTFILES/src/neovim/lua/dotfiles/health.lua and registers as `dotfiles`.

local M = {}

local function check_module(name)
  return pcall(require, name)
end

local function check_command(cmd)
  return vim.fn.executable(cmd) == 1
end

function M.check()
  local health = vim.health

  -- Core dotfiles modules loaded by init.lua --------------------------------
  health.start("dotfiles: core modules")
  local core = {
    "utils",
    "error-handler",
    "core",
    "ui",
    "keymaps",
    "autocmds",
    "plugins",
    "commands",
    "fixy",
  }
  local missing = 0
  for _, m in ipairs(core) do
    if check_module(m) then
      health.ok(m)
    else
      health.error(m .. " failed to load")
      missing = missing + 1
    end
  end
  if missing == 0 then
    health.info(("all %d core modules loaded"):format(#core))
  end

  -- External binaries the config relies on ----------------------------------
  health.start("dotfiles: external tools")
  -- make builds telescope-fzf-native; tree-sitter and a C compiler build the parsers
  local required = { "git", "rg", "fd", "make", "tree-sitter" }
  -- Homebrew's tree-sitter formula is only the library, so say which package has the command
  local install = {
    ["tree-sitter"] = (vim.fn.has("mac") == 1 and "brew" or "cargo") .. " install tree-sitter-cli",
  }
  for _, bin in ipairs(required) do
    if check_command(bin) then
      health.ok(bin .. " present")
    else
      health.warn(bin .. " not on PATH", install[bin])
    end
  end
  if check_command("cc") or check_command("gcc") or check_command("clang") then
    health.ok("C compiler present")
  else
    health.warn("C compiler not on PATH")
  end

  local fixy = (vim.g.dotfiles or "") .. "/src/scripts/fixy"
  if check_command(fixy) then
    health.ok("formatter present: " .. fixy)
  else
    health.warn("formatter missing or not executable: " .. fixy)
  end

  local optional = { "lazygit", "delta", "bat", "eza" }
  for _, bin in ipairs(optional) do
    if check_command(bin) then
      health.ok(bin .. " present (optional)")
    else
      health.info(bin .. " missing (optional)")
    end
  end

  -- Paths and env-var contracts --------------------------------------------
  health.start("dotfiles: paths")
  if vim.g.dotfiles and vim.fn.isdirectory(vim.g.dotfiles) == 1 then
    health.ok("vim.g.dotfiles = " .. vim.g.dotfiles)
  else
    health.error("vim.g.dotfiles is not a valid directory")
  end

  local ui_ok, ui = pcall(require, "ui")
  if ui_ok then
    local theme = ui.read_theme_file()
    if not theme then
      health.warn("theme state file missing: " .. ui.theme_file, { "Run `theme` in a shell" })
    elseif ui.local_colorscheme_exists(theme) then
      health.ok("theme: " .. theme)
    else
      health.warn("no colorscheme generated for theme " .. theme, { "Run :ReloadTheme" })
    end
  end

  -- Snippets path ----------------------------------------------------------
  local snippet_dir = vim.fn.stdpath("config") .. "/snippets"
  if vim.fn.isdirectory(snippet_dir) == 1 then
    health.ok("custom snippets dir: " .. snippet_dir)
  else
    health.warn("custom snippets dir missing: " .. snippet_dir)
  end

  -- Native debugging -------------------------------------------------------
  if vim.fn.has("mac") == 1 and check_command("DevToolsSecurity") then
    health.start("dotfiles: debugging")
    local status = vim.system({ "DevToolsSecurity", "-status" }, { text = true }):wait(5000)
    local answer = status.stdout or ""
    if answer:find("disabled", 1, true) then
      health.warn(
        "Developer Mode is off: debugging C, C++, Rust or Swift waits for a macOS authorization",
        { "To stop macOS asking: sudo DevToolsSecurity -enable" }
      )
    elseif answer:find("enabled", 1, true) then
      health.ok("Developer Mode is on")
    else
      health.info("Developer Mode: no answer from DevToolsSecurity")
    end
  end

  -- Lazy.nvim state --------------------------------------------------------
  health.start("dotfiles: plugins")
  local lazy_ok, lazy = pcall(require, "lazy")
  if lazy_ok then
    local stats = lazy.stats()
    health.ok(("lazy.nvim loaded %d plugins"):format(stats.loaded or 0))
    if stats.count and stats.loaded and stats.count > stats.loaded then
      health.info(("%d plugins lazy-deferred"):format(stats.count - stats.loaded))
    end
  else
    health.warn("lazy.nvim not loaded yet (run after VeryLazy)")
  end
end

return M
