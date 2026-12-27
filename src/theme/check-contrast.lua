-- Measures how readable every theme is and reports text that is too faint.
--
-- USAGE (validate-themes.sh does this for all themes):
--   nvim --headless --clean -i NONE -n -l check-contrast.lua \
--     <theme root> <colorscheme dir> <family_variant>...
--
-- The colorschemes are the files that `generate-theme.sh <family> <variant>
-- neovim` writes. Each one is loaded, and the highlight groups are measured as
-- Neovim resolves them. The terminal configs are read from the theme root.
--
-- Prints one line per problem. Exits 0 when there is none and 1 otherwise.
--
-- Contrast is the WCAG ratio, from 1 (same color) to 21 (black on white).

-- { minimum, text group, group whose background it is drawn on }
local GROUPS = {
  { 4.5, "Normal", "Normal" },
  { 3.5, "NormalFloat", "NormalFloat" },
  { 3.5, "Pmenu", "Pmenu" },
  { 4.5, "StatusLine", "StatusLine" },
  { 4.5, "StatusLineTerm", "StatusLineTerm" },
  { 3.5, "WhichKeyDesc", "NormalFloat" },
  -- Code, diagnostics and search
  { 3.0, "Function", "Normal" },
  { 3.0, "Keyword", "Normal" },
  { 3.0, "String", "Normal" },
  { 3.0, "Type", "Normal" },
  { 3.0, "Constant", "Normal" },
  { 3.0, "DiagnosticError", "Normal" },
  { 3.0, "DiagnosticWarn", "Normal" },
  { 3.0, "DiagnosticInfo", "Normal" },
  { 3.0, "DiagnosticHint", "Normal" },
  { 3.0, "diffAdded", "Normal" },
  { 3.0, "diffRemoved", "Normal" },
  { 3.0, "MatchParen", "Normal" },
  { 3.0, "Search", "Search" },
  { 3.0, "CurSearch", "CurSearch" },
  -- Rendered markdown headings, on the band of their level
  { 3.0, "@markup.heading.1.markdown", "RenderMarkdownH1Bg" },
  { 3.0, "@markup.heading.2.markdown", "RenderMarkdownH2Bg" },
  { 3.0, "@markup.heading.3.markdown", "RenderMarkdownH3Bg" },
  { 3.0, "@markup.heading.4.markdown", "RenderMarkdownH4Bg" },
  { 3.0, "@markup.heading.5.markdown", "RenderMarkdownH5Bg" },
  { 3.0, "@markup.heading.6.markdown", "RenderMarkdownH6Bg" },
  -- Secondary text: dimmer than normal text, but meant to be read
  { 3.0, "qfLineNr", "Normal" },
  { 3.0, "TroublePos", "Normal" },
  { 3.0, "TroubleSource", "Normal" },
  { 3.0, "diffLine", "Normal" },
  { 3.0, "helpExample", "Normal" },
  { 3.0, "LspCodeLens", "Normal" },
  { 3.0, "Conceal", "Normal" },
  { 3.0, "SpecialKey", "Normal" },
  { 3.0, "SnacksPickerPathHidden", "Normal" },
  { 3.0, "SnacksPickerPathIgnored", "Normal" },
  { 3.0, "SnacksPickerGitStatusIgnored", "Normal" },
  { 2.5, "GitSignsCurrentLineBlame", "CursorLine" },
  { 2.5, "BlinkCmpLabelDescription", "Pmenu" },
  { 2.5, "BlinkCmpLabelDeprecated", "Pmenu" },
  { 2.5, "WhichKeyValue", "NormalFloat" },
  { 2.5, "LspInlayHint", "LspInlayHint" },
  { 2.5, "StatusLineNC", "StatusLineNC" },
  { 2.5, "WinBarNC", "WinBarNC" },
  -- The selected row of a list, with the letters that matched
  { 3.0, "TelescopeSelection", "TelescopeSelection" },
  { 2.2, "TelescopeMatching", "TelescopeSelection" },
  -- Borders of floats, whose background is often the same as that of the editor
  { 2.2, "FloatBorder", "NormalFloat" },
  { 2.2, "BlinkCmpSignatureHelpBorder", "BlinkCmpSignatureHelp" },
  { 2.2, "DapUIFloatBorder", "NormalFloat" },
  { 2.2, "SnacksPickerBorder", "SnacksPickerNormal" },
  { 2.2, "TelescopeBorder", "TelescopeNormal" },
  { 2.2, "TelescopePromptBorder", "TelescopePromptNormal" },
  -- Line numbers are meant to stay in the background. So are Whitespace, NonText
  -- (it draws the end-of-line mark), WinSeparator, DiagnosticUnnecessary and
  -- EndOfBuffer, which have no minimum.
  { 1.5, "LineNr", "Normal" },
}

