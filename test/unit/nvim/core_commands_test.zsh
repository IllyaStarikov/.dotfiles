#!/usr/bin/env zsh
# Test: behaviour of the commands in src/neovim/commands.lua and of the selection helper in
# src/neovim/utils.lua, run in a sandboxed Neovim (see test/lib/nvim_sandbox.zsh).

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim commands"

# A formatter that takes as long as the test wants: it reads the file, adds a line to
# $FAKE.started, waits for $FAKE.go, then writes the text with one more line and exits with the
# status in $FAKE.status. If there is a $FAKE.halfway, it also writes the file before it waits.
# If there is a $FAKE.idle, it finds nothing to change.
stand_in "$NVIM_SANDBOX/dotfiles/src/scripts/fixy" <<'SH'
fake="$NVIM_SANDBOX/fake"
for file in "$@"; do :; done
text="$(cat "$file")"
[ ! -e "$fake.halfway" ] || echo "half formatted" >>"$file"
echo "$@" >>"$fake.started"
i=0
while [ ! -e "$fake.go" ] && [ "$i" -lt 500 ]; do
  sleep 0.02
  i=$((i + 1))
done
[ -e "$fake.idle" ] || printf '%s\n' "$text" "formatted" >"$file"
echo "formatter complaint" >&2
exit "$(cat "$fake.status" 2>/dev/null || echo 0)"
SH

# Lua shared by the :Format tests.
cat >"$NVIM_SANDBOX/format.lua" <<'LUA'
local M = { fake = vim.env.NVIM_SANDBOX .. "/fake", messages = {} }
function M.reset()
  for _, suffix in ipairs({ ".started", ".go", ".status", ".halfway", ".idle" }) do
    vim.fn.delete(M.fake .. suffix)
  end
end
M.reset()
vim.notify = function(msg)
  table.insert(M.messages, msg)
end
function M.said(text)
  return table.concat(M.messages, "\n"):find(text, 1, true) ~= nil
end
function M.started()
  return vim.uv.fs_stat(M.fake .. ".started") ~= nil
end
function M.runs()
  return #vim.fn.readfile(M.fake .. ".started")
end
function M.lines(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf or 0, 0, -1, false), "|")
end
function M.open(name, lines)
  vim.fn.delete(name)
  vim.fn.writefile(lines, name)
  vim.cmd.edit(name)
  return vim.api.nvim_get_current_buf()
end
function M.start()
  vim.cmd("Format")
  assert(vim.wait(5000, M.started, 10), "the formatter did not start")
end
function M.finish()
  local before = #M.messages
  vim.fn.writefile({}, M.fake .. ".go")
  assert(vim.wait(5000, function()
    return #M.messages > before
  end, 10), "no result was reported")
end
function M.equal(actual, expected)
  assert(actual == expected, ("expected %q, got %q"):format(expected, tostring(actual)))
end
return M
LUA

test_format_shows_the_formatted_file() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
t.open("a.txt", { "one", "two", "three" })
vim.api.nvim_buf_set_lines(0, 0, 1, false, { "ONE" })
t.start()
vim.api.nvim_win_set_cursor(0, { 3, 1 })
t.finish()
t.equal(t.lines(), "ONE|two|three|formatted")
t.equal(vim.bo.modified, false)
t.equal(vim.api.nvim_win_get_cursor(0)[1], 3)
t.equal(table.concat(t.messages, "; "), "Format: running…; Format: completed successfully")
LUA
}

test_format_is_one_undo_step() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
for _, halfway in ipairs({ false, true }) do
  t.reset()
  t.open(halfway and "steps.txt" or "a.txt", { "one", "two" })
  vim.api.nvim_buf_set_lines(0, 0, 1, false, { "ONE" })
  if halfway then
    vim.fn.writefile({}, t.fake .. ".halfway")
  end
  t.start()
  if halfway then
    -- Neovim 0.13 watches the file, and autocmds.lua runs :checktime when the cursor rests.
    vim.wait(300, function()
      return t.lines() ~= "ONE|two"
    end, 10)
    vim.cmd("checktime")
    t.equal(t.lines(), "ONE|two")
  end
  t.finish()
  t.equal(t.lines(), "ONE|two|formatted")
  vim.cmd("silent undo")
  t.equal(t.lines(), "ONE|two")
  vim.cmd("silent undo")
  t.equal(t.lines(), "one|two")
