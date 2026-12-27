#!/usr/bin/env zsh
# Settings that src/neovim/autocmds.lua gives to buffers, colors and the terminal: indentation and
# spelling per filetype, writing in Markdown, reloading on focus, the cursor in a terminal. Also the
# templates for new JavaScript, HTML and Markdown files.
#
# Runs the config without plugins in a sandbox (see test/lib/nvim_sandbox.zsh).
# autocmds_behavior_test.zsh covers the rest of the file: reload notices, filetype detection, big
# files, the other templates, Markdown motions and the quickfix window.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim autocommands"

cat >"$NVIM_SANDBOX/helpers.lua" <<'LUA'
function _G.edit(name, lines)
  vim.fn.writefile(lines or { "text" }, name)
  vim.cmd("silent edit " .. name)
end

function _G.feed(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
end

function _G.text()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|")
end

function _G.expect(what, actual, expected)
  local message = "%s: expected %s, got %s"
  assert(actual == expected, message:format(what, vim.inspect(expected), vim.inspect(actual)))
end
LUA

# --- Filetypes ----------------------------------------------------------------

test_indentation_and_line_length_follow_the_style_guide_of_the_language() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
local wrong = {}
-- Columns per level, columns per tab, what a level is made of, and 'textwidth'.
for name, expected in pairs({
  ["a.c"] = "2 2 spaces 100",
  ["a.cpp"] = "2 2 spaces 100",
  ["a.css"] = "2 2 spaces 100",
  ["a.go"] = "4 4 tabs 100",
  ["a.html"] = "2 2 spaces 100",
  ["a.js"] = "2 2 spaces 100",
  ["a.json"] = "2 2 spaces 100",
  ["a.lua"] = "2 2 spaces 100",
  ["a.md"] = "2 2 spaces 100",
  ["a.py"] = "4 4 spaces 0",
  ["a.rb"] = "2 2 spaces 100",
  ["a.rs"] = "4 4 spaces 100",
  ["a.sh"] = "2 2 spaces 100",
  ["a.swift"] = "2 2 spaces 100",
  ["a.tex"] = "2 2 spaces 100",
  ["a.ts"] = "2 2 spaces 100",
  ["a.yaml"] = "2 2 spaces 0",
  ["a.zsh"] = "2 2 spaces 100",
}) do
  edit(name)
  local bo = vim.bo
  local level = bo.expandtab and "spaces" or "tabs"
  local actual = ("%d %d %s %d"):format(bo.shiftwidth, bo.tabstop, level, bo.textwidth)
  if actual ~= expected then
    table.insert(wrong, ("%s: expected %s, got %s"):format(name, expected, actual))
  end
end
assert(#wrong == 0, table.concat(wrong, "\n"))
LUA
}

test_prose_is_spell_checked_and_code_is_not() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
for name, expected in pairs({
  ["a.md"] = true,
  ["a.rst"] = true,
  ["a.tex"] = true,
  ["a.txt"] = true,
  ["COMMIT_EDITMSG"] = true,
  ["a.lua"] = false,
  ["a.py"] = false,
  ["a.sh"] = false,
}) do
  edit(name)
  expect("spell in " .. name, vim.wo.spell, expected)
end
LUA
}

# --- Writing in Markdown ------------------------------------------------------

test_markdown_wraps_long_lines_on_the_screen_only() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
edit("long.md", { "start" })
feed("A" .. (" word"):rep(40) .. "<Esc>")
expect("lines in the file", vim.api.nvim_buf_line_count(0), 1)
for name, expected in pairs({ wrap = true, linebreak = true, breakindent = true, list = false }) do
  expect(name, vim.wo[name], expected)
end
LUA
}

test_markdown_lists_continue_on_the_next_line() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
edit("list.md", { "- one" })
feed("A<CR>two<Esc>othree<Esc>")
expect("the list", text(), "- one|- two|- three")
LUA
}

test_markdown_undo_goes_back_one_sentence() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
edit("undo.md", { "" })
feed("iOne. Two<Esc>")
feed("u")
expect("after one undo", text(), "One.")
LUA
}

test_markdown_keys_fix_the_last_misspelled_word() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
-- Spelling is checked where the syntax tree says that there is prose. Drawing the screen makes
-- that tree, which a headless Neovim never does.
local function edit_and_parse(name, lines)
  edit(name, lines)
  vim.treesitter.get_parser(0):parse(true)
end
edit_and_parse("normal.md", { "We recieve mail" })
feed("$" .. vim.g.mapleader .. "z")
expect("in Normal mode", text(), "We receive mail")
edit_and_parse("insert.md", { "We recieve" })
feed("A mail<C-s> daily<Esc>")
expect("in Insert mode", text(), "We receive mail daily")
LUA
}

# --- Templates for new files --------------------------------------------------

test_new_javascript_and_html_files_start_with_their_template() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
for name, line in pairs({ ["new.js"] = "'use strict';", ["new.html"] = "<!DOCTYPE html>" }) do
  vim.cmd("silent edit " .. name)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  assert(vim.list_contains(lines, line), ("%s has no line %s: %s"):format(name, line, text()))
end
LUA
}

