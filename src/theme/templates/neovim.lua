-- {{THEME_NAME}} colorscheme for Neovim
-- Generated from colors.json - do not edit directly

local M = {}

-- Color palette
M.colors = {
  bg = "{{bg}}",
  fg = "{{fg}}",
  accent = "{{accent}}",
  border = "{{border}}",
  surface = "{{surface}}",
  muted = "{{muted}}",
  cursor = "{{cursor}}",
  selection = "{{selection_bg}}",
  -- ANSI colors
  black = "{{black}}",
  red = "{{red}}",
  green = "{{green}}",
  yellow = "{{yellow}}",
  blue = "{{blue}}",
  magenta = "{{magenta}}",
  cyan = "{{cyan}}",
  white = "{{white}}",
  -- Bright ANSI
  bright_black = "{{bright_black}}",
  bright_red = "{{bright_red}}",
  bright_green = "{{bright_green}}",
  bright_yellow = "{{bright_yellow}}",
  bright_blue = "{{bright_blue}}",
  bright_magenta = "{{bright_magenta}}",
  bright_cyan = "{{bright_cyan}}",
  bright_white = "{{bright_white}}",
}

-- Blend fg over bg at the given alpha (0..1); both colors are "#rrggbb".
-- Used for backgrounds that carry a color under normal text, such as diff lines
-- and markdown heading bands: they stay readable in light and dark variants.
local function blend(fg, bg, alpha)
  local f = tonumber(fg:sub(2), 16)
  local b = tonumber(bg:sub(2), 16)
  local out = {}
  for i, shift in ipairs({ 16, 8, 0 }) do
    local cf = math.floor(f / 2 ^ shift) % 256
    local cb = math.floor(b / 2 ^ shift) % 256
    out[i] = math.floor(cf * alpha + cb * (1 - alpha) + 0.5)
  end
  return string.format("#%02x%02x%02x", out[1], out[2], out[3])
end

-- WCAG contrast ratio of two colors: 1 (same) to 21 (black on white).
local function contrast(a, b)
  local function luminance(color)
    local value, sum = tonumber(color:sub(2), 16), 0
    for i, weight in ipairs({ 0.2126, 0.7152, 0.0722 }) do
      local v = math.floor(value / 256 ^ (3 - i)) % 256 / 255
      sum = sum + weight * (v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4)
    end
    return sum
  end
  local la, lb = luminance(a), luminance(b)
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
end

-- The muted color for text that is meant to be read, such as completion details.
-- In many palettes c.muted is too close to the background for that, so it moves
-- toward c.fg in small steps until it can be read on c.bg and on c.surface.
local function readable_muted(c)
  for step = 0, 20 do
    local color = blend(c.fg, c.muted, step / 20)
    if contrast(color, c.bg) >= 3 and contrast(color, c.surface) >= 2.5 then
      return color
    end
  end
  return c.fg
end

-- The text of the statusline, on c.surface. A few palettes have a c.fg that is too close to
-- that, so it moves toward black or white in small steps until it can be read.
local function statusline_text(c)
  local against_black = contrast("#000000", c.surface)
  local strongest = against_black > contrast("#ffffff", c.surface) and "#000000" or "#ffffff"
  for step = 0, 20 do
    local color = blend(strongest, c.fg, step / 20)
    if contrast(color, c.surface) >= 4.5 then
      return color
    end
  end
  return strongest
end

-- The background of the selected row in a list. c.surface marks it well enough where it
-- differs from c.bg. In some palettes, such as tokyonight_storm, the two are nearly the same.
local function selected_row(c)
  return contrast(c.surface, c.bg) >= 1.15 and c.surface or c.selection
end

-- One level of rendered markdown headings: a band tinted with the accent of the
-- level, and text in that accent unless it is too weak to be read on the band.
local function heading(c, accent)
  local band = blend(accent, c.bg, 0.12)
  local text = contrast(accent, band) >= 3 and accent or c.fg
  return { bg = band }, { fg = text, bold = true }
end