end
LUA
}

test_format_keeps_edits_made_while_it_runs() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
t.open("a.txt", { "one" })
t.start()
vim.api.nvim_buf_set_lines(0, 1, 1, false, { "typed meanwhile" })
t.finish()
t.equal(t.lines(), "one|typed meanwhile")
t.equal(vim.bo.modified, true)
assert(t.said("not reloaded"), vim.inspect(t.messages))
LUA
}

test_format_keeps_marks_windows_and_autoread() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
local lines = {}
for i = 1, 200 do
  lines[i] = "line " .. i
end
t.open("a.txt", lines)
vim.bo.autoread = false
vim.api.nvim_buf_set_mark(0, "m", 42, 1, {})
vim.cmd("split")
vim.api.nvim_win_set_cursor(0, { 150, 1 })
local other = vim.api.nvim_get_current_win()
vim.cmd("wincmd p")
vim.api.nvim_win_set_cursor(0, { 60, 1 })
vim.cmd("normal! $") -- j and k then stay at the end of the line
t.start()
t.finish()
t.equal(vim.fn.getline("$"), "formatted")
t.equal(vim.fn.line("."), 60)
t.equal(vim.fn.winsaveview().curswant, vim.v.maxcol)
t.equal(vim.fn.line(".", other), 150)
t.equal(vim.api.nvim_buf_get_mark(0, "m")[1], 42)
t.equal(vim.bo.autoread, false)
LUA
}

test_format_can_run_again_after_a_reload_that_failed() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
t.open("a.txt", { "one" })
vim.fn.writefile({}, t.fake .. ".halfway")
local broken = vim.api.nvim_create_autocmd("BufReadPost", {
  callback = function()
    error("broken on purpose")
  end,
})
t.start()
vim.cmd("checktime")
t.finish()
assert(t.said("broken on purpose"), vim.inspect(t.messages))
assert(not t.said("completed"), vim.inspect(t.messages))

vim.api.nvim_del_autocmd(broken)
vim.cmd("silent edit!") -- else Neovim refuses to write the half loaded file
t.reset()
t.start()
t.finish()
t.equal(t.messages[#t.messages], "Format: completed successfully")
LUA
}

test_format_keeps_text_saved_while_it_runs() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
t.open("a.txt", { "one" })
t.start()
vim.api.nvim_buf_set_lines(0, 1, 1, false, { "saved meanwhile" })
vim.cmd("silent write")
t.finish()
assert(t.said("not reloaded"), vim.inspect(t.messages))
vim.cmd("checktime") -- must not bring the text of the formatter in either
t.equal(t.lines(), "one|saved meanwhile")

-- Without a change by the formatter there is nothing to warn about.
t.open("b.txt", { "one" })
t.reset()
vim.fn.writefile({}, t.fake .. ".idle")
t.start()
vim.api.nvim_buf_set_lines(0, 1, 1, false, { "saved meanwhile" })
vim.cmd("silent write")
t.finish()
t.equal(t.messages[#t.messages], "Format: completed successfully")
t.equal(vim.bo.modified, false)
LUA
}

test_format_runs_once_at_a_time() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
require("fixy").enable_auto() -- formats after every write, and :Format writes the file
t.open("a.txt", { "one" })
t.start()
vim.cmd("Format")
assert(t.said("already running"), vim.inspect(t.messages))
t.finish()
vim.wait(300, function()
  return t.runs() > 1
end, 10)
t.equal(t.runs(), 1)
t.equal(t.lines(), "one|formatted")

t.reset()
t.start()
t.finish()
t.equal(t.lines(), "one|formatted|formatted")
LUA
}

test_format_reports_a_missing_formatter() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
t.open("a.txt", { "one" })
local dotfiles = vim.g.dotfiles
vim.g.dotfiles = "/nonexistent"
vim.cmd("Format")
assert(t.said("Format failed"), vim.inspect(t.messages))
vim.g.dotfiles = dotfiles
t.start()
t.finish()
t.equal(t.lines(), "one|formatted")
t.equal(vim.bo.autoread, nil)
LUA
}

