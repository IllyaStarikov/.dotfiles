#!/usr/bin/env zsh
# Behavior of src/neovim/fixy.lua: formatting a buffer must not lose text or undo history.
#
# Each case runs in its own `nvim --clean` that loads only fixy.lua, with a stub in place of the
# fixy script. It needs no plugins and no network.

source "${0:A:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_probe.zsh"

if ! command -v nvim >/dev/null 2>&1; then
  print "SKIP: nvim is not installed"
  exit 77
fi

SANDBOX="$(mktemp -d "${TEST_TMP_DIR:A}/nvim_fixy.XXXXXX")" || exit 1
trap 'rm -rf "$SANDBOX"' EXIT
export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export STUB_ROOT="$SANDBOX/dotfiles"
mkdir -p "$HOME" "$STUB_ROOT/src/scripts"

# The stub formats "a=1" as "a = 1". STUB_GATE names a file it waits for before it does so, which
# lets a case act while the formatter runs. In the mode "steps" it waits for "$STUB_GATE.2" to
# write the file a second time, as "a = 1;", and for "$STUB_GATE.3" to end.
stand_in "$STUB_ROOT/src/scripts/fixy" <<'SH'
echo "$1" >>"$STUB_LOG"
if [ "$STUB_MODE" = hang ]; then exec sleep 30; fi
while [ -n "$STUB_GATE" ] && [ ! -e "$STUB_GATE" ]; do sleep 0.02; done
case "$STUB_MODE" in
  noop) exit ;;
  fail) echo "stub error" >&2; exit 3 ;;
esac
sed 's/ *= */ = /' "$1" >"$1.tmp" && mv "$1.tmp" "$1"
if [ "$STUB_MODE" = partial ]; then exit 1; fi
if [ "$STUB_MODE" = partial-hang ]; then exec sleep 30; fi
if [ "$STUB_MODE" = steps ]; then
  while [ ! -e "$STUB_GATE.2" ]; do sleep 0.02; done
  sed 's/$/;/' "$1" >"$1.tmp" && mv "$1.tmp" "$1"
  while [ ! -e "$STUB_GATE.3" ]; do sleep 0.02; done
fi
SH

cat >"$SANDBOX/harness.lua" <<'LUA'
vim.g.dotfiles = vim.env.STUB_ROOT
vim.o.swapfile = false
local dir = vim.env.CASE_DIR
vim.env.STUB_LOG = dir .. "/log"
vim.fn.writefile({}, vim.env.STUB_LOG)
vim.cmd.cd(dir)

notices = {}
vim.notify = function(msg)
  table.insert(notices, msg)
end
notify = vim.notify

package.path = vim.env.DOTFILES_DIR .. "/src/neovim/?.lua;" .. package.path
fixy = dofile(vim.env.DOTFILES_DIR .. "/src/neovim/fixy.lua")

function edit(name, lines)
  vim.fn.writefile(lines, name)
  vim.cmd("silent edit " .. name)
  return vim.api.nvim_get_current_buf()
end

function text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf or 0, 0, -1, false), "|")
end

function disk(name)
  return table.concat(vim.fn.readfile(name), "|")
end

function append(line)
  vim.api.nvim_buf_set_lines(0, -1, -1, false, { line })
end

function undo()
  vim.cmd("silent undo")
  return text()
end

-- The cursor and scroll position of every window, and the column that j and k aim for
function views()
  return vim.tbl_map(function(win)
    return vim.api.nvim_win_call(win, vim.fn.winsaveview)
  end, vim.api.nvim_tabpage_list_wins(0))
end

function jobs_started()
  return #vim.fn.readfile(vim.env.STUB_LOG)
end

function wait_for(what, condition)
  if not vim.wait(10000, condition, 10) then
    error("timed out waiting for " .. what, 0)
  end
end