function M.setup()
  local c = M.colors
  local subtle = readable_muted(c)
  local bar_text = statusline_text(c)
  local h1_band, h1_text = heading(c, c.red)
  local h2_band, h2_text = heading(c, c.magenta)
  local h3_band, h3_text = heading(c, c.cyan)
  local h4_band, h4_text = heading(c, c.green)
  local h5_band, h5_text = heading(c, c.yellow)
  local h6_band, h6_text = heading(c, c.blue)

  -- Reset all highlights
  vim.cmd("hi clear")
  if vim.fn.exists("syntax_on") == 1 then
    vim.cmd("syntax reset")
  end

  -- `:colorscheme` alone does not set the background, and everything that is not colored
  -- here depends on it. This has to come before colors_name: with that set, a change of the
  -- background loads the colorscheme again.
  if vim.o.background ~= "{{mode}}" then
    vim.o.background = "{{mode}}"
  end
  vim.g.colors_name = "{{COLORSCHEME_NAME}}"

  -- Editor highlights
  local highlights = {
    -- UI
    Normal = { fg = c.fg, bg = c.bg },
    NormalNC = { fg = c.fg, bg = c.bg },
    NormalFloat = { fg = c.fg, bg = c.surface },
    -- c.border is for lines between things on the same background. Around a float it
    -- would not be visible.
    FloatBorder = { fg = c.blue, bg = c.surface },
    FloatTitle = { fg = c.accent, bg = c.surface },
    Cursor = { fg = c.bg, bg = c.cursor },
    lCursor = { fg = c.bg, bg = c.cursor },
    CursorIM = { fg = c.bg, bg = c.cursor },
    CursorLine = { bg = c.surface },
    CursorColumn = { bg = c.surface },
    ColorColumn = { bg = c.surface },
    LineNr = { fg = c.muted },
    LineNrAbove = { fg = c.muted },
    LineNrBelow = { fg = c.muted },
    CursorLineNr = { fg = c.accent, bold = true },
    SignColumn = { fg = c.muted, bg = c.bg },
    VertSplit = { fg = c.border },
    WinSeparator = { fg = c.border, bold = true },
    Folded = { fg = c.blue, bg = c.surface },
    FoldColumn = { fg = c.muted, bg = c.bg },
    NonText = { fg = c.muted },
    SpecialKey = { fg = subtle },
    Whitespace = { fg = c.muted },
    EndOfBuffer = { fg = c.bg },
    Conceal = { fg = subtle },
    Directory = { fg = c.blue },
    Title = { fg = c.blue, bold = true },
    Bold = { bold = true },
    Italic = { italic = true },

    -- Popup menu
    Pmenu = { fg = c.fg, bg = c.surface },
    PmenuSel = { bg = c.selection },
    PmenuMatch = { fg = c.accent, bg = c.surface },
    PmenuMatchSel = { fg = c.accent, bg = c.selection },
    PmenuSbar = { bg = c.surface },
    PmenuThumb = { bg = c.muted },
    WildMenu = { bg = c.selection },

    -- Search
    Search = { fg = c.bg, bg = c.yellow },
    IncSearch = { fg = c.bg, bg = c.accent },
    CurSearch = { fg = c.bg, bg = c.accent },
    Substitute = { fg = c.bg, bg = c.red },
    MatchParen = { fg = c.yellow, bold = true },

    -- Visual
    Visual = { bg = c.selection },
    VisualNOS = { bg = c.selection },

    -- Messages
    ModeMsg = { fg = c.fg, bold = true },
    MsgArea = { fg = c.fg },
    MoreMsg = { fg = c.blue },
    Question = { fg = c.blue },
    WarningMsg = { fg = c.yellow },
    ErrorMsg = { fg = c.red },
    OkMsg = { fg = c.green },

    -- Quickfix
    QuickFixLine = { bg = c.selection, bold = true },
    qfFileName = { fg = c.blue },
    qfLineNr = { fg = subtle },

    -- Status/Tab line
    StatusLine = { fg = bar_text, bg = c.surface },
    StatusLineNC = { fg = subtle, bg = c.surface },
    StatusLineTerm = { fg = bar_text, bg = c.surface },
    StatusLineTermNC = { fg = subtle, bg = c.surface },
    TabLine = { fg = c.fg, bg = c.surface },
    TabLineFill = { bg = c.surface },
    TabLineSel = { fg = c.accent, bg = c.bg, bold = true },
    WinBar = { fg = c.fg, bg = c.surface },
    WinBarNC = { fg = subtle, bg = c.surface },

    -- Diff
    DiffAdd = { bg = blend(c.green, c.bg, 0.20) },
    DiffChange = { bg = blend(c.blue, c.bg, 0.12) },
    DiffDelete = { bg = blend(c.red, c.bg, 0.20) },
    DiffText = { bg = blend(c.blue, c.bg, 0.35) },
    Added = { fg = c.green },
    Removed = { fg = c.red },
    Changed = { fg = c.yellow },
    diffAdded = { fg = c.green },
    diffRemoved = { fg = c.red },
    diffChanged = { fg = c.yellow },
    diffOldFile = { fg = c.yellow },
    diffNewFile = { fg = c.green },
    diffFile = { fg = c.blue },
    diffLine = { fg = subtle },
    diffIndexLine = { fg = c.magenta },

    -- Spell
    SpellBad = { undercurl = true, sp = c.red },
    SpellCap = { undercurl = true, sp = c.yellow },
    SpellLocal = { undercurl = true, sp = c.cyan },
    SpellRare = { undercurl = true, sp = c.magenta },

    -- Diagnostics
    DiagnosticError = { fg = c.red },
    DiagnosticWarn = { fg = c.yellow },
    DiagnosticInfo = { fg = c.blue },
    DiagnosticHint = { fg = c.cyan },
    DiagnosticOk = { fg = c.green },
    DiagnosticUnnecessary = { fg = c.muted },
    DiagnosticVirtualTextError = { fg = c.red, bg = c.surface },
    DiagnosticVirtualTextWarn = { fg = c.yellow, bg = c.surface },
    DiagnosticVirtualTextInfo = { fg = c.blue, bg = c.surface },
    DiagnosticVirtualTextHint = { fg = c.cyan, bg = c.surface },
    DiagnosticUnderlineError = { undercurl = true, sp = c.red },
    DiagnosticUnderlineWarn = { undercurl = true, sp = c.yellow },
    DiagnosticUnderlineInfo = { undercurl = true, sp = c.blue },
    DiagnosticUnderlineHint = { undercurl = true, sp = c.cyan },

    -- Health
    healthError = { fg = c.red },
    healthSuccess = { fg = c.green },
    healthWarning = { fg = c.yellow },

    -- Help
    helpCommand = { fg = c.blue, bg = c.surface },
    helpExample = { fg = subtle },
    helpBacktick = { fg = c.cyan },

    -- HTML headers
    htmlH1 = { fg = c.magenta, bold = true },
    htmlH2 = { fg = c.blue, bold = true },

    -- Debug
    debugBreakpoint = { fg = c.blue, bg = c.surface },
    debugPC = { bg = c.surface },

    -- Syntax
    Comment = { fg = c.muted, italic = true },
    Constant = { fg = c.cyan },
    String = { fg = c.green },
    Character = { fg = c.green },
    Number = { fg = c.yellow },
    Boolean = { fg = c.yellow },
    Float = { fg = c.yellow },
    Identifier = { fg = c.fg },
    Function = { fg = c.blue },
    Statement = { fg = c.magenta },
    Conditional = { fg = c.magenta },
    Repeat = { fg = c.magenta },
    Label = { fg = c.magenta },
    Operator = { fg = c.cyan },
    Keyword = { fg = c.magenta },
    Exception = { fg = c.magenta },
    PreProc = { fg = c.cyan },
    Include = { fg = c.magenta },
    Define = { fg = c.magenta },
    Macro = { fg = c.cyan },
    PreCondit = { fg = c.cyan },
    Type = { fg = c.yellow },
    StorageClass = { fg = c.yellow },
    Structure = { fg = c.yellow },
    Typedef = { fg = c.yellow },
    Special = { fg = c.cyan },
    SpecialChar = { fg = c.cyan },
    Tag = { fg = c.red },
    Delimiter = { fg = c.fg },
    SpecialComment = { fg = c.muted, italic = true },
    Debug = { fg = c.red },
    Underlined = { underline = true },
    Ignore = { fg = c.muted },
    Error = { fg = c.red },
    Todo = { fg = c.bg, bg = c.yellow, bold = true },

    -- Treesitter
    ["@annotation"] = { link = "PreProc" },
    ["@attribute"] = { link = "PreProc" },
    ["@boolean"] = { link = "Boolean" },
    ["@character"] = { link = "Character" },
    ["@character.printf"] = { link = "SpecialChar" },
    ["@character.special"] = { link = "SpecialChar" },
    ["@comment"] = { link = "Comment" },
    ["@comment.error"] = { fg = c.red },
    ["@comment.hint"] = { fg = c.cyan },
    ["@comment.info"] = { fg = c.blue },
    ["@comment.note"] = { fg = c.cyan },
    ["@comment.todo"] = { fg = c.yellow },
    ["@comment.warning"] = { fg = c.yellow },
    ["@constant"] = { link = "Constant" },
    ["@constant.builtin"] = { link = "Special" },
    ["@constant.macro"] = { link = "Define" },
    ["@constructor"] = { fg = c.magenta },
    ["@constructor.tsx"] = { fg = c.blue },
    ["@diff.delta"] = { link = "Changed" },
    ["@diff.minus"] = { link = "Removed" },
    ["@diff.plus"] = { link = "Added" },
    ["@function"] = { link = "Function" },
    ["@function.builtin"] = { link = "Special" },
    ["@function.call"] = { link = "@function" },
    ["@function.macro"] = { link = "Macro" },
    ["@function.method"] = { link = "Function" },
    ["@function.method.call"] = { link = "@function.method" },
    ["@keyword"] = { fg = c.magenta },
    ["@keyword.conditional"] = { link = "Conditional" },
    ["@keyword.coroutine"] = { link = "@keyword" },
    ["@keyword.debug"] = { link = "Debug" },
    ["@keyword.directive"] = { link = "PreProc" },
    ["@keyword.directive.define"] = { link = "Define" },
    ["@keyword.exception"] = { link = "Exception" },
    ["@keyword.function"] = { fg = c.magenta },
    ["@keyword.import"] = { link = "Include" },
    ["@keyword.operator"] = { link = "@operator" },
    ["@keyword.repeat"] = { link = "Repeat" },
    ["@keyword.return"] = { link = "@keyword" },
    ["@keyword.storage"] = { link = "StorageClass" },
    ["@label"] = { fg = c.blue },
    ["@markup"] = {},
    ["@markup.emphasis"] = { italic = true },
    ["@markup.environment"] = { link = "Macro" },
    ["@markup.environment.name"] = { link = "Type" },
    ["@markup.heading"] = { link = "Title" },
    ["@markup.heading.1.markdown"] = h1_text,
    ["@markup.heading.2.markdown"] = h2_text,
    ["@markup.heading.3.markdown"] = h3_text,
    ["@markup.heading.4.markdown"] = h4_text,
    ["@markup.heading.5.markdown"] = h5_text,
    ["@markup.heading.6.markdown"] = h6_text,
    ["@markup.italic"] = { italic = true },
    ["@markup.link"] = { fg = c.cyan },
    ["@markup.link.label"] = { link = "SpecialChar" },
    ["@markup.link.label.symbol"] = { link = "Identifier" },
    ["@markup.link.url"] = { link = "Underlined" },
    ["@markup.list"] = { fg = c.blue },
    ["@markup.list.checked"] = { fg = c.green },
    ["@markup.list.markdown"] = { fg = c.yellow, bold = true },
    ["@markup.list.unchecked"] = { fg = c.blue },
    ["@markup.math"] = { link = "Special" },
    ["@markup.raw"] = { link = "String" },
    ["@markup.raw.markdown_inline"] = { fg = c.blue, bg = c.surface },
    ["@markup.strikethrough"] = { strikethrough = true },
    ["@markup.strong"] = { bold = true },
    ["@markup.underline"] = { underline = true },
    ["@module"] = { link = "Include" },
    ["@module.builtin"] = { fg = c.red },
    ["@namespace.builtin"] = { link = "@variable.builtin" },
    ["@none"] = {},
    ["@number"] = { link = "Number" },
    ["@number.float"] = { link = "Float" },
    ["@operator"] = { fg = c.cyan },
    ["@property"] = { fg = c.green },
    ["@punctuation.bracket"] = { fg = c.fg },
    ["@punctuation.delimiter"] = { fg = c.cyan },
    ["@punctuation.special"] = { fg = c.cyan },
    ["@punctuation.special.markdown"] = { fg = c.yellow },
    ["@string"] = { link = "String" },
    ["@string.documentation"] = { fg = c.yellow },
    ["@string.escape"] = { fg = c.magenta },
    ["@string.regexp"] = { fg = c.blue },
    ["@string.special"] = { fg = c.cyan },
    ["@tag"] = { link = "Label" },
    ["@tag.attribute"] = { link = "@property" },
    ["@tag.delimiter"] = { link = "Delimiter" },
    ["@tag.delimiter.tsx"] = { fg = c.blue },
    ["@tag.tsx"] = { fg = c.red },
    ["@tag.javascript"] = { fg = c.red },
    ["@type"] = { link = "Type" },
    ["@type.builtin"] = { fg = c.cyan },
    ["@type.definition"] = { link = "Typedef" },
    ["@type.qualifier"] = { link = "@keyword" },
    ["@variable"] = { fg = c.fg },
    ["@variable.builtin"] = { fg = c.red },
    ["@variable.member"] = { fg = c.green },
    ["@variable.parameter"] = { fg = c.yellow },
    ["@variable.parameter.builtin"] = { fg = c.yellow },
    -- Legacy treesitter captures
    ["@parameter"] = { fg = c.yellow },
    ["@method"] = { link = "Function" },
    ["@field"] = { fg = c.green },
    ["@namespace"] = { link = "@module" },
    ["@include"] = { link = "Include" },
    ["@preproc"] = { link = "PreProc" },
    ["@debug"] = { link = "Debug" },
    ["@conditional"] = { link = "Conditional" },
    ["@repeat"] = { link = "Repeat" },
    ["@exception"] = { link = "Exception" },
    ["@float"] = { link = "Float" },
    -- Legacy @text.* captures (for older treesitter configs)
    ["@text"] = { fg = c.fg },
    ["@text.strong"] = { bold = true },
    ["@text.emphasis"] = { italic = true },
    ["@text.underline"] = { underline = true },
    ["@text.title"] = { link = "Title" },
    ["@text.literal"] = { fg = c.green },
    ["@text.uri"] = { fg = c.blue, underline = true },
    ["@text.diff.add"] = { link = "Added" },
    ["@text.diff.delete"] = { link = "Removed" },
    -- Additional treesitter captures
    ["@symbol"] = { fg = c.magenta },
    ["@parameter.reference"] = { fg = c.yellow },
    ["@string.special.url"] = { fg = c.blue, underline = true },

    -- LSP
    -- c.surface would not show on the cursor line, and hardly at all in some palettes.
    LspReferenceText = { bg = c.selection },
    LspReferenceRead = { bg = c.selection },
    LspReferenceWrite = { bg = c.selection, underline = true },
    LspSignatureActiveParameter = { fg = c.accent },
    LspCodeLens = { fg = subtle },
    LspInlayHint = { fg = subtle, bg = c.surface },

    -- Git signs
    GitSignsAdd = { fg = c.green },
    GitSignsChange = { fg = c.yellow },
    GitSignsDelete = { fg = c.red },

    -- Telescope
    TelescopeNormal = { fg = c.fg, bg = c.bg },
    TelescopeBorder = { fg = c.blue },
    TelescopePromptNormal = { fg = c.fg, bg = c.surface },
    TelescopePromptBorder = { fg = c.blue, bg = c.surface },
    TelescopePromptTitle = { fg = c.bg, bg = c.accent },
    TelescopePreviewTitle = { fg = c.bg, bg = c.green },
    TelescopeResultsTitle = { fg = c.bg, bg = c.blue },
    TelescopeSelection = { fg = c.fg, bg = selected_row(c) },
    TelescopeMatching = { fg = c.accent, bold = true },

    -- Which-key
    WhichKey = { fg = c.accent },
    WhichKeyGroup = { fg = c.blue },
    WhichKeyDesc = { fg = c.fg },
    WhichKeySeparator = { fg = c.muted },
    WhichKeyFloat = { bg = c.surface },
    WhichKeyNormal = { fg = c.fg, bg = c.surface },
    WhichKeyValue = { fg = subtle },

    -- Bufferline (clean, minimal style - use fg for readability)
    BufferLineFill = { bg = c.surface },
    BufferLineBackground = { fg = c.fg, bg = c.surface },
    BufferLineBuffer = { fg = c.fg, bg = c.surface },
    BufferLineBufferSelected = { fg = c.accent, bg = c.bg, bold = true },
    BufferLineBufferVisible = { fg = c.fg, bg = c.surface },
    BufferLineIndicatorSelected = { fg = c.accent, bg = c.bg },
    BufferLineModified = { fg = c.green, bg = c.surface },
    BufferLineModifiedSelected = { fg = c.green, bg = c.bg },
    BufferLineModifiedVisible = { fg = c.green, bg = c.surface },
    BufferLineSeparator = { fg = c.surface, bg = c.surface },
    BufferLineSeparatorSelected = { fg = c.surface, bg = c.bg },
    BufferLineSeparatorVisible = { fg = c.surface, bg = c.surface },
    BufferLineCloseButton = { fg = c.muted, bg = c.surface },
    BufferLineCloseButtonSelected = { fg = c.muted, bg = c.bg },
    BufferLineCloseButtonVisible = { fg = c.muted, bg = c.surface },
    BufferLineTab = { fg = c.fg, bg = c.surface },
    BufferLineTabSelected = { fg = c.fg, bg = c.bg, bold = true },
    BufferLineTabClose = { fg = c.muted, bg = c.surface },
    BufferLineDuplicate = { fg = c.fg, bg = c.surface, italic = true },
    BufferLineDuplicateSelected = { fg = c.fg, bg = c.bg, italic = true },
    BufferLineDuplicateVisible = { fg = c.fg, bg = c.surface, italic = true },
    BufferLinePick = { fg = c.red, bg = c.surface, bold = true },
    BufferLinePickSelected = { fg = c.red, bg = c.bg, bold = true },
    BufferLinePickVisible = { fg = c.red, bg = c.surface, bold = true },
    BufferLineNumbers = { fg = c.fg, bg = c.surface },
    BufferLineNumbersSelected = { fg = c.fg, bg = c.bg },
    BufferLineNumbersVisible = { fg = c.fg, bg = c.surface },
    BufferLineDiagnostic = { fg = c.muted, bg = c.surface },
    BufferLineDiagnosticSelected = { fg = c.fg, bg = c.bg },
    BufferLineDiagnosticVisible = { fg = c.muted, bg = c.surface },
    BufferLineHint = { fg = c.cyan, bg = c.surface },
    BufferLineHintSelected = { fg = c.cyan, bg = c.bg },
    BufferLineHintVisible = { fg = c.cyan, bg = c.surface },
    BufferLineHintDiagnostic = { fg = c.cyan, bg = c.surface },
    BufferLineHintDiagnosticSelected = { fg = c.cyan, bg = c.bg },
    BufferLineInfo = { fg = c.blue, bg = c.surface },
    BufferLineInfoSelected = { fg = c.blue, bg = c.bg },
    BufferLineInfoVisible = { fg = c.blue, bg = c.surface },
    BufferLineInfoDiagnostic = { fg = c.blue, bg = c.surface },
    BufferLineInfoDiagnosticSelected = { fg = c.blue, bg = c.bg },
    BufferLineWarning = { fg = c.yellow, bg = c.surface },
    BufferLineWarningSelected = { fg = c.yellow, bg = c.bg },
    BufferLineWarningVisible = { fg = c.yellow, bg = c.surface },
    BufferLineWarningDiagnostic = { fg = c.yellow, bg = c.surface },
    BufferLineWarningDiagnosticSelected = { fg = c.yellow, bg = c.bg },
    BufferLineError = { fg = c.red, bg = c.surface },
    BufferLineErrorSelected = { fg = c.red, bg = c.bg },
    BufferLineErrorVisible = { fg = c.red, bg = c.surface },
    BufferLineErrorDiagnostic = { fg = c.red, bg = c.surface },
    BufferLineErrorDiagnosticSelected = { fg = c.red, bg = c.bg },
    BufferLineOffsetSeparator = { fg = c.surface, bg = c.surface },
    BufferLineTruncMarker = { fg = c.muted, bg = c.surface },

    -- DevIcon highlights for consistent bufferline icon backgrounds
    BufferLineDevIconDefault = { bg = c.surface },
    BufferLineDevIconDefaultSelected = { bg = c.bg },
    BufferLineDevIconDefaultInactive = { bg = c.surface },
    BufferLineDevIconLua = { fg = c.blue, bg = c.surface },
    BufferLineDevIconLuaSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconLuaInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconPy = { fg = c.yellow, bg = c.surface },
    BufferLineDevIconPySelected = { fg = c.yellow, bg = c.bg },
    BufferLineDevIconPyInactive = { fg = c.yellow, bg = c.surface },
    BufferLineDevIconJs = { fg = c.yellow, bg = c.surface },
    BufferLineDevIconJsSelected = { fg = c.yellow, bg = c.bg },
    BufferLineDevIconJsInactive = { fg = c.yellow, bg = c.surface },
    BufferLineDevIconTs = { fg = c.blue, bg = c.surface },
    BufferLineDevIconTsSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconTsInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconJson = { fg = c.yellow, bg = c.surface },
    BufferLineDevIconJsonSelected = { fg = c.yellow, bg = c.bg },
    BufferLineDevIconJsonInactive = { fg = c.yellow, bg = c.surface },
    BufferLineDevIconMd = { fg = c.blue, bg = c.surface },
    BufferLineDevIconMdSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconMdInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconSh = { fg = c.green, bg = c.surface },
    BufferLineDevIconShSelected = { fg = c.green, bg = c.bg },
    BufferLineDevIconShInactive = { fg = c.green, bg = c.surface },
    BufferLineDevIconZsh = { fg = c.green, bg = c.surface },
    BufferLineDevIconZshSelected = { fg = c.green, bg = c.bg },
    BufferLineDevIconZshInactive = { fg = c.green, bg = c.surface },
    BufferLineDevIconVim = { fg = c.green, bg = c.surface },
    BufferLineDevIconVimSelected = { fg = c.green, bg = c.bg },
    BufferLineDevIconVimInactive = { fg = c.green, bg = c.surface },
    BufferLineDevIconToml = { fg = c.red, bg = c.surface },
    BufferLineDevIconTomlSelected = { fg = c.red, bg = c.bg },
    BufferLineDevIconTomlInactive = { fg = c.red, bg = c.surface },
    BufferLineDevIconYaml = { fg = c.red, bg = c.surface },
    BufferLineDevIconYamlSelected = { fg = c.red, bg = c.bg },
    BufferLineDevIconYamlInactive = { fg = c.red, bg = c.surface },
    BufferLineDevIconYml = { fg = c.red, bg = c.surface },
    BufferLineDevIconYmlSelected = { fg = c.red, bg = c.bg },
    BufferLineDevIconYmlInactive = { fg = c.red, bg = c.surface },
    BufferLineDevIconGit = { fg = c.red, bg = c.surface },
    BufferLineDevIconGitSelected = { fg = c.red, bg = c.bg },
    BufferLineDevIconGitInactive = { fg = c.red, bg = c.surface },
    BufferLineDevIconRust = { fg = c.red, bg = c.surface },
    BufferLineDevIconRustSelected = { fg = c.red, bg = c.bg },
    BufferLineDevIconRustInactive = { fg = c.red, bg = c.surface },
    BufferLineDevIconGo = { fg = c.cyan, bg = c.surface },
    BufferLineDevIconGoSelected = { fg = c.cyan, bg = c.bg },
    BufferLineDevIconGoInactive = { fg = c.cyan, bg = c.surface },
    BufferLineDevIconC = { fg = c.blue, bg = c.surface },
    BufferLineDevIconCSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconCInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconCpp = { fg = c.blue, bg = c.surface },
    BufferLineDevIconCppSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconCppInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconH = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconHSelected = { fg = c.magenta, bg = c.bg },
    BufferLineDevIconHInactive = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconHpp = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconHppSelected = { fg = c.magenta, bg = c.bg },
    BufferLineDevIconHppInactive = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconHtml = { fg = c.red, bg = c.surface },
    BufferLineDevIconHtmlSelected = { fg = c.red, bg = c.bg },
    BufferLineDevIconHtmlInactive = { fg = c.red, bg = c.surface },
    BufferLineDevIconCss = { fg = c.blue, bg = c.surface },
    BufferLineDevIconCssSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconCssInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconScss = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconScssSelected = { fg = c.magenta, bg = c.bg },
    BufferLineDevIconScssInactive = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconTsx = { fg = c.blue, bg = c.surface },
    BufferLineDevIconTsxSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconTsxInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconJsx = { fg = c.blue, bg = c.surface },
    BufferLineDevIconJsxSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconJsxInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconRb = { fg = c.red, bg = c.surface },
    BufferLineDevIconRbSelected = { fg = c.red, bg = c.bg },
    BufferLineDevIconRbInactive = { fg = c.red, bg = c.surface },
    BufferLineDevIconPhp = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconPhpSelected = { fg = c.magenta, bg = c.bg },
    BufferLineDevIconPhpInactive = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconJava = { fg = c.red, bg = c.surface },
    BufferLineDevIconJavaSelected = { fg = c.red, bg = c.bg },
    BufferLineDevIconJavaInactive = { fg = c.red, bg = c.surface },
    BufferLineDevIconSql = { fg = c.yellow, bg = c.surface },
    BufferLineDevIconSqlSelected = { fg = c.yellow, bg = c.bg },
    BufferLineDevIconSqlInactive = { fg = c.yellow, bg = c.surface },
    BufferLineDevIconGraphql = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconGraphqlSelected = { fg = c.magenta, bg = c.bg },
    BufferLineDevIconGraphqlInactive = { fg = c.magenta, bg = c.surface },
    BufferLineDevIconDocker = { fg = c.blue, bg = c.surface },
    BufferLineDevIconDockerSelected = { fg = c.blue, bg = c.bg },
    BufferLineDevIconDockerInactive = { fg = c.blue, bg = c.surface },
    BufferLineDevIconTxt = { fg = c.fg, bg = c.surface },
    BufferLineDevIconTxtSelected = { fg = c.fg, bg = c.bg },
    BufferLineDevIconTxtInactive = { fg = c.fg, bg = c.surface },

    -- Lazy
    LazyButton = { fg = c.fg, bg = c.surface },
    LazyButtonActive = { fg = c.bg, bg = c.accent },
    LazyH1 = { fg = c.bg, bg = c.accent, bold = true },
    LazySpecial = { fg = c.cyan },

    -- Aerial (code outline)
    AerialLine = { bg = c.surface },
    AerialLineNC = { bg = c.surface },
    AerialNormal = { fg = c.fg, bg = c.bg },
    AerialGuide = { fg = c.border },
    AerialGuide1 = { fg = c.border },
    AerialGuide2 = { fg = c.border },
    AerialClass = { fg = c.yellow },
    AerialClassIcon = { fg = c.yellow },
    AerialFunction = { fg = c.blue },
    AerialFunctionIcon = { fg = c.blue },
    AerialMethod = { fg = c.blue },
    AerialMethodIcon = { fg = c.blue },
    AerialField = { fg = c.cyan },
    AerialFieldIcon = { fg = c.cyan },
    AerialConstructor = { fg = c.yellow },
    AerialConstructorIcon = { fg = c.yellow },
    AerialEnum = { fg = c.yellow },
    AerialEnumIcon = { fg = c.yellow },
    AerialEnumMember = { fg = c.cyan },
    AerialEnumMemberIcon = { fg = c.cyan },
    AerialInterface = { fg = c.yellow },
    AerialInterfaceIcon = { fg = c.yellow },
    AerialModule = { fg = c.blue },
    AerialModuleIcon = { fg = c.blue },
    AerialNamespace = { fg = c.fg },
    AerialNamespaceIcon = { fg = c.fg },
    AerialPackage = { fg = c.cyan },
    AerialPackageIcon = { fg = c.cyan },
    AerialProperty = { fg = c.cyan },
    AerialPropertyIcon = { fg = c.cyan },
    AerialString = { fg = c.green },
    AerialStringIcon = { fg = c.green },
    AerialStruct = { fg = c.yellow },
    AerialStructIcon = { fg = c.yellow },
    AerialTypeParameter = { fg = c.yellow },
    AerialTypeParameterIcon = { fg = c.yellow },
    AerialVariable = { fg = c.fg },
    AerialVariableIcon = { fg = c.fg },

    -- Mini.surround
    MiniSurround = { fg = c.bg, bg = c.yellow },

    -- Mini.icons
    MiniIconsAzure = { fg = c.blue },
    MiniIconsBlue = { fg = c.blue },
    MiniIconsCyan = { fg = c.cyan },
    MiniIconsGreen = { fg = c.green },
    MiniIconsGrey = { fg = c.muted },
    MiniIconsOrange = { fg = c.yellow },
    MiniIconsPurple = { fg = c.magenta },
    MiniIconsRed = { fg = c.red },
    MiniIconsYellow = { fg = c.yellow },

    -- Snacks.nvim
    SnacksNormal = { fg = c.fg, bg = c.bg },
    SnacksWinBar = { fg = c.fg, bg = c.bg },
    SnacksWinBarNC = { fg = c.muted, bg = c.bg },
    SnacksBackdrop = { bg = c.bg },
    SnacksIndent = { fg = c.border },
    SnacksIndentScope = { fg = c.accent },
    SnacksIndentChunk = { fg = c.accent },
    SnacksDashboardNormal = { fg = c.fg, bg = c.bg },
    SnacksDashboardDesc = { fg = c.fg },
    SnacksDashboardFile = { fg = c.fg },
    SnacksDashboardDir = { fg = c.muted },
    SnacksDashboardFooter = { fg = c.muted },
    SnacksDashboardHeader = { fg = c.accent },
    SnacksDashboardIcon = { fg = c.accent },
    SnacksDashboardKey = { fg = c.yellow },
    SnacksDashboardSpecial = { fg = c.cyan },
    SnacksDashboardTitle = { fg = c.accent, bold = true },
    SnacksNotifierInfo = { fg = c.blue },
    SnacksNotifierWarn = { fg = c.yellow },
    SnacksNotifierError = { fg = c.red },
    SnacksNotifierDebug = { fg = c.muted },
    SnacksNotifierTrace = { fg = c.magenta },
    SnacksNotifierIconInfo = { fg = c.blue },
    SnacksNotifierIconWarn = { fg = c.yellow },
    SnacksNotifierIconError = { fg = c.red },
    SnacksNotifierIconDebug = { fg = c.muted },
    SnacksNotifierIconTrace = { fg = c.magenta },

    -- Snacks.picker / explorer
    SnacksPickerDir = { fg = c.blue, bold = true },
    SnacksPickerFile = { fg = c.fg },
    SnacksPickerDirectory = { fg = c.blue },
    SnacksPickerPathIgnored = { fg = subtle },
    SnacksPickerPathHidden = { fg = subtle },
    SnacksPickerTree = { fg = c.border },
    SnacksPickerGitStatusAdded = { fg = c.green },
    SnacksPickerGitStatusModified = { fg = c.yellow },
    SnacksPickerGitStatusDeleted = { fg = c.red },
    SnacksPickerGitStatusRenamed = { fg = c.cyan },
    SnacksPickerGitStatusUntracked = { fg = c.cyan },
    SnacksPickerGitStatusStaged = { fg = c.green },
    SnacksPickerGitStatusIgnored = { fg = subtle },
    SnacksPickerSelected = { fg = c.accent, bold = true },
    SnacksPickerMatch = { fg = c.accent, bold = true },
    SnacksPickerPrompt = { fg = c.accent },
    SnacksPickerCursorLine = { bg = selected_row(c) },
    SnacksPickerNormal = { fg = c.fg, bg = c.bg },
    SnacksPickerNormalFloat = { fg = c.fg, bg = c.surface },
    SnacksPickerBorder = { fg = c.blue, bg = c.bg },
    SnacksPickerFloatBorder = { fg = c.blue, bg = c.surface },
    SnacksPickerFloatTitle = { fg = c.accent, bg = c.surface, bold = true },
    SnacksPickerFloatFooter = { fg = c.muted, bg = c.surface },
    SnacksPickerPreview = { fg = c.fg, bg = c.bg },
    SnacksPickerPreviewBorder = { fg = c.blue, bg = c.bg },
    SnacksPickerPreviewTitle = { fg = c.accent, bg = c.bg, bold = true },
    SnacksPickerInput = { fg = c.fg, bg = c.surface },
    SnacksPickerInputBorder = { fg = c.accent, bg = c.surface },
    SnacksPickerInputTitle = { fg = c.accent, bg = c.surface, bold = true },
    SnacksPickerList = { fg = c.fg, bg = c.bg },
    SnacksPickerListBorder = { fg = c.blue, bg = c.bg },
    SnacksPickerListTitle = { fg = c.accent, bg = c.bg, bold = true },
    SnacksPickerRow = { fg = c.muted },
    SnacksPickerVirtText = { fg = c.muted },
    SnacksPickerDelim = { fg = c.muted },
    SnacksPickerSpecial = { fg = c.cyan },
    SnacksPickerToggle = { fg = c.yellow },
    SnacksPickerIconFile = { fg = c.fg },
    SnacksPickerIconDirectory = { fg = c.blue },

    -- Blink.cmp (completion)
    BlinkCmpMenu = { fg = c.fg, bg = c.surface },
    BlinkCmpMenuBorder = { fg = c.blue, bg = c.surface },
    BlinkCmpMenuSelection = { bg = c.selection },
    BlinkCmpLabel = { fg = c.fg },
    BlinkCmpLabelDeprecated = { fg = subtle, strikethrough = true },
    BlinkCmpLabelDetail = { fg = subtle },
    BlinkCmpLabelDescription = { fg = subtle },
    BlinkCmpSource = { fg = subtle },
    BlinkCmpLabelMatch = { fg = c.accent, bold = true },
    BlinkCmpKind = { fg = c.accent },
    BlinkCmpKindClass = { fg = c.yellow },
    BlinkCmpKindColor = { fg = c.green },
    BlinkCmpKindConstant = { fg = c.cyan },
    BlinkCmpKindConstructor = { fg = c.yellow },
    BlinkCmpKindEnum = { fg = c.yellow },
    BlinkCmpKindEnumMember = { fg = c.cyan },
    BlinkCmpKindEvent = { fg = c.magenta },
    BlinkCmpKindField = { fg = c.cyan },
    BlinkCmpKindFile = { fg = c.fg },
    BlinkCmpKindFolder = { fg = c.blue },
    BlinkCmpKindFunction = { fg = c.blue },
    BlinkCmpKindInterface = { fg = c.yellow },
    BlinkCmpKindKeyword = { fg = c.magenta },
    BlinkCmpKindMethod = { fg = c.blue },
    BlinkCmpKindModule = { fg = c.blue },
    BlinkCmpKindOperator = { fg = c.cyan },
    BlinkCmpKindProperty = { fg = c.cyan },
    BlinkCmpKindReference = { fg = c.cyan },
    BlinkCmpKindSnippet = { fg = c.green },
    BlinkCmpKindStruct = { fg = c.yellow },
    BlinkCmpKindText = { fg = c.fg },
    BlinkCmpKindTypeParameter = { fg = c.yellow },
    BlinkCmpKindUnit = { fg = c.yellow },
    BlinkCmpKindValue = { fg = c.cyan },
    BlinkCmpKindVariable = { fg = c.fg },
    BlinkCmpDoc = { fg = c.fg, bg = c.surface },
    BlinkCmpDocBorder = { fg = c.blue, bg = c.surface },
    BlinkCmpDocSeparator = { fg = c.border },
    BlinkCmpSignatureHelp = { fg = c.fg, bg = c.surface },
    BlinkCmpSignatureHelpBorder = { fg = c.blue, bg = c.surface },
    BlinkCmpGhostText = { fg = c.muted },

    -- Mason.nvim
    MasonHeader = { fg = c.bg, bg = c.accent, bold = true },
    MasonHeaderSecondary = { fg = c.bg, bg = c.blue, bold = true },
    MasonHighlight = { fg = c.accent },
    MasonHighlightBlock = { fg = c.bg, bg = c.accent },
    MasonHighlightBlockBold = { fg = c.bg, bg = c.accent, bold = true },
    MasonHighlightBlockBoldSecondary = { fg = c.bg, bg = c.blue, bold = true },
    MasonHighlightBlockSecondary = { fg = c.bg, bg = c.blue },
    MasonHighlightSecondary = { fg = c.blue },
    MasonMuted = { fg = c.muted },
    MasonMutedBlock = { fg = c.bg, bg = c.muted },
    MasonMutedBlockBold = { fg = c.bg, bg = c.muted, bold = true },
    MasonNormal = { fg = c.fg, bg = c.bg },

    -- DAP (debugging)
    DapBreakpoint = { fg = c.red },
    DapBreakpointCondition = { fg = c.yellow },
    DapBreakpointRejected = { fg = c.muted },
    DapLogPoint = { fg = c.blue },
    DapStopped = { fg = c.green },
    DapStoppedLine = { bg = c.surface },
    DapUIBreakpointsCurrentLine = { fg = c.accent, bold = true },
    DapUIBreakpointsDisabledLine = { fg = c.muted },
    DapUIBreakpointsInfo = { fg = c.blue },
    DapUIBreakpointsLine = { fg = c.accent },
    DapUIBreakpointsPath = { fg = c.cyan },
    DapUICurrentFrameName = { fg = c.accent, bold = true },
    DapUIDecoration = { fg = c.accent },
    DapUIFloatBorder = { fg = c.blue },
    DapUILineNumber = { fg = c.accent },
    DapUIModifiedValue = { fg = c.yellow, bold = true },
    DapUINormal = { fg = c.fg, bg = c.bg },
    DapUIPlayPause = { fg = c.green },
    DapUIPlayPauseNC = { fg = c.green },
    DapUIRestart = { fg = c.green },
    DapUIRestartNC = { fg = c.green },
    DapUIScope = { fg = c.cyan },
    DapUISource = { fg = c.magenta },
    DapUIStepBack = { fg = c.blue },
    DapUIStepBackNC = { fg = c.blue },
    DapUIStepInto = { fg = c.blue },
    DapUIStepIntoNC = { fg = c.blue },
    DapUIStepOut = { fg = c.blue },
    DapUIStepOutNC = { fg = c.blue },
    DapUIStepOver = { fg = c.blue },
    DapUIStepOverNC = { fg = c.blue },
    DapUIStop = { fg = c.red },
    DapUIStopNC = { fg = c.red },
    DapUIThread = { fg = c.green },
    DapUIType = { fg = c.yellow },
    DapUIValue = { fg = c.fg },
    DapUIVariable = { fg = c.fg },
    DapUIWatchesEmpty = { fg = c.muted },
    DapUIWatchesError = { fg = c.red },
    DapUIWatchesValue = { fg = c.green },

    -- Gitsigns (extended)
    -- Add and delete are shown by the background only. The Inline groups mark the
    -- changed words on top of the Preview groups, so colored text would vanish.
    GitSignsAddLn = { bg = blend(c.green, c.bg, 0.15) },
    GitSignsAddNr = { fg = c.green },
    GitSignsChangeLn = { bg = blend(c.yellow, c.bg, 0.15) },
    GitSignsChangeNr = { fg = c.yellow },
    GitSignsDeleteLn = { bg = blend(c.red, c.bg, 0.15) },
    GitSignsDeleteNr = { fg = c.red },
    GitSignsCurrentLineBlame = { fg = subtle, italic = true },
    GitSignsAddInline = { bg = blend(c.green, c.bg, 0.30) },
    GitSignsChangeInline = { bg = blend(c.yellow, c.bg, 0.30) },
    GitSignsDeleteInline = { bg = blend(c.red, c.bg, 0.30) },
    GitSignsAddPreview = { fg = c.fg, bg = blend(c.green, c.bg, 0.15) },
    GitSignsDeletePreview = { fg = c.fg, bg = blend(c.red, c.bg, 0.15) },

    -- Trouble.nvim
    TroubleCount = { fg = c.magenta, bg = c.surface },
    TroubleNormal = { fg = c.fg, bg = c.bg },
    TroubleNormalNC = { fg = c.fg, bg = c.bg },
    TroublePos = { fg = subtle },
    TroublePreview = { bg = c.surface },
    TroubleSource = { fg = subtle },
    TroubleText = { fg = c.fg },
    TroubleIndent = { fg = c.border },
    TroubleIndentFoldClosed = { fg = c.border },
    TroubleIndentFoldOpen = { fg = c.border },
    TroubleIndentLast = { fg = c.border },
    TroubleIndentMiddle = { fg = c.border },
    TroubleIndentTop = { fg = c.border },
    TroubleIndentWs = { fg = c.border },

    -- LSP Semantic tokens
    ["@lsp.type.boolean"] = { link = "@boolean" },
    ["@lsp.type.builtinType"] = { link = "@type.builtin" },
    ["@lsp.type.comment"] = { link = "@comment" },
    ["@lsp.type.decorator"] = { link = "@attribute" },
    ["@lsp.type.deriveHelper"] = { link = "@attribute" },
    ["@lsp.type.enum"] = { link = "@type" },
    ["@lsp.type.enumMember"] = { link = "@constant" },
    ["@lsp.type.escapeSequence"] = { link = "@string.escape" },
    ["@lsp.type.formatSpecifier"] = { link = "@markup.list" },
    ["@lsp.type.generic"] = { link = "@variable" },
    ["@lsp.type.interface"] = { fg = c.cyan },
    ["@lsp.type.keyword"] = { link = "@keyword" },
    ["@lsp.type.lifetime"] = { link = "@keyword.storage" },
    ["@lsp.type.namespace"] = { link = "@module" },
    ["@lsp.type.namespace.python"] = { link = "@variable" },
    ["@lsp.type.number"] = { link = "@number" },
    ["@lsp.type.operator"] = { link = "@operator" },
    ["@lsp.type.parameter"] = { link = "@variable.parameter" },
    ["@lsp.type.property"] = { link = "@property" },
    ["@lsp.type.selfKeyword"] = { link = "@variable.builtin" },
    ["@lsp.type.selfTypeKeyword"] = { link = "@variable.builtin" },
    ["@lsp.type.string"] = { link = "@string" },
    ["@lsp.type.typeAlias"] = { link = "@type.definition" },
    ["@lsp.type.unresolvedReference"] = { undercurl = true, sp = c.red },
    ["@lsp.type.variable"] = {},
    ["@lsp.type.class"] = { link = "Type" },
    ["@lsp.type.function"] = { link = "Function" },
    ["@lsp.type.macro"] = { link = "Macro" },
    ["@lsp.type.method"] = { link = "Function" },
    ["@lsp.type.struct"] = { link = "Structure" },
    ["@lsp.type.type"] = { link = "Type" },
    ["@lsp.type.typeParameter"] = { link = "Typedef" },
    ["@lsp.mod.deprecated"] = { strikethrough = true },
    ["@lsp.mod.readonly"] = { italic = true },
    ["@lsp.typemod.class.defaultLibrary"] = { link = "@type.builtin" },
    ["@lsp.typemod.enum.defaultLibrary"] = { link = "@type.builtin" },
    ["@lsp.typemod.enumMember.defaultLibrary"] = { link = "@constant.builtin" },
    ["@lsp.typemod.function.defaultLibrary"] = { link = "@function.builtin" },
    ["@lsp.typemod.keyword.async"] = { link = "@keyword.coroutine" },
    ["@lsp.typemod.keyword.injected"] = { link = "@keyword" },
    ["@lsp.typemod.macro.defaultLibrary"] = { link = "@function.builtin" },
    ["@lsp.typemod.method.defaultLibrary"] = { link = "@function.builtin" },
    ["@lsp.typemod.operator.injected"] = { link = "@operator" },
    ["@lsp.typemod.string.injected"] = { link = "@string" },
    ["@lsp.typemod.struct.defaultLibrary"] = { link = "@type.builtin" },
    ["@lsp.typemod.type.defaultLibrary"] = { fg = c.cyan },
    ["@lsp.typemod.typeAlias.defaultLibrary"] = { fg = c.cyan },
    ["@lsp.typemod.variable.callable"] = { link = "@function" },
    ["@lsp.typemod.variable.defaultLibrary"] = { link = "@variable.builtin" },
    ["@lsp.typemod.variable.injected"] = { link = "@variable" },
    ["@lsp.typemod.variable.static"] = { link = "@constant" },

    -- render-markdown
    RenderMarkdownBullet = { fg = c.yellow },
    RenderMarkdownCode = { bg = c.surface },
    RenderMarkdownDash = { fg = c.yellow },
    RenderMarkdownTableHead = { fg = c.red },
    RenderMarkdownTableRow = { fg = c.yellow },
    RenderMarkdownCodeInline = { link = "@markup.raw.markdown_inline" },
    -- RenderMarkdownH1..H6 color only the icon in front of a heading. Its text
    -- keeps the treesitter group, @markup.heading.N.markdown.
    RenderMarkdownH1 = { fg = c.red, bold = true },
    RenderMarkdownH1Bg = h1_band,
    RenderMarkdownH2 = { fg = c.magenta, bold = true },
    RenderMarkdownH2Bg = h2_band,
    RenderMarkdownH3 = { fg = c.cyan, bold = true },
    RenderMarkdownH3Bg = h3_band,
    RenderMarkdownH4 = { fg = c.green, bold = true },
    RenderMarkdownH4Bg = h4_band,
    RenderMarkdownH5 = { fg = c.yellow, bold = true },
    RenderMarkdownH5Bg = h5_band,
    RenderMarkdownH6 = { fg = c.blue, bold = true },
    RenderMarkdownH6Bg = h6_band,

    -- Rainbow Delimiters
    RainbowDelimiterRed = { fg = c.red },
    RainbowDelimiterOrange = { fg = c.yellow },
    RainbowDelimiterYellow = { fg = c.yellow },
    RainbowDelimiterGreen = { fg = c.green },
    RainbowDelimiterBlue = { fg = c.blue },
    RainbowDelimiterViolet = { fg = c.magenta },
    RainbowDelimiterCyan = { fg = c.cyan },

    -- Lazy.nvim extended
    LazyProgressDone = { fg = c.magenta, bold = true },
    LazyProgressTodo = { fg = c.muted, bold = true },

    -- Snacks extended
    SnacksNotifierBorderDebug = { fg = c.muted },
    SnacksNotifierBorderError = { fg = c.red },
    SnacksNotifierBorderInfo = { fg = c.blue },
    SnacksNotifierBorderTrace = { fg = c.magenta },
    SnacksNotifierBorderWarn = { fg = c.yellow },
    SnacksNotifierTitleDebug = { fg = c.muted },
    SnacksNotifierTitleError = { fg = c.red },
    SnacksNotifierTitleInfo = { fg = c.blue },
    SnacksNotifierTitleTrace = { fg = c.magenta },
    SnacksNotifierTitleWarn = { fg = c.yellow },

    -- Snacks extended
    SnacksProfilerIconInfo = { fg = c.blue },
    SnacksProfilerBadgeInfo = { fg = c.bg, bg = c.blue },
    SnacksProfilerIconTrace = { fg = c.magenta },
    SnacksProfilerBadgeTrace = { fg = c.bg, bg = c.magenta },
    SnacksZenIcon = { fg = c.accent },
    SnacksInputIcon = { fg = c.accent },
    SnacksInputBorder = { fg = c.accent },
    SnacksInputTitle = { fg = c.accent },
    SnacksPickerBoxTitle = { fg = c.accent, bold = true },
    SnacksPickerPickWinCurrent = { fg = c.accent, bold = true },
    SnacksPickerPickWin = { fg = c.blue },
    SnacksGitLabel = { fg = c.yellow },
    SnacksGitDiffHeader = { fg = c.blue },
    SnacksIndent1 = { fg = c.red },
    SnacksIndent2 = { fg = c.yellow },
    SnacksIndent3 = { fg = c.green },
    SnacksIndent4 = { fg = c.cyan },
    SnacksIndent5 = { fg = c.blue },
    SnacksIndent6 = { fg = c.magenta },
    SnacksIndent7 = { fg = c.red },
    SnacksIndent8 = { fg = c.yellow },
    SnacksFooterKey = { fg = c.yellow },
    SnacksFooterDesc = { fg = c.fg },

    -- SnipRun virtual text (inline code output)
    SniprunVirtualTextOk = { fg = c.bg, bg = c.green, bold = true },
    SniprunVirtualTextErr = { fg = c.bg, bg = c.red, bold = true },
  }

  -- Apply highlights
  for group, opts in pairs(highlights) do
    vim.api.nvim_set_hl(0, group, opts)
  end
end

-- Auto-apply when colorscheme is loaded
M.setup()

return M