test_format_survives_a_closed_buffer() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
for _, command in ipairs({ "bdelete", "bwipeout" }) do
  t.reset()
  local buf = t.open(command .. ".txt", { "one" })
  t.start()
  vim.cmd("enew")
  vim.cmd[command](buf)
  t.finish()
  t.equal(t.messages[#t.messages], "Format: completed successfully")
  vim.cmd.edit(command .. ".txt")
  t.equal(t.lines(), "one|formatted")
  t.equal(vim.b._fixy_formatting, nil)
end
LUA
}

test_format_leaves_other_buffers_alone() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
local a = t.open("a.txt", { "one" })
t.start()
local b = t.open("b.txt", { "other" })
vim.api.nvim_buf_set_lines(b, 1, 1, false, { "unsaved" })
t.finish()
t.equal(vim.api.nvim_get_current_buf(), b)
t.equal(t.lines(b), "other|unsaved")
t.equal(vim.bo[b].modified, true)
t.equal(t.lines(a), "one|formatted")
LUA
}

test_format_stops_when_the_file_cannot_be_written() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
t.open("a.txt", { "one" })
vim.bo.readonly = true
vim.api.nvim_buf_set_lines(0, 1, 1, false, { "unsaved" })
vim.cmd("Format")
vim.wait(300, t.started, 10)
t.equal(t.started(), false)
t.equal(t.lines(), "one|unsaved")
assert(t.said("E45"), vim.inspect(t.messages))
vim.bo.readonly = false
t.start()
t.finish()
LUA
}

test_format_refuses_buffers_without_a_file() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
for _, buftype in ipairs({ "", "nofile" }) do
  vim.cmd("enew!")
  vim.bo.buftype = buftype
  if buftype ~= "" then
    vim.api.nvim_buf_set_name(0, "scratch")
  end
  t.messages = {}
  vim.cmd("Format")
  vim.wait(300, t.started, 10)
  t.equal(t.started(), false)
  assert(t.said("no file"), vim.inspect(t.messages))
end
LUA
}

test_format_reports_a_failure_and_shows_what_is_on_disk() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
t.open("a.txt", { "one" })
vim.fn.writefile({ "3" }, t.fake .. ".status")
t.start()
t.finish()
assert(t.said("formatter complaint"), vim.inspect(t.messages))
t.equal(t.lines(), "one|formatted")
LUA
}

test_formatjson_leaves_invalid_json_alone() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { '{"a": 1,}', "keep me" })
vim.cmd("FormatJSON")
t.equal(t.lines(), '{"a": 1,}|keep me')
assert(t.said("line 1 column"), vim.inspect(t.messages))
LUA
}

test_formatjson_indents_and_keeps_non_ascii_text() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/format.lua")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { '{"n":"é"}' })
vim.cmd("FormatJSON")
t.equal(t.lines(), '{|    "n": "é"|}')
LUA
}

# Stands in for Telescope and records what would be searched for.
cat >"$NVIM_SANDBOX/search.lua" <<'LUA'
local M = {}
package.loaded["telescope.builtin"] = {
  grep_string = function(opts)
    M.search = opts.search
  end,
}
function M.keys(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
end
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "alpha beta", "gamma" })
return M
LUA

test_searchselection_searches_the_last_selection() {
  nvim_sandbox_config <<'LUA'
local s = dofile(vim.env.NVIM_SANDBOX .. "/search.lua")
s.keys("ggwviw<Esc>")
vim.cmd("'<,'>SearchSelection")
assert(s.search == "beta", vim.inspect(s.search))
LUA
}

