#!/usr/bin/env zsh
# Behavior of src/neovim/telescope.lua: what the file and grep pickers list, and what Enter
# opens when several results are marked.
#
# Each case runs telescope.lua in `nvim --clean` with the installed Telescope, on files in a temp
# directory. Neovim's own directory is a different one, as with the pickers that search elsewhere.

TEST_DIR="${0:A:h:h}"
export DOTFILES_DIR="${TEST_DIR:h}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-${TMPDIR:-/tmp}/dotfiles-test-$$}"
mkdir -p "$TEST_TMP_DIR"

source "$TEST_DIR/lib/test_helpers.zsh"

for tool in nvim rg; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    print "SKIP: $tool is not installed"
    exit 77
  fi
done

# Find the installed plugins before HOME moves into the sandbox.
export PLUGIN_ROOT=""
for candidate in \
  "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy" \
  "${REAL_HOME:-$HOME}/.local/share/nvim/lazy"; do
  if [[ -d "$candidate/telescope.nvim" && -d "$candidate/plenary.nvim" ]]; then
    PLUGIN_ROOT="$candidate"
    break
  fi
done
if [[ -z "$PLUGIN_ROOT" ]]; then
  print "SKIP: telescope.nvim is not installed"
  exit 77
fi

SANDBOX="$(mktemp -d "${TEST_TMP_DIR:A}/nvim_telescope.XXXXXX")" || exit 1
trap 'rm -rf "$SANDBOX"' EXIT
export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export RIPGREP_CONFIG_PATH="$SANDBOX/ripgreprc"
print -l -- "--hidden" "--context=2" >"$RIPGREP_CONFIG_PATH"

# Two files with one match each, on line 3 from column 7.
export PROJECT="$SANDBOX/project"
mkdir -p "$HOME" "$PROJECT/sub"
print -l "one" "two" "alpha needle" "four" "five" >"$PROJECT/one.txt"
cp "$PROJECT/one.txt" "$PROJECT/sub/two.txt"

cat >"$SANDBOX/harness.lua" <<'LUA'
vim.o.swapfile = false
vim.g.dotfiles = vim.env.DOTFILES_DIR
vim.opt.rtp:prepend(vim.env.PLUGIN_ROOT .. "/plenary.nvim")
vim.opt.rtp:prepend(vim.env.PLUGIN_ROOT .. "/telescope.nvim")
vim.cmd.cd(vim.env.CASE_DIR)
dofile(vim.env.DOTFILES_DIR .. "/src/neovim/telescope.lua").setup()

local builtin = require("telescope.builtin")
local action_state = require("telescope.actions.state")

-- Open a picker and return it with its entries once it has found at least `count`.
function pick(name, opts, count)
  builtin[name](opts)
  local picker, entries
  local found = vim.wait(5000, function()
    picker = action_state.get_current_picker(vim.api.nvim_get_current_buf())
    if not (picker and picker.manager) then
      return false
    end
    entries = {}
    for entry in picker.manager:iter() do
      table.insert(entries, entry)
    end
    return #entries >= count
  end, 10)
  if not found then
    error("the picker found too few entries", 0)
  end
  vim.wait(100) -- time for entries that should not be there
  entries = {}
  for entry in picker.manager:iter() do
    table.insert(entries, entry)
  end
  return picker, entries
end

-- Mark entries and press Enter.
function open_marked(picker, entries, mode)
  for _, entry in ipairs(entries) do
    picker._multi:add(entry)
  end
  local map = vim.api.nvim_buf_call(picker.prompt_bufnr, function()
    return vim.fn.maparg("<CR>", mode, false, true)
  end)
  map.callback()
end

-- Names of the listed file buffers below the project; "!" marks one that is not on disk.
function listed()
  local names = {}
  for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
    if info.name ~= "" then
      local name = info.name:gsub("^" .. vim.pesc(vim.uv.fs_realpath(vim.env.PROJECT)) .. "/", "")
      table.insert(names, (vim.uv.fs_stat(info.name) and "" or "!") .. name)
    end
  end
  table.sort(names)
  return table.concat(names, " ")
end

local ok, result = pcall(dofile, vim.env.CASE_DIR .. "/case.lua")
vim.fn.writefile({ (ok and "" or "error: ") .. tostring(result) }, vim.env.CASE_DIR .. "/result")
vim.cmd("qa!")
LUA

