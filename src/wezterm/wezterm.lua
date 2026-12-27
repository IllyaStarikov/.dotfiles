-- WezTerm Configuration - GPU-accelerated terminal emulator
-- Matches Alacritty configuration with WezTerm's advanced features
-- Optimized for Neovim, tmux, and Zsh integration

local wezterm = require("wezterm")
local config = wezterm.config_builder()

-- FONT CONFIGURATION
-- Canonical values defined in config/standards.json

-- Tried in order for a character that JetBrainsMono Nerd Font lacks
local font_fallbacks = {
  "JetBrains Mono", -- Non-Nerd Font version
  "Symbols Nerd Font Mono", -- Extra symbol coverage
  "DejaVu Sans Mono", -- Excellent math symbol coverage
  "STIX Two Math", -- Professional math font
  "Latin Modern Math", -- LaTeX-style math font
  "Noto Sans Math", -- Google's math font
  "Noto Sans Symbols", -- Additional symbols
  "Noto Sans Symbols 2", -- More symbols
  "Apple Symbols", -- macOS system symbols
  "Apple Color Emoji", -- Emoji support
}

-- The font of one text style. A font rule replaces config.font and its fallbacks, so every
-- style gets the whole list.
local function jetbrains_mono(attributes)
  attributes.family = "JetBrainsMono Nerd Font"
  return wezterm.font_with_fallback({ attributes, table.unpack(font_fallbacks) })
end

config.font = jetbrains_mono({ weight = "Regular" })
config.font_size = 18.0 -- Matching Alacritty

-- Without these rules WezTerm picks SemiBold for bold and ExtraLight for dim text.
config.font_rules = {
  { intensity = "Bold", italic = false, font = jetbrains_mono({ weight = "Bold" }) },
  { intensity = "Normal", italic = true, font = jetbrains_mono({ style = "Italic" }) },
  {
    intensity = "Bold",
    italic = true,
    font = jetbrains_mono({ weight = "Bold", style = "Italic" }),
  },
  { intensity = "Half", italic = false, font = jetbrains_mono({ weight = "Light" }) },
  {
    intensity = "Half",
    italic = true,
    font = jetbrains_mono({ weight = "Light", style = "Italic" }),
  },
}

-- JetBrainsMono draws its ligatures with calt. The stylistic sets change letter shapes.
config.harfbuzz_features = {
  "calt=1", -- Ligatures such as -> and !=
  "ss01=1", -- Other shapes for K f k l r u y
  "ss02=1", -- Other shapes for W f l m t w y
  "ss19=1", -- Gaps in the ligatures for == and !=
  "ss20=1", -- Another crossbar for f
}

-- Additional font configuration for better math rendering
config.allow_square_glyphs_to_overflow_width = "Always" -- Better for math symbols
config.custom_block_glyphs = true -- Better box drawing characters
config.unicode_version = 15 -- Use latest Unicode standard
config.warn_about_missing_glyphs = false -- Don't warn about missing math glyphs

-- COLOR SCHEME - Dynamic TokyoNight theme loading with error handling

-- Load the dynamic theme configuration with better error handling
local function load_theme_safe()
  local home = os.getenv("HOME")
  local theme_path = home .. "/.config/wezterm/theme.lua"

  -- Watch theme file for changes (enables live theme switching via `theme` command)
  wezterm.add_to_config_reload_watch_list(theme_path)

  -- Use pcall to safely load the theme
  local theme_ok, theme_result = pcall(function()
    local f = loadfile(theme_path)
    if f then
      return f()
    end
    return nil
  end)

  if theme_ok and theme_result and theme_result.colors then
    return theme_result
  end

  -- Return nil if theme loading fails
  return nil
end

local theme = load_theme_safe()
config.bold_brightens_ansi_colors = true
if theme and theme.colors then
  config.colors = theme.colors
else
  -- Fallback to built-in theme if custom theme fails
  config.color_scheme = "tokyonight_storm"
end

-- WINDOW CONFIGURATION

config.initial_cols = 120
config.initial_rows = 40
config.window_decorations = "RESIZE" -- Clean look like Alacritty
config.window_padding = {
  left = 8,
  right = 8,
  top = 8,
  bottom = 8,
}
config.window_close_confirmation = "NeverPrompt"

-- Disable native fullscreen to prevent hangs
config.native_macos_fullscreen_mode = false

-- SCROLLING & HISTORY

config.scrollback_lines = 50000 -- Default: 3500 (more history)

