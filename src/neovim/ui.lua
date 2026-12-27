--------------------------------------------------------------------------------
-- ui.lua - UI configuration (consolidated from ui/*.lua)
--
-- DESCRIPTION:
--   Combined UI settings including appearance and theme management.
--   Merged from separate modules for directory consolidation.
--
-- SECTIONS:
--   1. Appearance - Display settings, fonts, UI elements
--   2. Theme - Dynamic theme system with macOS integration
--
-- FEATURES:
--   - Automatic theme switching based on macOS Dark/Light mode
--   - Support for Tokyo Night theme variants
--   - Intelligent comment color adaptation
--   - JetBrainsMono Nerd Font with ligatures
--------------------------------------------------------------------------------

local M = {}
local opt = vim.opt

-- =============================================================================
-- APPEARANCE SETTINGS
-- =============================================================================

-- Display settings
opt.linebreak = true -- wrap at word boundaries
opt.formatoptions:remove("t") -- Don't auto-wrap text

-- GUI font settings with ligature support
-- Canonical values defined in config/standards.json
if vim.fn.has("gui_running") == 1 or vim.g.neovide then
  opt.guifont = "JetBrainsMono Nerd Font:h18"
  -- Enable ligatures in Neovide
  if vim.g.neovide then
    vim.g.neovide_ligatures = true
  end
end

opt.fileencoding = "utf-8"

-- UI elements
opt.number = true
opt.relativenumber = true
opt.signcolumn = "yes" -- always show to avoid text shifting
opt.cursorline = true
opt.colorcolumn = "" -- Using virt-column.nvim instead
opt.termguicolors = true
opt.pumheight = 10
opt.splitbelow = true
opt.splitright = true
opt.splitkeep = "screen" -- keep screen position on split
opt.equalalways = true -- always keep splits equal size

-- Text display
opt.showbreak = "↪ "
opt.conceallevel = 0 -- show the text as it is in the file
opt.ambiwidth = "single"

-- Whitespace visibility
opt.list = true
opt.listchars = {
  tab = "→ ",
  nbsp = "·",
  trail = "·",
  extends = "›",
  precedes = "‹",
  eol = "¬",
}

-- Cursor behavior (showmatch/matchtime are set in core/search.lua)
-- Exported for reuse in autocmds.lua terminal cursor restoration
M.default_guicursor = "n-v-c:block,i-ci-ve:ver25,r-cr:hor20,o:hor50"
  .. ",a:blinkwait700-blinkoff400-blinkon250"
  .. ",sm:block-blinkwait175-blinkoff150-blinkon175"
opt.guicursor = M.default_guicursor

-- =============================================================================
-- THEME CONFIGURATION
-- =============================================================================

-- Written by src/theme/switch-theme.sh, which looks for its directory the same way
local config_home = vim.env.XDG_CONFIG_HOME
if not config_home or config_home == "" then
  config_home = vim.fn.expand("~/.config")
end
M.theme_file = config_home .. "/theme/current-theme.sh"

--- Read the theme and its variant from the theme file.
--- @return string|nil theme nil when there is no file, or no theme in it
--- @return string|nil variant
function M.read_theme_file()
  local theme, variant
  if vim.fn.filereadable(M.theme_file) == 1 then
    for _, line in ipairs(vim.fn.readfile(M.theme_file)) do
      local k, v = line:match("^export%s+([%w_]+)=['\"]?(.-)['\"]?$")
      if k == "MACOS_THEME" and v ~= "" then
        theme = v
      elseif k == "MACOS_VARIANT" and v ~= "" then
        variant = v
      end
    end
  end
  return theme, variant
end

-- Cache for themes.json configuration
local theme_config_cache = nil

--- Load theme configuration from JSON
--- @return table|nil
local function load_theme_config()
  if theme_config_cache then
    return theme_config_cache
  end

  local config_path = vim.g.dotfiles .. "/config/themes.json"
  if vim.fn.filereadable(config_path) ~= 1 then
    return nil
  end

  local content = vim.fn.readfile(config_path)
  if not content or #content == 0 then
    return nil
  end

  local ok, config = pcall(vim.fn.json_decode, table.concat(content, "\n"))
  if ok and config then
    theme_config_cache = config
    return config
  end

  return nil
end

--- Get theme info from JSON config
--- @param theme_name string Theme name in family_variant format
--- @return table|nil
local function get_theme_info(theme_name)
  local config = load_theme_config()
  if not config then
    return nil
  end

  local family, variant = theme_name:match("^([a-z0-9]+)_(.+)$")
  if not family or not variant then
    return nil
  end

  local family_config = config.families and config.families[family]
  if not family_config or not family_config.variants then
    return nil
  end

  local variant_info = family_config.variants[variant]
  if variant_info then
    return {
      family = family,
      variant = variant,
      mode = variant_info.mode or "dark",
      colorscheme = variant_info.neovim_colorscheme,
    }
  end

  return nil
end

--- Cache directory holding generated colorscheme files (XDG_CACHE_HOME/nvim/colors).
--- Files are produced by src/theme/generate-theme.sh from colors.json + the
--- shared template at src/theme/templates/neovim.lua.
local function colors_cache_dir()
  local cache = vim.env.XDG_CACHE_HOME
  if not cache or cache == "" then
    cache = vim.env.HOME .. "/.cache"
  end
  return cache .. "/nvim/colors"
end

-- Make the cache dir discoverable by `:colorscheme <name>` (Neovim auto-loads
-- `colors/<name>.lua` on any runtimepath entry). Idempotent.
local function ensure_colors_rtp()
  local dir = colors_cache_dir():gsub("/colors$", "")
  vim.fn.mkdir(dir .. "/colors", "p")
  local rtp = vim.o.runtimepath
  if not rtp:find(dir, 1, true) then
    vim.opt.runtimepath:append(dir)
  end
end
ensure_colors_rtp()

--- Check if a local colorscheme exists. An empty file does not count: `:colorscheme` accepts it
--- without an error, and leaves Neovim's default colors.
--- @param name string Colorscheme name (family_variant format)
--- @return boolean
function M.local_colorscheme_exists(name)
  local file = colors_cache_dir() .. "/" .. name .. ".lua"
  return vim.fn.filereadable(file) == 1 and vim.fn.getfsize(file) > 0
end

--- A cached colorscheme is stale when the template or the variant's
--- colors.json is newer than the generated file — without this check a
--- template overhaul silently keeps rendering the old highlights forever.
--- @param name string Colorscheme name (family_variant format)
--- @return boolean
local function local_colorscheme_stale(name)
  local cache_time = vim.fn.getftime(colors_cache_dir() .. "/" .. name .. ".lua")
  if cache_time == -1 then
    return true
  end
  local theme_root = vim.g.dotfiles .. "/src/theme"
  local sources = { theme_root .. "/templates/neovim.lua" }
  local family, variant = name:match("^([^_]+)_(.+)$")
  if family then
    table.insert(sources, theme_root .. "/" .. family .. "/" .. variant .. "/colors.json")
  end
  for _, src in ipairs(sources) do
    if vim.fn.getftime(src) > cache_time then
      return true
    end
  end
  return false
end

--- Ensure a colorscheme exists in the cache, generating it on demand if
--- missing or stale. Returns true if the file is available after this call,
--- which can be the stale one: a warning says why there is no new one.
--- @param name string Colorscheme name (family_variant format)
--- @return boolean
local function ensure_colorscheme(name)
  ensure_colors_rtp()
  if M.local_colorscheme_exists(name) and not local_colorscheme_stale(name) then
    return true
  end
  local family, variant = name:match("^([^_]+)_(.+)$")
  if not family then
    return false
  end
  local theme_root = vim.g.dotfiles .. "/src/theme"
  local script = theme_root .. "/generate-theme.sh"
  if vim.fn.executable(script) == 0 then
    return false
  end
  local output = vim.fn.system({ script, family, variant, "neovim" })
  -- Without colors.json there is no theme of this name, which is for the caller to report.
  local colors = theme_root .. "/" .. family .. "/" .. variant .. "/colors.json"
  if vim.v.shell_error ~= 0 and vim.fn.filereadable(colors) == 1 then
    vim.notify(
      "Could not generate the colorscheme " .. name .. ": " .. vim.trim(output),
      vim.log.levels.WARN
    )
  end
  return M.local_colorscheme_exists(name)
end

-- MACOS_THEME as setup_theme() last read it. The watchers below compare with it, so that an
-- unchanged theme is not applied again: `highlight clear` drops highlights of loaded plugins.
local last_theme = nil

--- Main theme setup function that reads macOS appearance and applies appropriate themes
--- @return nil
function M.setup_theme()
  local theme, variant = M.read_theme_file()
  last_theme = theme

  -- Handle a missing file and the legacy format
  if theme == "light" then
    theme = "tokyonight_day"
    variant = "light"
  elseif theme == nil or theme == "dark" then
    theme = "tokyonight_moon"
    variant = "dark"
  end

  -- Get theme info from JSON config
  local theme_info = get_theme_info(theme)

  -- Set background
  vim.opt.background = (theme_info and theme_info.mode) or variant or "dark"

  -- Apply theme using generated colorscheme files (cached at $XDG_CACHE_HOME/nvim/colors).
  -- Files are generated from colors.json + src/theme/templates/neovim.lua on demand.
  -- Format: family_variant (e.g., catppuccin_mocha, github_dark, tokyonight_storm)
  if ensure_colorscheme(theme) then
    local ok = pcall(vim.cmd, "colorscheme " .. theme)
    if not ok then
      -- Fallback to tokyonight_moon
      pcall(vim.cmd, "colorscheme tokyonight_moon")
    end
  elseif theme_info and theme_info.colorscheme then
    -- Try external plugin colorscheme as fallback
    local ok = pcall(vim.cmd, "colorscheme " .. theme_info.colorscheme)
    if not ok then
      pcall(vim.cmd, "colorscheme tokyonight_moon")
    end
  else
    -- Ultimate fallback
    pcall(vim.cmd, "colorscheme tokyonight_moon")
  end

  -- Apply syntax highlighting optimizations
  vim.schedule(function()
    M.apply_comment_highlights()

    if vim.o.background == "light" then
      vim.cmd("highlight String guifg=#032F62 ctermfg=28")
      vim.cmd("highlight Number guifg=#0451A5 ctermfg=26")
      vim.cmd("highlight Constant guifg=#0451A5 ctermfg=26")
      vim.cmd("highlight PreProc guifg=#AF00DB ctermfg=129")
      vim.cmd("highlight Type guifg=#0451A5 ctermfg=26")
      vim.cmd("highlight Special guifg=#FF6600 ctermfg=202")
    end
  end)
end

--- Apply comment highlight colors based on current background
function M.apply_comment_highlights()
  if vim.o.background == "dark" then
    vim.cmd("highlight Comment guifg=#6272A4 ctermfg=61 cterm=italic gui=italic")
    vim.cmd("highlight CommentDoc guifg=#7289DA ctermfg=68 cterm=italic gui=italic")
  else
    vim.cmd("highlight Comment guifg=#5C6370 ctermfg=59 cterm=italic gui=italic")
    vim.cmd("highlight CommentDoc guifg=#4078C0 ctermfg=32 cterm=italic gui=italic")
  end
end

-- =============================================================================
-- USER COMMANDS
-- =============================================================================

-- Follow theme changes made elsewhere, such as `theme day` in a terminal.
-- `nested` lets ColorScheme fire from here, which plugins need to restore their highlights.
local theme_reload_group = vim.api.nvim_create_augroup("ThemeReload", { clear = true })

local function reload_changed_theme()
  local theme = M.read_theme_file()
  if theme and theme ~= last_theme then
    M.setup_theme()
  end
end

-- For when the watcher below cannot run, as when the directory did not exist at startup
vim.api.nvim_create_autocmd("FocusGained", {
  group = theme_reload_group,
  nested = true,
  callback = reload_changed_theme,
})

-- Also reload on BufWritePost for editing the file directly
vim.api.nvim_create_autocmd("BufWritePost", {
  pattern = M.theme_file,
  callback = M.setup_theme,
  group = theme_reload_group,
  nested = true,
})

-- Watch the directory and not the file: switch-theme.sh replaces the file, and a watcher on the
-- file would stay with the old one. Without a UI there is nothing to keep up to date.
vim.api.nvim_create_autocmd("UIEnter", {
  group = theme_reload_group,
  once = true,
  callback = function()
    local watcher = vim.uv.new_fs_event()
    if not watcher then
      return
    end
    local on_event = vim.schedule_wrap(reload_changed_theme)
    watcher:start(vim.fs.dirname(M.theme_file), {}, function(err, filename)
      if not err and (not filename or filename == vim.fs.basename(M.theme_file)) then
        on_event()
      end
    end)
    vim.api.nvim_create_autocmd("VimLeavePre", {
      group = theme_reload_group,
      callback = function()
        if not watcher:is_closing() then
          watcher:close()
        end
      end,
    })
  end,
})

-- Convenient commands for manual theme management
vim.api.nvim_create_user_command("ReloadTheme", M.setup_theme, {
  desc = "Reload the current theme and adjust colors",
})

vim.api.nvim_create_user_command("FixComments", M.apply_comment_highlights, {
  desc = "Fix comment colors for current background",
})

-- Command to switch themes dynamically
vim.api.nvim_create_user_command("Theme", function(args)
  local theme_name = args.args
  if theme_name == "" then
    vim.notify("Current theme: " .. (vim.g.colors_name or "unknown"), vim.log.levels.INFO)
    return
  end

  local theme_info = get_theme_info(theme_name)
  if theme_info then
    vim.opt.background = theme_info.mode or "dark"
  end

  -- Try local colorscheme first, then fall back to plugin colorscheme
  if ensure_colorscheme(theme_name) then
    local ok = pcall(vim.cmd, "colorscheme " .. theme_name)
    if ok then
      vim.notify("Theme: " .. theme_name, vim.log.levels.INFO)
    else
      vim.notify("Failed to load theme: " .. theme_name, vim.log.levels.ERROR)
    end
  elseif theme_info and theme_info.colorscheme then
    local ok = pcall(vim.cmd, "colorscheme " .. theme_info.colorscheme)
    if ok then
      vim.notify("Theme: " .. theme_name, vim.log.levels.INFO)
    else
      vim.notify("Failed to load theme: " .. theme_name, vim.log.levels.ERROR)
    end
  else
    vim.notify("Unknown theme: " .. theme_name, vim.log.levels.ERROR)
  end
end, {
  nargs = "?",
  complete = function()
    local config = load_theme_config()
    if not config or not config.families then
      return { "tokyonight_moon", "tokyonight_storm", "tokyonight_day", "tokyonight_night" }
    end

    local themes = {}
    for family, family_config in pairs(config.families) do
      if family_config.variants then
        for variant, _ in pairs(family_config.variants) do
          table.insert(themes, family .. "_" .. variant)
        end
      end
    end
    table.sort(themes)
    return themes
  end,
  desc = "Switch to a theme (e.g., :Theme catppuccin_mocha)",
})

-- Command to force Tokyo Night theme reload (backward compatibility)
vim.api.nvim_create_user_command("TokyoNight", function(args)
  local style = args.args ~= "" and args.args or "moon"
  vim.opt.background = style == "day" and "light" or "dark"

  -- Use local colorscheme (tokyonight_moon, tokyonight_storm, etc.)
  local theme_name = "tokyonight_" .. style
  if ensure_colorscheme(theme_name) then
    pcall(vim.cmd, "colorscheme " .. theme_name)
  else
    -- Fall back to plugin if local colorscheme not found
    local ok, tokyonight = pcall(require, "tokyonight")
    if ok then
      tokyonight.setup({
        style = style,
        transparent = false,
        styles = {
          comments = { italic = true },
          keywords = { italic = true },
        },
      })
      vim.g.tokyonight_style = style
      vim.cmd("colorscheme tokyonight-" .. style)
    else
      vim.notify("Tokyo Night colorscheme not found", vim.log.levels.WARN)
    end
  end
end, {
  nargs = "?",
  complete = function()
    return { "night", "moon", "storm", "day" }
  end,
  desc = "Load Tokyo Night theme variant (night, moon, storm, day)",
})

-- =============================================================================
-- INITIALIZATION
-- =============================================================================

-- Note: Theme is loaded lazily after plugins via init.lua
-- Call M.setup_theme() after LazyVimStarted event

return M