# Run the Lua chunk on stdin in a fresh Neovim. $REPLY is what it returns, or its error.
probe() {
  local case_dir
  case_dir="$(mktemp -d "$SANDBOX/case.XXXXXX")" || return 1
  cat >"$case_dir/case.lua"
  CASE_DIR="$case_dir" timeout 20 nvim --clean --headless -i NONE \
    -c "luafile $SANDBOX/harness.lua" >"$case_dir/output" 2>&1 </dev/null
  REPLY="$(cat "$case_dir/result" 2>/dev/null || cat "$case_dir/output")"
}

# Without a ripgreprc, because that can turn --hidden on for every search.
test_a_search_for_hidden_files_does_not_change_the_next_one() {
  local plain="$SANDBOX/plain"
  mkdir -p "$plain"
  touch "$plain/a.txt" "$plain/.hidden"
  RIPGREP_CONFIG_PATH="" PLAIN="$plain" probe <<'LUA'
local result = {}
for _, search in ipairs({ { nil, 1 }, { true, 2 }, { nil, 1 } }) do
  local opts = { cwd = vim.env.PLAIN, hidden = search[1] }
  local picker, entries = pick("find_files", opts, search[2])
  table.insert(result, #entries)
  require("telescope.actions").close(picker.prompt_bufnr)
end
return table.concat(result, " ")
LUA
  assert_equals "$REPLY" "1 2 1" "Files found without, with and without hidden files"
}

# grep_string takes the defaults as they are; find_files adds the dropdown theme to them.
test_the_config_reaches_the_pickers() {
  probe <<'LUA'
local result = {}
for _, search in ipairs({ { "grep_string", "needle" }, { "find_files" } }) do
  local picker = pick(search[1], { search = search[2], cwd = vim.env.PROJECT }, 2)
  table.insert(result, ("%s,%s"):format(picker.sorting_strategy, picker.layout_strategy))
  require("telescope.actions").close(picker.prompt_bufnr)
end
return table.concat(result, " ")
LUA
  assert_equals "$REPLY" "ascending,horizontal ascending,center"
}

# Context lines that a ripgreprc turns on are not results.
test_grep_lists_matches_only() {
  probe <<'LUA'
local _, entries = pick("grep_string", { search = "needle", cwd = vim.env.PROJECT }, 2)
local result = {}
for _, entry in ipairs(entries) do
  table.insert(result, ("%s:%s"):format(tostring(entry.filename), tostring(entry.lnum)))
end
table.sort(result)
return table.concat(result, " ")
LUA
  assert_equals "$REPLY" "one.txt:3 sub/two.txt:3"
}

test_enter_opens_marked_files_from_another_directory() {
  local mode
  for mode in i n; do
    MODE="$mode" probe <<'LUA'
local picker, entries = pick("find_files", { cwd = vim.env.PROJECT }, 2)
open_marked(picker, entries, vim.env.MODE)
return listed()
LUA
    assert_equals "$REPLY" "one.txt sub/two.txt" "Mapping in mode $mode"
  done
}

test_enter_opens_marked_matches_at_the_match() {
  probe <<'LUA'
local picker, entries = pick("grep_string", { search = "needle", cwd = vim.env.PROJECT }, 2)
open_marked(picker, entries, "i")
return listed() .. " cursor=" .. table.concat(vim.api.nvim_win_get_cursor(0), ",")
LUA
  assert_equals "$REPLY" "one.txt sub/two.txt cursor=3,6"
}

test_enter_opens_marked_buffers_without_a_file() {
  probe <<'LUA'
local scratch = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "scratch text" })
vim.cmd("edit " .. vim.env.PROJECT .. "/one.txt")
local picker, entries = pick("buffers", {}, 2)
local marked = vim.tbl_filter(function(entry)
  return entry.bufnr == scratch
end, entries)
open_marked(picker, marked, "n")
return vim.api.nvim_get_current_line()
LUA
  assert_equals "$REPLY" "scratch text"
}

# Entries that are not files, such as colorschemes, keep the picker's own action.
test_enter_runs_the_default_action_for_entries_that_are_not_files() {
  probe <<'LUA'
local picker, entries = pick("colorscheme", { default_text = "habamax" }, 1)
open_marked(picker, { entries[1] }, "i")
return ("colorscheme=%s buffers=%s"):format(vim.g.colors_name, listed())
LUA
  assert_equals "$REPLY" "colorscheme=habamax buffers="
}

run_test_functions
run_tests