-- MOUSE CONFIGURATION

config.hide_mouse_cursor_when_typing = true -- Default: false (hide cursor when typing)

-- Simplified mouse bindings to prevent event conflicts
config.mouse_bindings = {
  -- Paste with middle click
  {
    event = { Down = { streak = 1, button = "Middle" } },
    action = wezterm.action.PasteFrom("PrimarySelection"),
  },
  -- CMD+Click to open links (simplified)
  {
    event = { Up = { streak = 1, button = "Left" } },
    mods = "CMD",
    action = wezterm.action.OpenLinkAtMouseCursor,
  },
}

-- CURSOR CONFIGURATION

config.default_cursor_style = "BlinkingBlock"
config.cursor_blink_rate = 700
config.cursor_blink_ease_in = "Constant"
config.cursor_blink_ease_out = "Constant"

-- BELL CONFIGURATION

config.audible_bell = "Disabled"
config.visual_bell = {
  fade_in_function = "EaseIn",
  fade_in_duration_ms = 100,
  fade_out_function = "EaseOut",
  fade_out_duration_ms = 100,
}

-- PERFORMANCE & RENDERING

config.front_end = "WebGpu" -- Best performance on modern hardware
config.webgpu_power_preference = "HighPerformance"
config.max_fps = 120
config.animation_fps = 60

-- TAB BAR CONFIGURATION

config.use_fancy_tab_bar = false
config.hide_tab_bar_if_only_one_tab = true
config.show_tab_index_in_tab_bar = true
config.show_new_tab_button_in_tab_bar = false

-- ENVIRONMENT VARIABLES

config.set_environment_variables = {
  TERM_PROGRAM = "WezTerm",
  TERM = "xterm-256color", -- wezterm terminfo not available on macOS, use xterm-256color
  COLORTERM = "truecolor",
  LANG = "en_US.UTF-8",
  LC_ALL = "en_US.UTF-8",
  LC_CTYPE = "en_US.UTF-8",
}

-- KEY BINDINGS - Matching Alacritty + WezTerm extras