test_searchselection_refuses_several_lines() {
  nvim_sandbox_config <<'LUA'
local s = dofile(vim.env.NVIM_SANDBOX .. "/search.lua")
local said
vim.notify = function(msg)
  said = msg
end
s.keys("ggVj<Esc>")
vim.cmd("'<,'>SearchSelection")
assert(s.search == nil, vim.inspect(s.search))
assert(said and said:find("one line"), vim.inspect(said))
LUA
}

test_visual_selection_is_the_current_one_in_visual_mode() {
  nvim_sandbox_config <<'LUA'
local s = dofile(vim.env.NVIM_SANDBOX .. "/search.lua")
local utils = require("utils")
assert(#utils.get_visual_selection() == 0, "nothing was selected yet")
local seen
vim.keymap.set("x", "<F2>", function()
  seen = utils.get_visual_selection()
end)
s.keys("ggviw<Esc>wviw<F2><Esc>")
assert(vim.deep_equal(seen, { "beta" }), vim.inspect(seen))
LUA
}

test_reloadconfig_restarts_and_keeps_the_open_file() {
  nvim_sandbox_exec --clean --headless \
    -c "if exists(':restart') != 2 | cquit 9 | endif" -c 'qa!' >/dev/null
  if (( $? == 9 )); then
    skip "this Neovim has no :restart"
    return 77
  fi
  nvim_sandbox_driver <<'LUA'
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
vim.fn.writefile({ "text" }, "open.txt")
local ui = driver.start({ "open.txt" })
local pid = ui.lua("return vim.fn.getpid()")
ui.lua("vim.o.scrolloff = 0; vim.keymap.set('n', 'J', 'x')")
-- The restart ends the connection, so this request gets no answer. Closing the connection here
-- could undo the command: Neovim drops what it has not run yet when a channel closes.
local answered, reason = pcall(vim.rpcrequest, ui.chan, "nvim_command", "ReloadConfig")
assert(not answered, "ReloadConfig finished without a restart")
driver.wait_for("a new Neovim process after: " .. reason, function()
  local ok, now = pcall(function()
    pcall(vim.fn.chanclose, ui.chan)
    ui.connect()
    return ui.lua("return vim.fn.getpid()")
  end)
  return ok and now ~= pid
end)
local state = ui.lua([[return {
  scrolloff = vim.o.scrolloff,
  mapping = vim.fn.maparg("J", "n"),
  file = vim.fn.expand("%:t"),
}]])
ui.stop()
assert(state.scrolloff == 8, vim.inspect(state))
assert(state.mapping ~= "x", vim.inspect(state))
if vim.fn.has("nvim-0.13") == 1 then -- :restart keeps the session since 0.13
  assert(state.file == "open.txt", vim.inspect(state))
end
LUA
}

test_reloadconfig_keeps_unsaved_changes() {
  nvim_sandbox_driver <<'LUA'
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
vim.fn.writefile({ "text" }, "open.txt")
local ui = driver.start({ "open.txt" })
local result = ui.lua([[
  local said = {}
  vim.notify = function(msg) table.insert(said, msg) end
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
  vim.cmd("ReloadConfig")
  return { said = table.concat(said, "\n"), line = vim.fn.getline(1) }
]])
ui.stop()
assert(result.line == "unsaved", vim.inspect(result))
assert(result.said:find("Restart failed", 1, true), vim.inspect(result))
LUA
}

# Records notifications, and compares values.
cat >"$NVIM_SANDBOX/said.lua" <<'LUA'
local M = { messages = {} }
vim.notify = function(msg)
  table.insert(M.messages, msg)
end
function M.said(text)
  return table.concat(M.messages, "\n"):find(text, 1, true) ~= nil
end
function M.equal(actual, expected)
  local message = "expected " .. vim.inspect(expected) .. ", got " .. vim.inspect(actual)
  assert(vim.deep_equal(actual, expected), message)
end
return M
LUA

test_bufonly_keeps_unsaved_changes_and_running_terminals() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
local function open(name)
  vim.cmd.edit(name)
  return vim.api.nvim_get_current_buf()
end
local unsaved = open("unsaved.txt")
vim.api.nvim_buf_set_lines(unsaved, 0, -1, false, { "typed" })
vim.cmd("edit term://cat")
local terminal = vim.api.nvim_get_current_buf()
local saved = { open("a.txt"), open("b.txt") }
local current = open("c.txt")
vim.cmd("BufOnly")
local listed = vim.tbl_filter(function(buf)
  return vim.bo[buf].buflisted
end, vim.api.nvim_list_bufs())
t.equal(listed, { unsaved, terminal, current })
assert(#saved == 2 and t.said("kept 2"), vim.inspect(t.messages))
LUA
}

test_bufclean_passes_over_running_terminals() {
  nvim_sandbox_config <<'LUA'
vim.cmd("edit term://cat")
local terminal = vim.api.nvim_get_current_buf()
vim.cmd.edit("a.txt")
local saved = vim.api.nvim_get_current_buf()
vim.cmd("BufClean")
assert(vim.api.nvim_buf_is_valid(terminal), "the terminal was closed")
assert(not vim.api.nvim_buf_is_loaded(saved), "a.txt is still open")
LUA
}

test_diffsaved_can_be_repeated() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
vim.fn.writefile({ "one", "two" }, "diff.txt")
vim.cmd.edit("diff.txt")
local file_win = vim.api.nvim_get_current_win()
vim.api.nvim_buf_set_lines(0, 0, 1, false, { "ONE" })

-- The windows that take part in the diff, with the text each one shows
local function compared()
  local shown = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    assert(vim.wo[win].diff, "a window that is not part of the diff")
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
    table.insert(shown, table.concat(lines, "|"))
  end
  table.sort(shown)
  return shown
end

vim.cmd("DiffSaved")
t.equal(compared(), { "ONE|two", "one|two" })
vim.cmd("DiffSaved") -- from the window with the saved version
t.equal(compared(), { "ONE|two", "one|two" })
vim.api.nvim_set_current_win(file_win)
vim.cmd("silent write")
vim.api.nvim_buf_set_lines(0, 1, 2, false, { "TWO" })
vim.cmd("DiffSaved")
t.equal(compared(), { "ONE|TWO", "ONE|two" })
LUA
}

