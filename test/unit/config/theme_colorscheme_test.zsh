#!/usr/bin/env zsh
# Tests for the Neovim colorscheme template: every palette is generated and
# loaded in a clean Neovim, and the resulting highlight groups are measured.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"

describe "Neovim colorscheme template"

for tool in jq nvim; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    skip "$tool is not installed"
    exit 77
  fi
done

WORK="$(mktemp -d "$TEST_TMP_DIR/theme_colorscheme.XXXXXX")" || exit 1
export HOME="$WORK/home"
export XDG_CACHE_HOME="$HOME/.cache" XDG_CONFIG_HOME="$HOME/.config"
export XDG_STATE_HOME="$HOME/.local/state" XDG_DATA_HOME="$HOME/.local/share"
mkdir -p "$HOME"

readonly COLORS_DIR="$XDG_CACHE_HOME/nvim/colors"

generate_colorschemes() {
  local colors_json theme
  local -i started=0
  for colors_json in "$DOTFILES_DIR"/src/theme/*/*/colors.json; do
    theme="${colors_json:h}"
    "$DOTFILES_DIR/src/theme/generate-theme.sh" "${theme:h:t}" "${theme:t}" neovim \
      >/dev/null &
    started+=1
    (( started % 8 )) || wait
  done
  wait
}

# Writes one line per problem, "<check> <theme>: <detail>", and a final count.
cat >"$WORK/measure.lua" <<'LUA'
local dir = vim.env.XDG_CACHE_HOME .. "/nvim/colors"
vim.opt.runtimepath:append(vim.env.XDG_CACHE_HOME .. "/nvim")
vim.opt.termguicolors = true