-- { minimum, group, group around it }: backgrounds that have to stand out
local BACKGROUNDS = {
  { 1.13, "TelescopeSelection", "TelescopeNormal" },
  -- The other places where the symbol under the cursor is used
  { 1.13, "LspReferenceText", "Normal" },
  { 1.13, "LspReferenceRead", "Normal" },
  { 1.13, "LspReferenceWrite", "Normal" },
}

-- { minimum, option } of tmux, whose value starts with fg=...,bg=...
local TMUX_STYLES = {
  -- Copy mode and the choose-tree list take their selection from mode-style.
  { 2.9, "mode-style" },
  { 2.9, "message-style" },
  { 2.9, "message-command-style" },
  { 2.9, "window-status-current-style" },
  { 3.5, "menu-style" },
  { 2.9, "menu-selected-style" },
  { 2.2, "menu-border-style" },
  { 3.5, "popup-style" },
  { 2.2, "popup-border-style" },
}

-- These light palettes have weak accents of their own. The values are what they
-- reach today: a theme may stay below the minimum, but not get worse.
local EXCEPTIONS = {
  ayu_light = {
    Function = 2.72,
    String = 2.38,
    Type = 2.18,
    Constant = 2.18,
    DiagnosticWarn = 2.18,
    DiagnosticInfo = 2.72,
    DiagnosticHint = 2.18,
    diffAdded = 2.38,
    MatchParen = 2.18,
    Search = 2.18,
    CurSearch = 2.72,
    ["window-status-current-style"] = 2.72,
    ["menu-selected-style"] = 2.72,
  },
  catppuccin_latte = {
    Keyword = 2.34,
    String = 2.96,
    Type = 2.31,
    DiagnosticWarn = 2.31,
    diffAdded = 2.96,
    MatchParen = 2.31,
    Search = 2.31,
  },
  github_light = {
    Type = 2.13,
    DiagnosticWarn = 2.13,
    MatchParen = 2.13,
    Search = 2.13,
  },
  iceberg_light = {
    Type = 2.94,
    DiagnosticWarn = 2.94,
    MatchParen = 2.94,
    Search = 2.94,
  },
  material_lighter = {
    String = 2.19,
    Type = 1.96,
    Constant = 2.57,
    DiagnosticError = 2.99,
    DiagnosticWarn = 1.96,
    DiagnosticHint = 2.57,
    diffAdded = 2.19,
    diffRemoved = 2.99,
    MatchParen = 1.96,
    Search = 1.96,
  },
  nightowl_light = {
    Type = 1.97,
    DiagnosticWarn = 1.97,
    MatchParen = 1.97,
    Search = 1.97,
  },
}

local function luminance(color)
  local value, sum = tonumber(color:sub(2), 16), 0
  for i, weight in ipairs({ 0.2126, 0.7152, 0.0722 }) do
    local v = math.floor(value / 256 ^ (3 - i)) % 256 / 255
    sum = sum + weight * (v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4)
  end
  return sum
end

local function contrast(a, b)
  local la, lb = luminance(a), luminance(b)
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
end

local problems = 0
local function problem(theme, ...)
  problems = problems + 1
  io.stdout:write(theme, ": ", string.format(...), "\n")
end