test_diffsaved_moves_on_to_another_file() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
vim.fn.writefile({ "first" }, "first.txt")
vim.fn.writefile({ "second" }, "second.txt")
vim.cmd.edit("first.txt")
local first_win = vim.api.nvim_get_current_win()
vim.cmd("DiffSaved")
vim.api.nvim_set_current_win(first_win)
vim.cmd("split second.txt")
vim.cmd("DiffSaved")
t.equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "second" })
t.equal(vim.wo[first_win].diff, false)
LUA
}

test_diffsaved_needs_a_saved_file() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
vim.cmd("DiffSaved")
t.equal(#vim.api.nvim_list_wins(), 1)
t.equal(vim.wo.diff, false)
assert(t.said("no saved file"), vim.inspect(t.messages))
LUA
}

test_messages_can_be_repeated() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
local function text()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end
vim.cmd("echomsg 'first message' | Messages")
local buf = vim.api.nvim_get_current_buf()
assert(text():find("first message", 1, true), text())
vim.cmd("new | echomsg 'second message' | Messages")
t.equal(vim.api.nvim_get_current_buf(), buf)
assert(text():find("second message", 1, true), text())
LUA
}

test_projectroot_accepts_special_characters() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
local start = vim.fn.getcwd()
for _, name in ipairs({ "100% done", "a#b" }) do
  local dir = start .. "/" .. name
  vim.fn.mkdir(dir .. "/src", "p")
  vim.fn.writefile({}, dir .. "/Makefile")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/src/file.txt"))
  vim.cmd("ProjectRoot")
  t.equal(vim.fn.getcwd(), dir)
