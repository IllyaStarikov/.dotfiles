#!/usr/bin/env zsh
# Behavior of the autocommands in src/neovim/autocmds.lua.
#
# Each case starts Neovim with only core/, keymaps/core.lua and autocmds.lua loaded (no
# plugins, no user config), triggers real events on files in a temp dir and compares the
# state that results. It needs no network, no synced plugins and no real HOME.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

if ! command -v nvim >/dev/null; then
  echo "[SKIP] nvim is not installed"
  exit 77
fi

setup_test
describe "Neovim autocommand behavior"

readonly WORK="${TEST_TMP_DIR:A}/autocmds"
mkdir -p "$WORK"

cat >"$WORK/init.lua" <<'LUA'
local src = vim.env.DOTFILES_DIR .. "/src/neovim"
package.path = src .. "/?.lua;" .. src .. "/?/init.lua;" .. package.path

-- core/options.lua finds the personal dictionary through this; keep it out of reach.
vim.g.dotfiles = vim.env.HOME

-- Record notifications instead of printing them.
notices = {}
vim.notify = function(msg)
  table.insert(notices, msg)
end

require("core")
require("keymaps.core")
dofile(src .. "/autocmds.lua")

function write(name, lines)
  vim.fn.writefile(type(lines) == "table" and lines or { lines }, name)
end

function edit(name, lines)
  write(name, lines)
  vim.cmd("silent edit " .. name)
end

function feed(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
end

function text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf or 0, 0, -1, false), "|")
end