local function check(theme, name, text, background, minimum)
  if not text or not background then
    problem(theme, "%s has no %s color", name, text and "background" or "text")
    return
  end
  local value = contrast(text, background)
  if value < minimum then
    problem(theme, "%s has contrast %.2f, below %.2f", name, value, minimum)
  end
end

-- The minimum for a theme. The listed values are rounded.
local function minimum_for(theme, name, minimum)
  local reached = (EXCEPTIONS[theme] or {})[name]
  return reached and reached - 0.005 or minimum
end

local function highlight_color(group, key)
  local color = vim.api.nvim_get_hl(0, { name = group, link = false })[key]
  return color and ("#%06x"):format(color)
end

local function check_colorscheme(theme, file)
  if not pcall(dofile, file) or vim.g.colors_name ~= theme then
    problem(theme, "the Neovim colorscheme does not load")
    return
  end
  for _, rule in ipairs(GROUPS) do
    local minimum, text, background = unpack(rule)
    minimum = minimum_for(theme, text, minimum)
    local name = text == background and text or (text .. " on " .. background)
    check(theme, name, highlight_color(text, "fg"), highlight_color(background, "bg"), minimum)
  end
  for _, rule in ipairs(BACKGROUNDS) do
    local minimum, inner, outer = unpack(rule)
    local name = ("background of %s on %s"):format(inner, outer)
    check(theme, name, highlight_color(inner, "bg"), highlight_color(outer, "bg"), minimum)
  end
end

-- Lines of a file that is there; none if it is missing, so that every color
-- read from it is reported.
local function read_lines(path)
  return vim.fn.filereadable(path) == 1 and vim.fn.readfile(path) or {}
end

local function check_terminals(theme, dir)
  local kitty = {}
  for _, line in ipairs(read_lines(dir .. "/kitty.conf")) do
    local key, color = line:match("^(%S+)%s+(#%x+)$")
    if key then
      kitty[key] = color
    end
  end
  local function kitty_pair(name, minimum)
    check(
      theme,
      "kitty " .. name,
      kitty[name .. "_foreground"],
      kitty[name .. "_background"],
      minimum
    )
  end
  kitty_pair("inactive_tab", 3.0)
  kitty_pair("selection", 2.9)
  -- The prompt shows errors in red.
  check(theme, "red on the terminal background", kitty.color1, kitty.background, 2.9)
  -- Many programs print plain text in white, also on a light background.
  check(theme, "white on the terminal background", kitty.color7, kitty.background, 3.0)
  check(theme, "bright white on the terminal background", kitty.color15, kitty.background, 3.0)

  local ok, wezterm = pcall(dofile, dir .. "/wezterm.lua")
  local colors = ok and wezterm.colors or { tab_bar = { inactive_tab = {} } }
  local tab = colors.tab_bar.inactive_tab
  check(theme, "wezterm inactive_tab", tab.fg_color, tab.bg_color, 3.0)
  check(theme, "wezterm selection", colors.selection_fg, colors.selection_bg, 2.9)

  local tmux = {}
  for _, line in ipairs(read_lines(dir .. "/tmux.conf")) do
    local option, fg, bg = line:match('^setw? %-gq? (%S+) "fg=(#%x+),bg=(#%x+)[,"]')
    if option then
      tmux[option] = { fg, bg }
    end
  end
  for _, rule in ipairs(TMUX_STYLES) do
    local minimum, option = unpack(rule)
    local pair = tmux[option] or {}
    check(theme, "tmux " .. option, pair[1], pair[2], minimum_for(theme, option, minimum))
  end
end

local root, colorscheme_dir = arg[1], arg[2]
vim.o.termguicolors = true
for i = 3, #arg do
  local theme = arg[i]
  local family, variant = theme:match("^([^_]+)_(.+)$")
  check_colorscheme(theme, ("%s/%s.lua"):format(colorscheme_dir, theme))
  check_terminals(theme, ("%s/%s/%s"):format(root, family, variant))
end
os.exit(problems == 0 and 0 or 1)