# The sandbox is below /tmp, where new Markdown files stay empty. These files are never written, so
# their directories need not exist.
test_new_markdown_files_start_with_a_template_except_among_temporary_files_and_in_the_vault() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
vim.env.TMPDIR = "/nowhere/temporary"
vim.env.HOME = "/nowhere/home"
for name, expected in pairs({
  ["/nowhere/new.md"] = "<!--",
  ["/nowhere/project/README.md"] = "# Project",
  ["/nowhere/home/Documents/new.md"] = "<!--",
  ["/nowhere/home/Documents/obsidian/new.md"] = "",
  ["/nowhere/temporary/new.md"] = "",
  ["/tmp/nowhere/new.md"] = "",
}) do
  vim.cmd("silent edit " .. name)
  expect("the first line of " .. name, vim.api.nvim_buf_get_lines(0, 0, 1, false)[1], expected)
end
LUA
}

# --- Files that change on disk ------------------------------------------------

# Neovim 0.13 also watches files by itself, which is turned off here. :checktime waits until the
# autocommand is over, so this needs a Neovim with a running main loop.
test_a_change_on_disk_is_noticed_on_focus_on_entering_and_when_idle() {
  nvim_sandbox_driver <<'LUA'
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
local ui = driver.start({ "--cmd", "let g:loaded_autoread = 1", "shared.txt" })
ui.lua("vim.o.updatetime = 100000") -- keep CursorHold from firing by itself
ui.lua("vim.cmd('silent write')")
for _, event in ipairs({ "FocusGained", "BufEnter", "CursorHold" }) do
  local content = "changed before " .. event
  vim.fn.writefile({ content }, "shared.txt")
  assert(ui.lua("return vim.api.nvim_get_current_line()") ~= content, "reloaded without " .. event)
  ui.lua("vim.api.nvim_exec_autocmds(..., {})", event)
  driver.wait_for("a reload after " .. event, function()
    return ui.lua("return vim.api.nvim_get_current_line()") == content
  end)
end
ui.stop()
LUA
}

# --- Terminal -----------------------------------------------------------------

test_the_cursor_is_a_bar_in_a_terminal_and_restored_after_it() {
  nvim_sandbox_driver <<'LUA'
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
local ui = driver.start()
local function cursor_is(expected)
  return function()
    return ui.lua("return vim.o.guicursor") == expected
  end
end
local function enter_terminal()
  ui.lua("vim.api.nvim_input('i')")
  driver.wait_for("a bar in terminal mode", function()
    return ui.lua("return vim.fn.mode() .. vim.o.guicursor"):find("^ta:ver") ~= nil
  end)
end
local usual = ui.lua("return vim.o.guicursor")
ui.lua("vim.fn.jobstart({ 'cat' }, { term = true })")

enter_terminal()
ui.lua([[vim.api.nvim_input("<C-\\><C-n>")]])
driver.wait_for("the usual cursor in normal mode", cursor_is(usual))

enter_terminal()
ui.lua("vim.api.nvim_input('<C-d>')") -- ends cat; the window stays in terminal mode
driver.wait_for("the usual cursor after the program ended", cursor_is(usual))
ui.stop()
LUA
}

# --- Treesitter ---------------------------------------------------------------

test_treesitter_lookups_of_missing_nodes_raise_no_error() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
edit("plain.txt")
assert(vim.deep_equal(vim.treesitter.get_range(nil), { 0, 0, 0, 0, 0, 0 }))
assert(vim.treesitter.get_node({ bufnr = 9999 }) == nil)
LUA
}

# --- Colors -------------------------------------------------------------------

test_the_selection_stands_out_in_dark_and_light_themes() {
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
for background, expected in pairs({ dark = "#ffff00 on #3a3a00", light = "#000080 on #d6d6ff" }) do
  vim.o.background = background
  vim.cmd("colorscheme default")
  for _, group in ipairs({ "Visual", "VisualNOS" }) do
    local hl = vim.api.nvim_get_hl(0, { name = group })
    local actual = ("#%06x on #%06x"):format(hl.fg or 0, hl.bg or 0)
    expect(group .. " in a " .. background .. " theme", actual, expected)
  end
end
LUA
}

test_lsp_references_are_visible_in_the_generated_themes() {
  if ! command -v jq >/dev/null; then
    skip "jq is not installed; generate-theme.sh needs it"
    return 77
  fi
  mkdir -p "$NVIM_SANDBOX/dotfiles/config"
  ln -s "$DOTFILES_DIR/config/themes.json" "$NVIM_SANDBOX/dotfiles/config/"
  ln -s "$DOTFILES_DIR/src/theme" "$NVIM_SANDBOX/dotfiles/src/theme"
  nvim_sandbox_config <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")
for theme, background in pairs({ tokyonight_moon = "dark", tokyonight_day = "light" }) do
  vim.cmd("Theme " .. theme)
  expect("the theme", vim.g.colors_name, theme)
  expect("the background of " .. theme, vim.o.background, background)
  local normal = vim.api.nvim_get_hl(0, { name = "Normal" }).bg
  for _, kind in ipairs({ "Text", "Read", "Write" }) do
    local hl = vim.api.nvim_get_hl(0, { name = "LspReference" .. kind, link = false })
    assert(hl.bg and hl.bg ~= normal, ("LspReference%s cannot be seen in %s"):format(kind, theme))
  end
end
LUA
}

# --- The file itself ----------------------------------------------------------

test_loading_the_file_again_adds_no_second_set_of_autocommands() {
  nvim_sandbox_config <<'LUA'
local before = #vim.api.nvim_get_autocmds({})
dofile(vim.env.DOTFILES .. "/src/neovim/autocmds.lua")
local after = #vim.api.nvim_get_autocmds({})
assert(before == after, ("%d autocommands became %d"):format(before, after))
LUA
}

run_test_functions
run_tests