-- "quickfix", "location", both, or "none", then the buftype under the cursor.
function list_windows()
  local open = {}
  for _, win in ipairs(vim.fn.getwininfo()) do
    if win.quickfix == 1 then
      table.insert(open, win.loclist == 1 and "location" or "quickfix")
    end
  end
  local focus = vim.bo.buftype == "" and "file" or vim.bo.buftype
  return (#open > 0 and table.concat(open, "+") or "none") .. " focus=" .. focus
end

-- one.txt in a window that is not current, two.txt current, both unmodified.
function split_files()
  edit("one.txt", "one")
  local one = vim.api.nvim_get_current_buf()
  write("two.txt", "two")
  vim.cmd("silent split two.txt")
  notices = {}
  return one
end

-- A help file of our own, which :lhelpgrep zyzzyva and :help probe.txt find.
function write_help_file()
  vim.fn.mkdir("doc")
  write("doc/probe.txt", { "*probe.txt*", "zyzzyva one", "zyzzyva two" })
  vim.cmd("helptags doc")
  vim.opt.runtimepath:append(vim.fn.getcwd())
end

-- huge.log, above the 50 MB from which autocmds.lua drops the undo history. In short lines: Neovim
-- needs seconds to read a single line of that size.
function write_huge_log()
  local file = assert(io.open("huge.log", "w"))
  local megabyte = (("x"):rep(63) .. "\n"):rep(16384)
  for _ = 1, 51 do
    file:write(megabyte)
  end
  file:close()
end
LUA

# Ends a Neovim that hangs. Without coreutils (stock macOS) only the runner's limit applies.
limit=()
if (( $+commands[timeout] )); then
  limit=(timeout 30)
fi

# Run the Lua chunk on stdin in a fresh Neovim and directory. $REPLY is what the
# chunk returns, or the error it raised.
probe() {
  local dir
  dir="$(mktemp -d "$WORK/case.XXXXXX")" || return 1
  mkdir -p "$dir/home" "$dir/files"
  cat >"$dir/case.lua"
  cat >"$dir/run.lua" <<'LUA'
local dir = vim.env.CASE_DIR
local ok, result = pcall(dofile, dir .. "/case.lua")
local out = assert(io.open(dir .. "/result", "w"))
out:write(ok and tostring(result) or "ERROR: " .. tostring(result))
out:close()
vim.cmd("qall!")
LUA
  (
    cd "$dir/files" || exit 1
    export HOME="$dir/home" CASE_DIR="$dir"
    export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
    export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
    unset NVIM TERM_PROGRAM DOTFILES
    "${limit[@]}" nvim --headless --clean -i NONE -u "$WORK/init.lua" \
      -c "luafile $dir/run.lua" </dev/null >"$dir/output"
  )
  if [[ -f "$dir/result" ]]; then
    REPLY="$(<"$dir/result")"
  else
    REPLY="no result; nvim printed: $(<"$dir/output")"
  fi
}

# --- Files that change on disk ------------------------------------------------

test_disk_change_keeps_unsaved_edits_in_another_window() {
  probe <<'LUA'
local one = split_files()
vim.api.nvim_buf_set_lines(one, 0, -1, false, { "unsaved work" })
write("one.txt", "changed on disk")
vim.cmd("silent! checktime")
return text(one) .. " modified=" .. tostring(vim.bo[one].modified) .. " notices=" .. #notices
LUA
  assert_equals "$REPLY" "unsaved work modified=true notices=0"
}

test_disk_change_reloads_a_clean_buffer_and_names_it() {
  probe <<'LUA'
local one = split_files()
write("one.txt", "changed on disk")
vim.cmd("silent! checktime")
return text(one) .. " / " .. table.concat(notices, "+")
LUA
  assert_equals "$REPLY" "changed on disk / Reloaded one.txt"
}

test_deleted_file_keeps_the_buffer_and_is_not_called_a_reload() {
  probe <<'LUA'
local one = split_files()
vim.fn.delete("one.txt")
local warning = vim.fn.execute("checktime")
return text(one) .. " notices=" .. #notices .. " " .. (warning:match("E%d+") or "no warning")
LUA
  assert_equals "$REPLY" "one notices=0 E211"
}

test_reload_notice_is_silent_while_the_formatter_runs() {
  probe <<'LUA'
local one = split_files()
vim.b[one]._fixy_formatting = true
write("one.txt", "formatted on disk")
vim.cmd("silent! checktime")
return text(one) .. " notices=" .. #notices
LUA
  assert_equals "$REPLY" "formatted on disk notices=0"
}

test_reload_notice_is_silenced_only_by_the_flag_of_that_buffer() {
  probe <<'LUA'
split_files()
vim.b._fixy_formatting = true -- two.txt, the current buffer
vim.g._fixy_formatting = true
write("one.txt", "changed on disk")
vim.cmd("silent! checktime")
return table.concat(notices, "+")
LUA
  assert_equals "$REPLY" "Reloaded one.txt"
}

# --- Settings that must stay in their buffer ----------------------------------

test_makefile_tabs_do_not_leak_into_later_buffers() {
  probe <<'LUA'
edit("Makefile", "all:")
local make = vim.bo.expandtab
vim.cmd("enew")
return ("make=%s global=%s next=%s"):format(make, vim.go.expandtab, vim.bo.expandtab)
LUA
  assert_equals "$REPLY" "make=false global=true next=true"
}

test_markdown_synmaxcol_does_not_leak_into_later_buffers() {
  probe <<'LUA'
local before = vim.go.synmaxcol
edit("a.md", "text")
local here = vim.bo.synmaxcol
vim.cmd("enew")
return ("md=%d global=%s next=%s"):format(
  here, vim.go.synmaxcol == before, vim.bo.synmaxcol == before)
LUA
  assert_equals "$REPLY" "md=2048 global=true next=true"
}

test_large_files_keep_their_display_settings() {
  probe <<'LUA'
local lines = vim.fn["repeat"]({ ("word "):rep(15) }, 2000) -- 150 KB of short lines
edit("big.md", lines)
local md = ("%s %d"):format(vim.wo.wrap, vim.bo.synmaxcol)
edit("big.txt", lines)
return ("md=%s txt=%s %s"):format(md, vim.wo.wrap, vim.bo.synmaxcol == vim.go.synmaxcol)
LUA
  assert_equals "$REPLY" "md=true 2048 txt=true true"
}

# --- Filetype detection -------------------------------------------------------

test_headers_get_the_filetype_of_their_content() {
  probe <<'LUA'
local seen = {}
vim.api.nvim_create_autocmd("FileType", {
  callback = function(args)
    table.insert(seen, vim.fs.basename(args.file) .. "=" .. args.match)
  end,
})
edit("cpp.h", { "namespace demo {", "class Widget {", " public:", "  int size;", "};", "}" })
edit("plain.h", { "#ifndef PLAIN_H", "int size(void);", "#endif" })
edit("main.c", "int main(void) { return 0; }")
return table.concat(seen, " ")
LUA
  assert_equals "$REPLY" "cpp.h=cpp plain.h=c main.c=c"
}

test_bazel_files_get_the_bzl_filetype() {
  probe <<'LUA'
vim.fn.mkdir("pkg")
local wrong = {}
for _, name in ipairs({
  "BUILD", "pkg/BUILD", "BUILD.bazel", "pkg/BUILD.bazel", "WORKSPACE", "pkg/WORKSPACE",
  "WORKSPACE.bazel", "pkg/WORKSPACE.bazel", "a.BUILD", "a.bzl", "a.bazel",
}) do
  edit(name, "load('x', 'y')")
  if vim.bo.filetype ~= "bzl" then
    table.insert(wrong, name .. "=" .. vim.bo.filetype)
  end
end
return #wrong == 0 and "all bzl" or table.concat(wrong, " ")
LUA
  assert_equals "$REPLY" "all bzl"
}

test_bazel_files_fire_filetype_once() {
  probe <<'LUA'
local seen = {}
vim.api.nvim_create_autocmd("FileType", {
  callback = function(args)
    table.insert(seen, vim.fs.basename(args.file) .. "=" .. args.match)
  end,
})
for _, name in ipairs({ "BUILD", "WORKSPACE.bazel", "a.BUILD", "a.bzl" }) do
  edit(name, "load('x', 'y')")
end
vim.cmd("silent edit new.bzl")
return table.concat(seen, " ")
LUA
  assert_equals "$REPLY" "BUILD=bzl WORKSPACE.bazel=bzl a.BUILD=bzl a.bzl=bzl new.bzl=bzl"
}

test_big_bazel_files_are_not_demoted_to_bigfile() {
  probe <<'LUA'
-- The same kind of detection rule that snacks.nvim registers for its bigfile feature.
vim.filetype.add({
  pattern = {
    [".*"] = {
      function(path)
        return vim.fn.getfsize(path) > 1.5 * 1024 * 1024 and "bigfile" or nil
      end,
    },
  },
})
local lines = vim.fn["repeat"]({ ("# comment "):rep(100) }, 1700)
edit("big.txt", lines)
local txt = vim.bo.filetype
edit("big.bzl", lines)
return txt .. " " .. vim.bo.filetype
LUA
  assert_equals "$REPLY" "bigfile bzl"
}

# --- Long Bazel files ---------------------------------------------------------

test_long_bazel_files_open_without_errors_and_with_cheaper_display() {
  probe <<'LUA'
local function display()
  return ("%s/%s/%s"):format(vim.wo.foldmethod, vim.wo.cursorline, vim.wo.relativenumber)
end
vim.o.cursorline, vim.o.relativenumber = true, true
edit("short.bzl", vim.fn["repeat"]({ "x = 1" }, 20000))
local short = display()
vim.v.errmsg = ""
edit("BUILD", vim.fn["repeat"]({ "x = 1" }, 20001))
local long = display()
vim.wait(100, function() return vim.v.errmsg ~= "" end, 5)
return ("%s %s ft=%s err=[%s]"):format(short, long, vim.bo.filetype, vim.v.errmsg)
LUA
  assert_equals "$REPLY" "expr/true/true manual/false/false ft=bzl err=[]"
}

test_long_bazel_files_leave_global_options_alone() {
  probe <<'LUA'
local function globals()
  local values = {}
  for _, name in ipairs({ "maxmempattern", "redrawtime", "backup", "writebackup", "undolevels" }) do
    table.insert(values, name .. "=" .. tostring(vim.go[name]))
  end
  return table.concat(values, " ")
end
vim.o.writebackup = true
local before = globals()
edit("long.bzl", vim.fn["repeat"]({ "x = 1" }, 20001))
local after = globals()
return after == before and "unchanged" or after
LUA
  assert_equals "$REPLY" "unchanged"
}

test_opening_a_bazel_file_starts_no_process() {
  probe <<'LUA'
local started = {}
for owner, names in pairs({
  [vim.fn] = { "system", "systemlist", "jobstart" },
  [vim] = { "system" },
  [io] = { "popen" },
  [os] = { "execute" },
}) do
  for _, name in ipairs(names) do
    local original = owner[name]
    owner[name] = function(cmd, ...)
      table.insert(started, name .. " " .. vim.inspect(cmd))
      return original(cmd, ...)
    end
  end
end
edit("BUILD", "load('x', 'y')")
return #started == 0 and "none" or table.concat(started, ", ")
LUA
  assert_equals "$REPLY" "none"
}

test_reading_a_long_bazel_file_into_a_buffer_leaves_that_buffer_alone() {
  probe <<'LUA'
write("long.bzl", vim.fn["repeat"]({ "x = 1" }, 20001))
edit("notes.txt", "notes")
vim.cmd("silent read long.bzl")
return vim.bo.filetype .. " " .. vim.wo.foldmethod
LUA
  assert_equals "$REPLY" "text expr"
}

# --- Very large files ---------------------------------------------------------

test_very_large_files_change_only_their_own_buffer_and_window() {
  probe <<'LUA'
write_huge_log()
vim.o.relativenumber, vim.o.cursorline = true, true
local undoreload, undolevels = vim.go.undoreload, vim.go.undolevels
vim.cmd("silent edit huge.log")
local huge = ("undo=%d rnu=%s cul=%s"):format(
  vim.bo.undolevels, vim.wo.relativenumber, vim.wo.cursorline)
vim.cmd("enew")
return ("%s next: undoreload=%s undolevels=%s rnu=%s"):format(
  huge, vim.go.undoreload == undoreload, vim.go.undolevels == undolevels, vim.wo.relativenumber)
LUA
  assert_equals "$REPLY" \
    "undo=-1 rnu=false cul=false next: undoreload=true undolevels=true rnu=true"
}

test_reload_can_be_undone_after_a_very_large_file_was_open() {
  probe <<'LUA'
write_huge_log()
vim.cmd("silent edit huge.log")
edit("a.txt", "version 1")
write("a.txt", "version two")
vim.cmd("silent! checktime")
local reloaded = text()
vim.cmd("silent undo")
return reloaded .. " / " .. text()
LUA
  assert_equals "$REPLY" "version two / version 1"
}

# --- Treesitter and extmarks --------------------------------------------------

test_tsreset_without_a_parser_warns_in_one_line() {
  probe <<'LUA'
vim.v.errmsg = ""
vim.cmd("TSReset")
vim.wait(2000, function() return #notices > 0 or vim.v.errmsg ~= "" end, 5)
return ("%s err=[%s]"):format(table.concat(notices, "+"), vim.v.errmsg)
LUA
  assert_equals "$REPLY" "No treesitter parser for this buffer err=[]"
}

test_tsreset_restarts_highlighting() {
  probe <<'LUA'
edit("a.lua", "local a = 1")
vim.treesitter.start()
local first = vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()]
vim.cmd("TSReset")
vim.wait(2000, function() return #notices > 0 end, 5)
local second = vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()]
return ("%s restarted=%s"):format(notices[1], second ~= nil and second ~= first)
LUA
  assert_equals "$REPLY" "Treesitter reset for current buffer restarted=true"
}

test_tsreset_ignores_a_buffer_that_is_gone() {
  probe <<'LUA'
edit("a.lua", "local a = 1")
vim.v.errmsg = ""
vim.cmd("TSReset")
vim.cmd("bwipeout!")
vim.wait(300, function() return #notices > 0 or vim.v.errmsg ~= "" end, 5)
return ("notices=%d err=[%s]"):format(#notices, vim.v.errmsg)
LUA
  assert_equals "$REPLY" "notices=0 err=[]"
}

test_extmarks_can_be_set_without_options() {
  probe <<'LUA'
local ns = vim.api.nvim_create_namespace("probe")
local id = vim.api.nvim_buf_set_extmark(0, ns, 0, 0)
return vim.inspect(vim.api.nvim_buf_get_extmark_by_id(0, ns, id, {}))
LUA
  assert_equals "$REPLY" "{ 0, 0 }"
}

test_extmark_errors_read_as_they_do_without_the_guard() {
  probe <<'LUA'
local ns = vim.api.nvim_create_namespace("probe")
local _, line = pcall(vim.api.nvim_buf_set_extmark, 0, ns, 9999, 0, {})
local column = pcall(vim.api.nvim_buf_set_extmark, 0, ns, 0, 9999, {})
return ("%s / column ignored=%s"):format(line, column)
LUA
  assert_equals "$REPLY" "Invalid 'line': out of range / column ignored=true"
}

# --- Templates for new files --------------------------------------------------

test_new_file_template_is_saved_by_commands_that_write_only_changes() {
  probe <<'LUA'
vim.cmd("silent split new.sh")
local modified = vim.bo.modified
vim.wait(50)
vim.cmd("silent xit")
local first = vim.fn.filereadable("new.sh") == 1 and vim.fn.readfile("new.sh")[1] or "no file"
return ("%s %s"):format(modified, first)
LUA
  assert_equals "$REPLY" "true #!/bin/bash"
}

test_new_file_template_written_at_once_stays_unmodified() {
  probe <<'LUA'
vim.cmd("silent edit new.py | silent write")
vim.wait(50)
return tostring(vim.bo.modified)
LUA
  assert_equals "$REPLY" "false"
}

test_new_file_template_does_not_touch_the_next_buffer() {
  probe <<'LUA'
write("plain.txt", "saved")
vim.cmd("silent edit new.py | silent edit plain.txt")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
vim.wait(50)
return text() .. " modified=" .. tostring(vim.bo.modified)
LUA
  assert_equals "$REPLY" "unsaved modified=true"
}

test_new_file_template_loads_the_snacks_modules_that_wait_for_a_read() {
  probe <<'LUA'
-- snacks.nvim enables its indent guides from an autocommand like this one.
local loads, reads = 0, 0
vim.api.nvim_create_autocmd("BufReadPost", {
  group = vim.api.nvim_create_augroup("snacks", { clear = true }),
  once = true,
  callback = function() loads = loads + 1 end,
})
vim.api.nvim_create_autocmd("BufReadPost", { callback = function() reads = reads + 1 end })
vim.cmd("silent edit a.py | silent edit b.py")
vim.wait(1000, function() return loads > 0 end, 5)
vim.wait(20)
return ("snacks=%d others=%d"):format(loads, reads)
LUA
  assert_equals "$REPLY" "snacks=1 others=0"
}

test_new_file_template_is_part_of_filetype_detection() {
  probe <<'LUA'
-- With this option, set in core/options.lua, every .tex file is "tex". Without it the content
-- decides, and an empty file is "plaintex".
vim.g.tex_flavor = nil
vim.cmd("silent edit a.tex")
return vim.bo.filetype
LUA
  assert_equals "$REPLY" "tex"
}

# Write the template of each named new file below $TEMPLATES, a new directory.
write_templates() {
  TEMPLATES="$(mktemp -d "$WORK/templates.XXXXXX")" || return 1
  export TEMPLATES TEMPLATE_NAMES="$*"
  probe <<'LUA'
for name in vim.env.TEMPLATE_NAMES:gmatch("%S+") do
  vim.cmd("silent edit " .. vim.env.TEMPLATES .. "/" .. name .. " | silent write")
end
return "written"
LUA
  assert_equals "$REPLY" "written"
}

# $REPLY is each line of the file that contains the text, without its indent, joined by "|".
lines_with() {
  REPLY="$(grep -F -- "$2" "$1" | sed 's/^[[:space:]]*//' | paste -sd '|' -)"
}

test_python_template_passes_ruff() {
  if (( ! $+commands[ruff] )); then
    skip "ruff is not installed"
    return
  fi
  local config="$DOTFILES_DIR/src/language/ruff.toml" output
  write_templates new.py || return
  # Ruff accepts an empty file too.
  lines_with "$TEMPLATES/new.py" 'def main'
  assert_equals "$REPLY" "def main() -> int:"
  output="$(ruff check --no-cache --quiet --config "$config" "$TEMPLATES/new.py" 2>&1)"
  assert_equals "$?" "0" "ruff check: $output"
  output="$(ruff format --no-cache --diff --config "$config" "$TEMPLATES/new.py" 2>&1)"
  assert_equals "$?" "0" "ruff format: $output"
}

test_shell_template_runs_and_passes_shellcheck() {
  local output
  write_templates new.sh || return
  output="$(bash "$TEMPLATES/new.sh" 2>&1)"
  assert_equals "$?:$output" "0:Hello from $TEMPLATES"
  if (( ! $+commands[shellcheck] )); then
    skip "shellcheck is not installed"
    return
  fi
  output="$(shellcheck --norc "$TEMPLATES/new.sh" 2>&1)"
  assert_equals "$?" "0" "shellcheck: $output"
}

test_cpp_template_is_cpp_and_c_template_is_c() {
  write_templates new.cpp new.cc new.cxx new.c || return
  local name
  for name in new.cpp new.cc new.cxx; do
    lines_with "$TEMPLATES/$name" '#include'
    assert_equals "$REPLY" "#include <iostream>" "$name"
  done
  lines_with "$TEMPLATES/new.c" '#include <stdio.h>'
  assert_equals "$REPLY" "#include <stdio.h>" "new.c"
  if (( ! $+commands[c++] )); then
    skip "no C++ compiler"
    return
  fi
  local output
  output="$(c++ -std=c++11 -Wall -Wextra -Werror -fsyntax-only "$TEMPLATES/new.cpp" 2>&1)"
  assert_equals "$?" "0" "c++: $output"
}

test_react_template_is_named_after_the_file() {
  write_templates MyWidget.tsx user-card.jsx 404.tsx || return
  lines_with "$TEMPLATES/MyWidget.tsx" 'const My'
  assert_equals "$REPLY" "const MyWidget = ({ }) => {"
  lines_with "$TEMPLATES/MyWidget.tsx" 'export default'
  assert_equals "$REPLY" "export default MyWidget;"
  lines_with "$TEMPLATES/user-card.jsx" 'UserCard'
  assert_equals "$REPLY" \
    "const UserCard = ({ }) => {|UserCard.propTypes = {|export default UserCard;"
  lines_with "$TEMPLATES/404.tsx" 'export default'
  assert_equals "$REPLY" "export default Component404;"
}

test_tsx_template_has_no_javascript_prop_types() {
  write_templates MyWidget.tsx MyWidget.jsx || return
  lines_with "$TEMPLATES/MyWidget.tsx" 'rop'
  assert_equals "$REPLY" ""
  lines_with "$TEMPLATES/MyWidget.jsx" 'import PropTypes'
  assert_equals "$REPLY" "import PropTypes from 'prop-types';"
}

test_java_template_declares_a_class_the_compiler_accepts_in_that_file() {
  # A public class must have the name of its file.
  write_templates MyTool.java my-tool.java 2fa.java || return
  lines_with "$TEMPLATES/MyTool.java" 'final class'
  assert_equals "$REPLY" "public final class MyTool {"
  lines_with "$TEMPLATES/my-tool.java" 'MyTool'
  assert_equals "$REPLY" "final class MyTool {|private static final Logger logger =\
 Logger.getLogger(MyTool.class.getName());|private MyTool() {}"
  lines_with "$TEMPLATES/2fa.java" 'final class'
  assert_equals "$REPLY" "final class Main2fa {"
}

# --- Colours ------------------------------------------------------------------

test_colorscheme_decides_how_lsp_references_look() {
  probe <<'LUA'
vim.fn.mkdir("colors")
write("colors/probe.lua", {
  "vim.cmd('highlight clear')",
  "vim.g.colors_name = 'probe'",
  "for _, kind in ipairs({ 'Text', 'Read', 'Write' }) do",
  "  vim.api.nvim_set_hl(0, 'LspReference' .. kind, { bg = '#123456' })",
  "end",
})
vim.opt.runtimepath:append(vim.fn.getcwd())
local seen = {}
for _, background in ipairs({ "dark", "light" }) do
  vim.o.background = background
  vim.cmd("colorscheme probe")
  for _, kind in ipairs({ "Text", "Read", "Write" }) do
    local hl = vim.api.nvim_get_hl(0, { name = "LspReference" .. kind })
    seen[("#%06x"):format(hl.bg)] = true
  end
end
return table.concat(vim.tbl_keys(seen), " ")
LUA
  assert_equals "$REPLY" "#123456"
}

# --- Markdown motions ---------------------------------------------------------

test_markdown_typing_over_a_select_mode_placeholder() {
  local first
  for first in j k 0 '$'; do
    export PLACEHOLDER="${first}umbo"
    probe <<'LUA'
edit("a.md", { "one PLACE two", "second line" })
vim.api.nvim_win_set_cursor(0, { 1, 4 })
feed("viw<C-g>" .. vim.env.PLACEHOLDER .. "<Esc>")
return text()
LUA
    assert_equals "$REPLY" "one ${first}umbo two|second line" "typing '${first}umbo'"
  done
}

test_markdown_block_append_reaches_each_line_end() {
  probe <<'LUA'
edit("a.md", { "a", "aaaa", "aa" })
feed("gg0<C-v>2j$AX<Esc>")
return text()
LUA
  assert_equals "$REPLY" "aX|aaaaX|aaX"
}

test_markdown_block_zero_reaches_the_line_start() {
  probe <<'LUA'
vim.o.columns = 60
local long = ("word "):rep(40)
edit("a.md", { long })
vim.api.nvim_win_set_cursor(0, { 1, 150 })
feed("<C-v>0<Esc>")
return vim.api.nvim_win_get_cursor(0)[2]
LUA
  assert_equals "$REPLY" "0"
}

test_markdown_motions_still_follow_wrapped_lines() {
  probe <<'LUA'
vim.o.columns = 60
edit("a.md", { ("word "):rep(40), "last" })
local seen = {}
for _, keys in ipairs({ "j", "v$<Esc>", "$", "$0", "v$0<Esc>", "1j" }) do
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  feed(keys)
  local pos = vim.api.nvim_win_get_cursor(0)
  table.insert(seen, pos[1] == 1 and (pos[2] == 0 and "start" or pos[2] < 70 and "row") or "next")
end
return table.concat(seen, " ")
LUA
  assert_equals "$REPLY" "row row row start start next"
}

test_markdown_line_keys_reach_the_real_line_ends_without_wrap() {
  probe <<'LUA'
vim.o.columns = 60
edit("a.md", { ("x"):rep(200), ("y"):rep(200) })
vim.wo.wrap = false
local seen = {}
-- $0 scrolls the window sideways first, so the first visible column is not the first one.
for _, keys in ipairs({ "$", "$0", "v$<Esc>", "$v0<Esc>" }) do
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  feed(keys)
  table.insert(seen, vim.fn.col("."))
end
return table.concat(seen, " ")
LUA
  assert_equals "$REPLY" "200 1 200 1"
}

test_markdown_line_end_key_with_a_count_moves_by_file_lines() {
  probe <<'LUA'
vim.o.columns = 60
edit("a.md", { ("x"):rep(200), ("y"):rep(200) })
local seen = {}
for _, keys in ipairs({ "2$", "v2$<Esc>" }) do
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  feed(keys)
  table.insert(seen, vim.fn.line(".") .. ":" .. vim.fn.col("."))
end
return table.concat(seen, " ")
LUA
  assert_equals "$REPLY" "2:200 2:200"
}

# --- Quickfix and location list windows ---------------------------------------

test_quickfix_commands_open_the_quickfix_window() {
  probe <<'LUA'
edit("a.txt", { "needle", "hay" })
vim.o.grepprg = "grep -n"
vim.o.grepformat = "%f:%l:%m"
vim.o.errorformat = "%f:%l:%m"
local seen = {}
for _, cmd in ipairs({
  "vimgrep /needle/j a.txt",
  "cgetexpr ['a.txt:1:needle']",
  "grep! needle a.txt /dev/null",
}) do
  vim.cmd("silent " .. cmd)
  table.insert(seen, list_windows())
  vim.cmd("cclose")
end
return table.concat(seen, ", ")
LUA
  assert_equals "$REPLY" "quickfix focus=file, quickfix focus=file, quickfix focus=file"
}

test_location_commands_open_the_location_window() {
  probe <<'LUA'
edit("a.txt", { "needle", "hay" })
vim.o.errorformat = "%f:%l:%m"
vim.cmd("silent lvimgrep /needle/j a.txt")
local grep = list_windows()
vim.cmd("lclose")
vim.cmd("silent lgetexpr ['a.txt:1:needle']")
return grep .. ", " .. list_windows()
LUA
  assert_equals "$REPLY" "location focus=file, location focus=file"
}

test_search_without_matches_reports_only_that() {
  probe <<'LUA'
edit("a.txt", "hay")
local _, quickfix = pcall(vim.cmd, "silent vimgrep /needle/j a.txt")
local _, location = pcall(vim.cmd, "silent lvimgrep /needle/j a.txt")
return ("%s %s %s"):format(quickfix:match("E%d+"), location:match("E%d+"), list_windows())
LUA
  assert_equals "$REPLY" "E480 E480 none focus=file"
}

test_location_window_closes_when_the_next_search_has_no_matches() {
  probe <<'LUA'
edit("a.txt", "needle")
vim.cmd("silent lvimgrep /needle/j a.txt")
local before = list_windows()
pcall(vim.cmd, "silent lvimgrep /absent/j a.txt")
return before .. ", " .. list_windows()
LUA
  assert_equals "$REPLY" "location focus=file, none focus=file"
}

# :lhelpgrep fills the location list of the help window, not that of the current one.
test_lhelpgrep_opens_the_help_window_without_an_error() {
  local start
  for start in 'enew' 'help probe.txt | only'; do
    export START="$start"
    probe <<'LUA'
write_help_file()
vim.cmd(vim.env.START)
local ok, err = pcall(vim.cmd, "silent lhelpgrep zyzzyva")
return ok and list_windows() .. " " .. vim.fn.getline(".") or err
LUA
    assert_equals "$REPLY" "none focus=help zyzzyva one" "after :$start"
  done
}

test_lhelpgrep_shows_only_the_location_list_that_it_fills() {
  probe <<'LUA'
write_help_file()
edit("a.txt", "needle")
vim.cmd("silent lvimgrep /needle/j a.txt | lclose")
vim.cmd("silent lhelpgrep zyzzyva")
local from_file = list_windows()
vim.cmd("silent lhelpgrep zyzzyva")
return from_file .. ", " .. list_windows()
LUA
  assert_equals "$REPLY" "none focus=help, location focus=help"
}

test_quickfix_window_stays_closed_only_in_tex_buffers() {
  probe <<'LUA'
write("a.txt", "needle")
edit("a.tex", "\\documentclass{article}")
vim.cmd("silent vimgrep /needle/j a.txt")
local tex = list_windows()
vim.cmd("silent edit a.txt")
vim.cmd("silent vimgrep /needle/j a.txt")
return tex .. ", " .. list_windows()
LUA
  assert_equals "$REPLY" "none focus=file, quickfix focus=file"
}

run_test_functions
run_tests
result=$?
cleanup_test
exit $result