function wait_idle(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  wait_for("the format to end", function()
    return not vim.b[buf]._fixy_formatting
  end)
end

-- Hold the formatter back until open_gate(). Returns once it is running.
function format_gated(gate)
  vim.env.STUB_GATE = dir .. "/" .. (gate or "gate")
  local before = jobs_started()
  fixy.format_buffer()
  wait_for("the formatter to start", function()
    return jobs_started() > before
  end)
end

function open_gate(gate)
  vim.fn.writefile({}, dir .. "/" .. (gate or "gate"))
end

-- Run a format that writes the file twice, and call after_write() each time.
function format_in_steps(after_write)
  vim.env.STUB_MODE = "steps"
  local name = vim.api.nvim_buf_get_name(0)
  format_gated()
  for step, gate in ipairs({ "gate", "gate.2" }) do
    local before = disk(name)
    open_gate(gate)
    wait_for("step " .. step, function()
      return vim.uv.fs_stat(name) and disk(name) ~= before
    end)
    after_write()
  end
  open_gate("gate.3")
  wait_idle()
end

-- Another program changes the file. The time makes the change visible on every file system.
function change_outside(name, lines)
  vim.fn.writefile(lines, name)
  local later = os.time() + 10
  vim.uv.fs_utime(name, later, later)
end

-- This file runs before the end of the startup, where setting an option triggers no OptionSet.
-- The file watcher of Neovim 0.13 needs that event.
vim.api.nvim_create_autocmd("VimEnter", {
  callback = vim.schedule_wrap(function()
    local ok, result = pcall(dofile, dir .. "/case.lua")
    vim.fn.writefile({ (ok and "" or "error: ") .. tostring(result) }, dir .. "/result")
    vim.cmd("qa!")
  end),
})
LUA

test_unsaved_edit_is_saved_and_formatted() {
  probe <<'LUA'
edit("f", { "a=1" })
append("b=2")
fixy.format_buffer()
wait_idle()
return text() .. " disk=" .. disk("f") .. " modified=" .. tostring(vim.bo.modified)
LUA
  assert_equals "$REPLY" "a = 1|b = 2 disk=a = 1|b = 2 modified=false"
}

test_undo_reverts_the_format_then_the_earlier_edit() {
  probe <<'LUA'
edit("f", { "a=1" })
append("b=2")
vim.cmd("silent write")
fixy.format_buffer()
wait_idle()
return text() .. " / " .. undo() .. " / " .. undo()
LUA
  assert_equals "$REPLY" "a = 1|b = 2 / a=1|b=2 / a=1"
}

# Neovim 0.13 loads a file 100 ms after it changed, which is soon enough to see it half formatted.
test_a_format_in_several_steps_is_one_undo_step() {
  probe <<'LUA'
edit("f", { "a=1" })
append("b=2")
vim.cmd("silent write")
format_in_steps(function()
  vim.wait(300, function()
    return text() ~= "a=1|b=2"
  end, 10)
end)
return text() .. " / " .. undo() .. " / " .. undo()
LUA
  assert_equals "$REPLY" "a = 1;|b = 2; / a=1|b=2 / a=1"
}

# autocmds.lua runs :checktime when Neovim gets the focus and when the cursor rests.
test_a_check_for_changes_during_the_format_does_not_split_it() {
  probe <<'LUA'
local lines = {}
for i = 1, 200 do
  lines[i] = "a=" .. i
end
edit("f", lines)
vim.cmd("split")
vim.api.nvim_win_set_cursor(0, { 150, 1 })
vim.cmd("wincmd p")
vim.api.nvim_win_set_cursor(0, { 60, 1 })
vim.cmd("normal! zb$")
vim.api.nvim_buf_set_mark(0, "m", 42, 1, {})
local before = views()
local during = {}
format_in_steps(function()
  vim.cmd("checktime")
  table.insert(during, vim.fn.getline(1))
end)
return ("during: %s, after: %s, same views=%s mark=%d modified=%s, undone: %s"):format(
  table.concat(during, " "),
  vim.fn.getline(1),
  vim.deep_equal(views(), before),
  vim.api.nvim_buf_get_mark(0, "m")[1],
  vim.bo.modified,
  vim.split(undo(), "|")[1]
)
LUA
  assert_equals "$REPLY" \
    "during: a=1 a=1, after: a = 1;, same views=true mark=42 modified=false, undone: a=1"
}

# There is nothing to load then, and the buffer has the only copy.
test_a_check_while_the_file_is_missing_loses_no_text() {
  probe <<'LUA'
local buf = edit("f", { "a=1" })
vim.env.STUB_MODE = "noop"
format_gated()
vim.fn.delete("f")
vim.cmd("checktime")
open_gate()
wait_idle(buf)
return text()
LUA
  assert_equals "$REPLY" "a=1"
}

test_changes_by_other_programs_are_loaded_again_after_a_format() {
  probe <<'LUA'
edit("f", { "a=1" })
format_in_steps(function()
  vim.cmd("checktime")
end)
vim.wait(10) -- the file watcher of Neovim 0.13 starts with the next turn of the event loop
change_outside("f", { "outside" })
if vim.fn.has("nvim-0.13") == 0 then
  vim.cmd("checktime")
end
wait_for("the change by another program", function()
  return text() == "outside"
end)
return "loaded"
LUA
  assert_equals "$REPLY" "loaded"
}

# A buffer without 'autoread' shows the result as well, because the format was asked for.
test_a_format_keeps_the_autoread_option_of_the_buffer() {
  probe <<'LUA'
local result = {}
for i, value in ipairs({ "unset", true, false }) do
  edit("f" .. i, { "a=1" })
  if value ~= "unset" then
    vim.bo.autoread = value
  end
  fixy.format_buffer()
  wait_idle()
  table.insert(result, ("%s: %s %s"):format(value, vim.bo.autoread, text()))
end
return table.concat(result, ", ")
LUA
  assert_equals "$REPLY" "unset: nil a = 1, true: true a = 1, false: false a = 1"
}

test_text_typed_during_the_format_survives() {
  probe <<'LUA'
local buf = edit("f", { "a=1" })
format_gated()
append("typed")
open_gate()
wait_idle(buf)
return text() .. " modified=" .. tostring(vim.bo.modified) .. " notices=" .. #notices
LUA
  assert_equals "$REPLY" "a=1|typed modified=true notices=1"
}

# The formatter read the file before the second save and writes it afterwards. The buffer then
# holds the only copy of that edit, so it has to count as modified or autoread would drop it.
test_text_saved_during_the_format_survives() {
  probe <<'LUA'
vim.o.autoread = true
local buf = edit("f", { "a=1" })
local stale = vim.env.CASE_DIR .. "/stale"
vim.fn.writefile({ "a = 1" }, stale)
format_gated()
append("typed")
vim.cmd("silent write")
vim.uv.fs_copyfile(stale, vim.env.CASE_DIR .. "/f")
open_gate()
wait_idle(buf)
local modified = vim.bo.modified
return text() .. " modified=" .. tostring(modified) .. " notices=" .. #notices
LUA
  assert_equals "$REPLY" "a=1|typed modified=true notices=1"
}

test_typing_while_nothing_changes_on_disk_is_not_reported() {
  probe <<'LUA'
vim.env.STUB_MODE = "noop"
local buf = edit("f", { "a=1" })
format_gated()
append("typed")
open_gate()
wait_idle(buf)
return text() .. " notices=" .. #notices
LUA
  assert_equals "$REPLY" "a=1|typed notices=0"
}

test_marks_and_every_window_keep_their_place() {
  probe <<'LUA'
local lines = {}
for i = 1, 200 do
  lines[i] = "a=" .. i
end
edit("f", lines)
vim.cmd("split")
vim.api.nvim_win_set_cursor(0, { 150, 1 })
vim.cmd("wincmd p")
vim.api.nvim_win_set_cursor(0, { 60, 1 })
vim.cmd("normal! $")
vim.api.nvim_buf_set_mark(0, "m", 42, 1, {})
local before = views()
fixy.format_buffer()
wait_idle()
local mark = vim.api.nvim_buf_get_mark(0, "m")[1]
local same = vim.deep_equal(views(), before)
return ("same views=%s mark=%d %s"):format(same, mark, vim.fn.getline(1))
LUA
  assert_equals "$REPLY" "same views=true mark=42 a = 1"
}

test_format_ends_in_a_buffer_that_is_no_longer_current() {
  probe <<'LUA'
local first = edit("f", { "a=1" })
format_gated()
edit("g", { "other" })
append("unsaved")
open_gate()
wait_idle(first)
return text(first) .. " / " .. text() .. " modified=" .. tostring(vim.bo.modified)
LUA
  assert_equals "$REPLY" "a = 1 / other|unsaved modified=true"
}

test_a_format_without_changes_leaves_no_state_behind() {
  probe <<'LUA'
vim.env.STUB_MODE = "noop"
edit("f", { "a = 1" })
fixy.format_buffer()
local during = vim.notify == notify
wait_idle()
fixy.format_buffer()
wait_idle()
return ("same notify=%s,%s jobs=%d"):format(during, vim.notify == notify, jobs_started())
LUA
  assert_equals "$REPLY" "same notify=true,true jobs=2"
}

# The formatter writes the second file as well, with the text that it had.
test_the_optional_notice_is_only_for_a_format_that_changed_the_text() {
  probe <<'LUA'
fixy.setup({ notifications = true })
local result = {}
for name, line in vim.spairs({ f = "a=1", g = "a = 1" }) do
  edit(name, { line })
  notices = {}
  fixy.format_buffer()
  wait_idle()
  table.insert(result, ("%s: %s"):format(line, table.concat(notices, "; ")))
end
return table.concat(result, ", ")
LUA
  assert_equals "$REPLY" "a=1: Formatted with fixy, a = 1: "
}

test_overlapping_formats_of_two_buffers() {
  probe <<'LUA'
local first = edit("f", { "a=1" })
format_gated("gate1")
local second = edit("g", { "b=2" })
format_gated("gate2")
open_gate("gate1")
wait_idle(first)
local busy = tostring(vim.b[second]._fixy_formatting)
open_gate("gate2")
wait_idle(second)
return ("%s / %s second busy=%s same notify=%s"):format(
  text(first), text(second), busy, vim.notify == notify)
LUA
  assert_equals "$REPLY" "a = 1 / b = 2 second busy=true same notify=true"
}

# autocmds.lua announces a reload unless the buffer carries this flag.
test_the_reload_happens_while_the_buffer_is_flagged() {
  probe <<'LUA'
local buf = edit("f", { "a=1" })
local flagged = {}
vim.api.nvim_create_autocmd("FileChangedShellPost", {
  callback = function(args)
    table.insert(flagged, tostring(vim.b[args.buf]._fixy_formatting))
  end,
})
fixy.format_buffer()
wait_idle()
vim.cmd("checktime")
return table.concat(flagged, ",")
LUA
  assert_equals "$REPLY" "true"
}

test_auto_format_runs_one_job_per_format() {
  probe <<'LUA'
edit("f", { "a=1" })
fixy.enable_auto()
append("b=2")
vim.cmd("Fixy")
wait_idle()
local after_command = jobs_started()
append("c=3")
vim.cmd("silent write")
wait_idle()
return ("%d,%d %s"):format(after_command, jobs_started(), text())
LUA
  assert_equals "$REPLY" "1,2 a = 1|b = 2|c = 3"
}

test_a_buffer_that_cannot_be_saved_is_not_formatted() {
  probe <<'LUA'
edit("f", { "a=1" })
append("b=2")
vim.bo.readonly = true
fixy.format_buffer()
return ("%s modified=%s jobs=%d notices=%d flag=%s"):format(
  text(), vim.bo.modified, jobs_started(), #notices, vim.b._fixy_formatting)
LUA
  assert_equals "$REPLY" "a=1|b=2 modified=true jobs=0 notices=1 flag=nil"
}

# Saving a buffer such as oil's file list carries out the edits made in it.
test_a_special_buffer_is_neither_saved_nor_formatted() {
  probe <<'LUA'
local writes = 0
vim.api.nvim_create_autocmd("BufWriteCmd", {
  callback = function()
    writes = writes + 1
  end,
})
vim.cmd("silent edit list")
vim.bo.buftype = "acwrite"
append("rename me")
fixy.format_buffer()
return ("writes=%d started=%s"):format(writes, vim.b._fixy_formatting)
LUA
  assert_equals "$REPLY" "writes=0 started=nil"
}

test_a_failing_formatter_is_reported_and_leaves_no_state() {
  probe <<'LUA'
vim.env.STUB_MODE = "fail"
edit("f", { "a=1" })
fixy.format_buffer()
wait_idle()
table.sort(notices)
return text() .. " " .. table.concat(notices, "; ")
LUA
  assert_equals "$REPLY" \
    "a=1 Fixy error: stub error; Fixy formatting failed (exit code: 3)"
}

# jobstart() raises this error for a script whose interpreter is missing. The case raises it itself:
# after a job that could not start, Neovim 0.13.0 uses freed memory, and at times crashes.
test_a_formatter_that_does_not_start_is_reported_and_leaves_no_state() {
  probe <<'LUA'
edit("f", { "a=1" })
vim.fn.jobstart = function(cmd)
  error(('Vim:E903: Process failed to start: no such file or directory: "%s"'):format(cmd[1]), 0)
end
local ok = pcall(fixy.format_buffer)
local result = ("ok=%s flag=%s autoread=%s reported=%s"):format(
  ok, vim.b._fixy_formatting, vim.bo.autoread, vim.startswith(notices[1] or "", "Failed to start"))
vim.fn.jobstart = nil -- the next use of vim.fn looks up the real one
fixy.format_buffer()
wait_idle()
return result .. "; " .. text()
LUA
  assert_equals "$REPLY" "ok=true flag=nil autoread=nil reported=true; a = 1"
}

# fixy goes on after a step that fails, and exits 1 when the other steps have changed the file.
test_a_failed_format_still_shows_what_changed_on_disk() {
  probe <<'LUA'
vim.env.STUB_MODE = "partial"
edit("f", { "a=1" })
fixy.format_buffer()
wait_idle()
return ("%s modified=%s undo=%s; %s"):format(
  text(), vim.bo.modified, undo(), table.concat(notices, "; "))
LUA
  assert_equals "$REPLY" "a = 1 modified=false undo=a=1; Fixy formatting failed (exit code: 1)"
}

test_a_format_that_timed_out_still_shows_what_changed_on_disk() {
  probe <<'LUA'
vim.env.STUB_MODE = "partial-hang"
fixy.setup({ timeout = 1000 })
edit("f", { "a=1" })
fixy.format_buffer()
wait_idle()
return ("%s disk=%s; %s"):format(text(), disk("f"), table.concat(notices, "; "))
LUA
  assert_equals "$REPLY" "a = 1 disk=a = 1; Fixy formatting timed out"
}

test_text_typed_during_a_failed_format_survives() {
  probe <<'LUA'
vim.env.STUB_MODE = "partial"
local buf = edit("f", { "a=1" })
format_gated()
append("typed")
open_gate()
wait_idle(buf)
return ("%s modified=%s notices=%d"):format(text(), vim.bo.modified, #notices)
LUA
  assert_equals "$REPLY" "a=1|typed modified=true notices=2"
}

test_a_timeout_is_reported_once() {
  probe <<'LUA'
vim.env.STUB_MODE = "hang"
fixy.setup({ timeout = 1000 })
edit("f", { "a=1" })
fixy.format_buffer()
wait_idle()
vim.wait(200)
return table.concat(notices, "; ") .. " flag=" .. tostring(vim.b._fixy_formatting)
LUA
  assert_equals "$REPLY" "Fixy formatting timed out flag=nil"
}

test_a_buffer_wiped_during_the_format_causes_no_error() {
  probe <<'LUA'
local buf = edit("f", { "a=1" })
format_gated()
vim.cmd("enew | bwipeout " .. buf)
open_gate()
wait_for("the file to be formatted", function()
  return disk("f") == "a = 1"
end)
vim.wait(100)
edit("g", { "b=2" })
fixy.format_buffer()
wait_idle()
return text() .. " same notify=" .. tostring(vim.notify == notify)
LUA
  assert_equals "$REPLY" "b = 2 same notify=true"
}

run_test_functions
run_tests