config.keys = {
  -- Core macOS shortcuts
  { key = "n", mods = "CMD", action = wezterm.action.SpawnWindow },
  { key = "q", mods = "CMD", action = wezterm.action.QuitApplication },
  { key = "Enter", mods = "CMD", action = wezterm.action.ToggleFullScreen },

  -- Clipboard
  { key = "c", mods = "CMD", action = wezterm.action.CopyTo("Clipboard") },
  { key = "v", mods = "CMD", action = wezterm.action.PasteFrom("Clipboard") },
  { key = "a", mods = "CMD", action = wezterm.action.SelectTextAtMouseCursor("Line") },

  -- Window management
  { key = "h", mods = "CMD", action = wezterm.action.HideApplication },
  { key = "m", mods = "CMD", action = wezterm.action.Hide },

  -- Font size control
  { key = "+", mods = "CMD", action = wezterm.action.IncreaseFontSize },
  { key = "=", mods = "CMD", action = wezterm.action.IncreaseFontSize },
  { key = "-", mods = "CMD", action = wezterm.action.DecreaseFontSize },
  { key = "0", mods = "CMD", action = wezterm.action.ResetFontSize },

  -- Search
  { key = "f", mods = "CMD", action = wezterm.action.Search({ CaseSensitiveString = "" }) },

  -- Tab management with proper confirmation
  { key = "t", mods = "CMD", action = wezterm.action.SpawnTab("CurrentPaneDomain") },
  { key = "w", mods = "CMD", action = wezterm.action.CloseCurrentTab({ confirm = false }) },
  { key = "[", mods = "CMD", action = wezterm.action.ActivateTabRelative(-1) },
  { key = "]", mods = "CMD", action = wezterm.action.ActivateTabRelative(1) },

  -- Quick tab switching
  { key = "1", mods = "CMD", action = wezterm.action.ActivateTab(0) },
  { key = "2", mods = "CMD", action = wezterm.action.ActivateTab(1) },
  { key = "3", mods = "CMD", action = wezterm.action.ActivateTab(2) },
  { key = "4", mods = "CMD", action = wezterm.action.ActivateTab(3) },
  { key = "5", mods = "CMD", action = wezterm.action.ActivateTab(4) },
  { key = "6", mods = "CMD", action = wezterm.action.ActivateTab(5) },
  { key = "7", mods = "CMD", action = wezterm.action.ActivateTab(6) },
  { key = "8", mods = "CMD", action = wezterm.action.ActivateTab(7) },
  { key = "9", mods = "CMD", action = wezterm.action.ActivateTab(-1) },

  -- Pane management (WezTerm splits)
  {
    key = "d",
    mods = "CMD",
    action = wezterm.action.SplitHorizontal({ domain = "CurrentPaneDomain" }),
  },
  {
    key = "d",
    mods = "CMD|SHIFT",
    action = wezterm.action.SplitVertical({ domain = "CurrentPaneDomain" }),
  },
  { key = "x", mods = "CMD", action = wezterm.action.CloseCurrentPane({ confirm = false }) },

  -- Pane navigation (vim-style)
  { key = "h", mods = "CMD|ALT", action = wezterm.action.ActivatePaneDirection("Left") },
  { key = "l", mods = "CMD|ALT", action = wezterm.action.ActivatePaneDirection("Right") },
  { key = "k", mods = "CMD|ALT", action = wezterm.action.ActivatePaneDirection("Up") },
  { key = "j", mods = "CMD|ALT", action = wezterm.action.ActivatePaneDirection("Down") },

  -- Pane resizing
  { key = "H", mods = "CMD|SHIFT", action = wezterm.action.AdjustPaneSize({ "Left", 5 }) },
  { key = "L", mods = "CMD|SHIFT", action = wezterm.action.AdjustPaneSize({ "Right", 5 }) },
  { key = "K", mods = "CMD|SHIFT", action = wezterm.action.AdjustPaneSize({ "Up", 5 }) },
  { key = "J", mods = "CMD|SHIFT", action = wezterm.action.AdjustPaneSize({ "Down", 5 }) },

  -- Clear terminal (Cmd+K like Alacritty)
  { key = "k", mods = "CMD", action = wezterm.action.SendString("\x0c") },

  -- tmux integration (pass through for tmux windows). macOS reports these keys as } and {,
  -- which WezTerm binds to its own tabs, with and without SHIFT.
  { key = "]", mods = "CMD|SHIFT", action = wezterm.action.SendString("\x01n") }, -- Ctrl-A n
  { key = "}", mods = "CMD|SHIFT", action = wezterm.action.SendString("\x01n") },
  { key = "}", mods = "CMD", action = wezterm.action.SendString("\x01n") },
  { key = "[", mods = "CMD|SHIFT", action = wezterm.action.SendString("\x01p") }, -- Ctrl-A p
  { key = "{", mods = "CMD|SHIFT", action = wezterm.action.SendString("\x01p") },
  { key = "{", mods = "CMD", action = wezterm.action.SendString("\x01p") },

  -- Copy mode (better than tmux)
  { key = "Space", mods = "CTRL|SHIFT", action = wezterm.action.ActivateCopyMode },

  -- Command palette
  { key = "p", mods = "CMD|SHIFT", action = wezterm.action.ActivateCommandPalette },

  -- Shift+Enter sends Escape+Enter (for tmux/vim)
  { key = "Enter", mods = "SHIFT", action = wezterm.action.SendString("\x1b\r") },

  -- Quick Select (pattern-based text selection for git hashes, IPs, paths)
  { key = "s", mods = "CMD|SHIFT", action = wezterm.action.QuickSelect },

  -- Tab Navigator (visual tab list)
  { key = "e", mods = "CMD", action = wezterm.action.ShowTabNavigator },

  -- Char Select (unicode/emoji picker)
  { key = ".", mods = "CMD|SHIFT", action = wezterm.action.CharSelect({ copy_on_select = true }) },

  -- Debug Overlay (performance monitoring)
  { key = "l", mods = "CTRL|SHIFT", action = wezterm.action.ShowDebugOverlay },
}

-- HYPERLINK RULES

config.hyperlink_rules = wezterm.default_hyperlink_rules()

-- SELECTION

config.selection_word_boundary = " \t\n{}[]()\"'`,;:"

-- Quick Select patterns for pattern-based text selection (Cmd+Shift+S)
config.quick_select_patterns = {
  "[a-f0-9]{7,40}", -- Git SHA hashes (7-40 chars)
  "\\b(?:[0-9]{1,3}\\.){3}[0-9]{1,3}\\b", -- IPv4 addresses
  "(?:/[\\w.-]+)+", -- Unix file paths
}

-- MISC SETTINGS

config.check_for_updates = false -- Managed by Homebrew
config.send_composed_key_when_right_alt_is_pressed = false

return config