end
LUA
}

test_diagnosticstoggle_follows_the_real_state() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
vim.diagnostic.enable(false)
vim.cmd("DiagnosticsToggle")
t.equal(vim.diagnostic.is_enabled(), true)
vim.cmd("DiagnosticsToggle")
t.equal(vim.diagnostic.is_enabled(), false)
LUA
}

test_removetrailingwhitespace_keeps_the_search_pattern() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one  ", "two\t", "three" })
vim.fn.setreg("/", "two")
vim.cmd("RemoveTrailingWhitespace")
t.equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "one", "two", "three" })
t.equal(vim.fn.getreg("/"), "two")
LUA
}

test_tabstospaces_keeps_the_columns() {
  nvim_sandbox_config <<'LUA'
local t = dofile(vim.env.NVIM_SANDBOX .. "/said.lua")
vim.bo.tabstop = 4
vim.bo.expandtab = false
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "ab\tc", "\tindented", "none" })
vim.cmd("TabsToSpaces")
t.equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "ab  c", "    indented", "none" })
LUA
}

# Stands in for mason.nvim: one package, and a refresh() with a given result.
cat >"$NVIM_SANDBOX/mason.lua" <<'LUA'
local M = { installed = {} }
local package_ = { name = "tool" }
function package_:get_latest_version()
  return "2"
end
function package_:get_installed_version()
  return "1"
end
package.loaded["mason-registry"] = {
  refresh = function()
    return unpack(M.refresh_result)
  end,
  get_installed_packages = function()
    return M.packages or { package_ }
  end,
}
package.loaded["mason.api.command"] = {
  MasonInstall = function(names)
    vim.list_extend(M.installed, names)
  end,
}
return M
LUA

test_masonupgradeall_upgrades_outdated_packages() {
  nvim_sandbox_config <<'LUA'
local mason = dofile(vim.env.NVIM_SANDBOX .. "/mason.lua")
mason.refresh_result = { true, {} }
vim.cmd("MasonUpgradeAll")
assert(vim.deep_equal(mason.installed, { "tool" }), vim.inspect(mason.installed))
LUA
}

test_masonupgradeall_fails_when_the_registry_cannot_be_refreshed() {
  local output rc
  cat >"$NVIM_SANDBOX/refresh.lua" <<'LUA'
local mason = dofile(vim.env.NVIM_SANDBOX .. "/mason.lua")
mason.refresh_result = { false, "no network" }
mason.packages = {}
vim.cmd("MasonUpgradeAll")
LUA
  output="$(nvim_sandbox_exec --headless -c "luafile $NVIM_SANDBOX/refresh.lua" -c 'qa!')"
  rc=$?
  assert_equals "$rc" 1 "exit status" || return 1
  assert_contains "$output" "no network" || return 1
  assert_not_contains "$output" "up to date"
}

test_ai_commands_exist_only_where_codecompanion_loads() {
  local machine
  for machine in personal acme; do
    nvim_sandbox_config --cmd "let g:work_machine_type = '$machine'" <<'LUA' || return 1
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" }) -- lazy.nvim sends it after startup
local names = vim.tbl_filter(function(name)
  return vim.startswith(name, "AI")
end, vim.tbl_keys(vim.api.nvim_get_commands({})))
if vim.g.work_machine_type == "personal" then
  assert(vim.tbl_contains(names, "AIModel"), "no AI commands: " .. vim.inspect(names))
else
  assert(vim.g.work_profile == "acme", "not a work machine: " .. tostring(vim.g.work_profile))
  assert(#names == 0, "commands without their plugin: " .. vim.inspect(names))
end
LUA
  done
}

test_tab_line_commands_come_only_from_the_plugin() {
  nvim_sandbox_config <<'LUA'
-- The sandbox has no bufferline.nvim, so none of its commands may exist here.
local names = vim.fn.getcompletion("BufferLine", "command")
assert(#names == 0, "commands without their plugin: " .. vim.inspect(names))
LUA
}

run_test_functions
run_tests