local out, theme = {}, nil
local function problem(check, ...)
  out[#out + 1] = ("%s %s: %s"):format(check, theme, string.format(...))
end

local function hl(name)
  return vim.api.nvim_get_hl(0, { name = name, link = false })
end

local function channels(color)
  return math.floor(color / 65536), math.floor(color / 256) % 256, color % 256
end

local function luminance(color)
  local sum, weights = 0, { 0.2126, 0.7152, 0.0722 }
  for i, value in ipairs({ channels(color) }) do
    local v = value / 255
    sum = sum + weights[i] * (v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4)
  end
  return sum
end

local function contrast(a, b)
  local la, lb = luminance(a), luminance(b)
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
end

local function readable(check, text, background, minimum)
  local fg, bg = hl(text).fg, hl(background).bg
  if not fg or not bg then
    problem(check, "%s has no fg or %s has no bg", text, background)
  elseif contrast(fg, bg) < minimum then
    problem(check, "%s on %s has contrast %.2f", text, background, contrast(fg, bg))
  end
end

local function different(check, a, b)
  if hl(a).bg == hl(b).bg then
    problem(check, "%s and %s have the same background", a, b)
  end
end

local function read_json(path)
  return vim.json.decode(table.concat(vim.fn.readfile(vim.env.DOTFILES_DIR .. path), "\n"))
end
local families = read_json("/config/themes.json").families

-- Plugins that the template has groups for, by the start of their names
local PLUGINS = {
  Aerial = "aerial.nvim",
  BlinkCmp = "blink.cmp",
  BufferLine = "bufferline.nvim",
  Dap = "nvim-dap",
  DapUI = "nvim-dap-ui",
  GitSigns = "gitsigns.nvim",
  Lazy = "lazy.nvim",
  Mason = "mason.nvim",
  MiniIcons = "mini.nvim", -- which-key takes its colors from them
  MiniSurround = "mini.nvim",
  RainbowDelimiter = "rainbow-delimiters.nvim",
  RenderMarkdown = "render-markdown.nvim",
  Snacks = "snacks.nvim",
  Sniprun = "sniprun",
  Telescope = "telescope.nvim",
  Trouble = "trouble.nvim",
  WhichKey = "which-key.nvim",
}
local installed = read_json("/src/neovim/lazy-lock.json")

-- True for a group that something in this configuration uses: a treesitter capture or LSP
-- token, a group of Neovim's own syntax files, or one of an installed plugin.
local function has_user(group)
  local syntax = { "debug", "diff", "health", "help", "html", "qf" }
  if group:find("^@") or vim.list_contains(syntax, group:match("^(%l+)%u")) then
    return true
  end
  for prefix, plugin in pairs(PLUGINS) do
    if installed[plugin] and group:find("^" .. prefix .. "%f[%u%z]") then
      return true
    end
  end
  return false
end

local builtin = {}
for _, group in ipairs(vim.fn.getcompletion("", "highlight")) do
  builtin[group] = true
end

-- True if loading the file of a colorscheme runs `:syntax reset`.
local function resets_syntax(file)
  local vim_cmd, found = vim.cmd, false
  vim.cmd = function(command)
    found = found or command == "syntax reset"
    vim_cmd(command)
  end
  dofile(file)
  vim.cmd = vim_cmd
  return found
end

local count = 0
for file in vim.fs.dir(dir) do
  theme = file:gsub("%.lua$", "")
  count = count + 1

  -- :colorscheme alone has to be enough, whatever the mode of the previous theme was.
  local family, variant = theme:match("^([^_]+)_(.+)$")
  local mode = families[family].variants[variant].mode
  vim.o.background = mode == "light" and "dark" or "light"
  vim.cmd.colorscheme(theme)
  if vim.o.background ~= mode then
    problem("load", "'background' is %s", vim.o.background)
  end
  if vim.g.colors_name ~= theme then
    problem("load", "colors_name is %s", tostring(vim.g.colors_name))
  end
  local palette = dofile(dir .. "/" .. file).colors

  -- Diff mode
  different("diff", "DiffAdd", "DiffDelete")
  different("diff", "DiffAdd", "DiffChange")
  different("diff", "DiffDelete", "DiffChange")
  different("diff", "DiffText", "DiffChange")
  local red, green = channels(hl("DiffAdd").bg)
  if green <= red then
    problem("diff", "DiffAdd is not green")
  end
  red, green = channels(hl("DiffDelete").bg)
  if red <= green then
    problem("diff", "DiffDelete is not red")
  end
  for _, group in ipairs({ "DiffAdd", "DiffDelete", "DiffChange", "DiffText" }) do
    readable("diff", "Normal", group, 3)
  end

  -- Gitsigns draws the Inline groups on top of the Preview groups.
  for _, kind in ipairs({ "Add", "Delete" }) do
    local preview = "GitSigns" .. kind .. "Preview"
    readable("gitsigns", preview, preview, 2.5)
    for _, inline in ipairs({ "Add", "Change", "Delete" }) do
      readable("gitsigns", preview, "GitSigns" .. inline .. "Inline", 2.5)
      different("gitsigns", preview, "GitSigns" .. inline .. "Inline")
    end
  end
  for _, kind in ipairs({ "Add", "Change", "Delete" }) do
    readable("gitsigns", "Normal", "GitSigns" .. kind .. "Inline", 2.5)
    readable("gitsigns", "Normal", "GitSigns" .. kind .. "Ln", 2.5)
  end

  -- Rendered markdown headings: the levels differ in color, not only in the icon.
  -- validate-themes.sh checks that they can be read.
  if theme:match("^tokyonight_") and theme ~= "tokyonight_day" then
    local first = hl("@markup.heading.1.markdown").fg
    if not first or first == hl("@markup.heading.2.markdown").fg then
      problem("heading", "levels 1 and 2 have the same text color")
    end
  end

  -- An assignment to the symbol under the cursor looks different from the other places
  local read = hl("LspReferenceRead")
  if vim.deep_equal(read, hl("LspReferenceWrite")) then
    problem("reference", "LspReferenceWrite looks like LspReferenceRead")
  end
  if not vim.deep_equal(read, hl("LspReferenceText")) then
    problem("reference", "LspReferenceText does not look like LspReferenceRead")
  end

  -- Text colored as added, removed or changed
  local expected = {
    ["@diff.plus"] = "green",
    ["@diff.minus"] = "red",
    ["@diff.delta"] = "yellow",
    Added = "green",
    Removed = "red",
    Changed = "yellow",
    DiagnosticOk = "green",
    OkMsg = "green",
  }
  for group, name in pairs(expected) do
    local fg = hl(group).fg
    local got = fg and ("#%06x"):format(fg) or "none"
    if got ~= palette[name] then
      problem("status", "%s is %s, not the palette's %s", group, got, name)
    end
  end
end

theme = "template"
for _, state in ipairs({ "on", "off" }) do
  vim.cmd.syntax(state)
  if resets_syntax(dir .. "/tokyonight_night.lua") ~= (state == "on") then
    problem("syntax", "wrong use of `:syntax reset` with syntax %s", state)
  end
end
for _, group in ipairs(vim.fn.getcompletion("", "highlight")) do
  if not builtin[group] and not has_user(group) then
    problem("unused", "%s belongs to no installed plugin", group)
  end
end

table.sort(out)
out[#out + 1] = "measured " .. count
vim.fn.writefile(out, vim.env.REPORT)
LUA

generate_colorschemes
REPORT="$WORK/report" nvim --headless --clean -i NONE -n \
  -c "luafile $WORK/measure.lua" -c 'qa!' >"$WORK/nvim.log" 2>&1
REPORT_TEXT="$(cat "$WORK/report" 2>/dev/null)"

# Print the problems one group of checks found, at most five of them.
problems() {
  print -r -- "$REPORT_TEXT" | grep "^$1 " | head -5
}

test_every_palette_loads() {
  local palettes=("$DOTFILES_DIR"/src/theme/*/*/colors.json)
  assert_equals "${REPORT_TEXT##*$'\n'}" "measured ${#palettes}" "$(head -5 "$WORK/nvim.log")"
  assert_empty "$(problems load)"
}

test_every_group_has_a_user() {
  assert_not_empty "$REPORT_TEXT" "Nothing was measured"
  assert_empty "$(problems unused)"
}

test_diff_mode_tells_added_from_deleted() {
  assert_not_empty "$REPORT_TEXT" "Nothing was measured"
  assert_empty "$(problems diff)"
}

test_gitsigns_previews_are_readable() {
  assert_not_empty "$REPORT_TEXT" "Nothing was measured"
  assert_empty "$(problems gitsigns)"
}

test_markdown_heading_levels_differ() {
  assert_not_empty "$REPORT_TEXT" "Nothing was measured"
  assert_empty "$(problems heading)"
}

test_references_show_where_a_symbol_is_written() {
  assert_not_empty "$REPORT_TEXT" "Nothing was measured"
  assert_empty "$(problems reference)"
}

test_syntax_is_only_reset_when_it_is_on() {
  assert_not_empty "$REPORT_TEXT" "Nothing was measured"
  assert_empty "$(problems syntax)"
}

test_status_text_uses_the_palette() {
  assert_not_empty "$REPORT_TEXT" "Nothing was measured"
  assert_empty "$(problems status)"
}

run_test_functions
rm -rf "$WORK"
run_tests
