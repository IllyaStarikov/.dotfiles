#!/usr/bin/env zsh
# The mappings that src/neovim/gitsigns.lua adds to buffers of tracked files.
#
# Runs gitsigns.lua in `nvim --clean` with the installed gitsigns, on a file in a temporary git
# repository.

TEST_DIR="${0:A:h:h}"
export DOTFILES_DIR="${TEST_DIR:h}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-${TMPDIR:-/tmp}/dotfiles-test-$$}"
mkdir -p "$TEST_TMP_DIR"

source "$TEST_DIR/lib/test_helpers.zsh"

for tool in nvim git; do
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
  if [[ -d "$candidate/gitsigns.nvim" ]]; then
    PLUGIN_ROOT="$candidate"
    break
  fi
done
if [[ -z "$PLUGIN_ROOT" ]]; then
  print "SKIP: gitsigns.nvim is not installed"
  exit 77
fi

SANDBOX="$(mktemp -d "${TEST_TMP_DIR:A}/nvim_gitsigns.XXXXXX")" || exit 1
trap 'rm -rf "$SANDBOX"' EXIT
export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$SANDBOX/repo"

# $1 is the message; the file is committed as it is.
commit_file() {
  git -C "$SANDBOX/repo" add file.txt
  git -C "$SANDBOX/repo" -c user.name=test -c user.email=test@example.com \
    commit --quiet --message "$1"
}

# Line 1 tells the two commits apart. The probe stages line 5, which then tells the index from them.
git -C "$SANDBOX/repo" init --quiet
print -l older {2..20} >"$SANDBOX/repo/file.txt"
commit_file "add file"
print -l {1..20} >"$SANDBOX/repo/file.txt"
commit_file "change line 1"
print -l 1 2 3 4 changed {6..14} changed {16..20} >"$SANDBOX/repo/file.txt"

cat >"$SANDBOX/probe.lua" <<'LUA'
vim.o.swapfile = false
vim.g.mapleader = " "
vim.opt.rtp:prepend(vim.env.PLUGIN_ROOT .. "/gitsigns.nvim")
dofile(vim.env.DOTFILES_DIR .. "/src/neovim/gitsigns.lua").setup()
vim.keymap.set("n", "<leader>tb", "<Nop>", { desc = "global" })

vim.cmd("silent edit " .. vim.env.SANDBOX .. "/repo/file.txt")
local attached = vim.wait(5000, function()
  return vim.fn.maparg("<leader>hs", "n", false, true).buffer == 1
end, 10)

local undescribed = {}
for _, mode in ipairs({ "n", "x", "o" }) do
  for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, mode)) do
    if not map.desc then
      table.insert(undescribed, mode .. map.lhs)
    end
  end
end

local blame = vim.fn.maparg("<leader>hB", "n", false, true)
local before = require("gitsigns.config").config.current_line_blame
if blame.callback then
  blame.callback()
end
local after = require("gitsigns.config").config.current_line_blame

-- Press keys in a file with hunks on lines 5 and 15, and return the line the cursor ends on.
local gitsigns = require("gitsigns")
vim.wait(5000, function()
  return #(gitsigns.get_hunks() or {}) == 2
end, 10)
local function line_after(keys, start)
  vim.api.nvim_win_set_cursor(0, { start, 0 })
  vim.api.nvim_feedkeys(keys, "xt", false)
  vim.wait(2000, function()
    return vim.fn.line(".") ~= start
  end, 10)
  return vim.fn.line(".")
end
-- gitsigns marks deprecated functions in its source only, so take them away.
local source = vim.env.PLUGIN_ROOT .. "/gitsigns.nvim/lua/gitsigns/actions.lua"
local deprecated = false
for line in io.lines(source) do
  local name = line:match("^function M%.([%w_]+)")
  if line:find("@deprecated", 1, true) then
    deprecated = true
  elseif name then
    if deprecated then
      gitsigns[name] = function() end
    end
    deprecated = false
  end
end
local jumps = ("%d,%d"):format(line_after("]c", 1), line_after("[c", 20))

-- Type the leader and "hs" over a selection, first in Select mode and then in Visual mode.
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.api.nvim_feedkeys(vim.keycode("gh<leader>hs<Esc>"), "xt", false)
local typed = vim.fn.getline(1)
vim.cmd("silent undo")
vim.api.nvim_feedkeys(vim.keycode("5GV<leader>hs"), "xt", false)
vim.wait(5000, function()
  return #(gitsigns.get_hunks() or {}) == 1
end, 10)
local unstaged = {}
for _, hunk in ipairs(gitsigns.get_hunks() or {}) do
  table.insert(unstaged, hunk.added.start)
end

-- What a diff mapping is called, and which version of the file it opens next to the buffer.
local versions = {
  ["1 changed"] = "the index",
  ["1 5"] = "the last commit",
  ["older 5"] = "the commit before HEAD",
}
local function diff(lhs)
  local file = vim.api.nvim_get_current_win()
  vim.api.nvim_feedkeys(vim.keycode(lhs), "xt", false)
  local version = "nothing"
  vim.wait(5000, function()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
      if win ~= file and vim.wo[win].diff and #lines == 20 then
        version = versions[lines[1] .. " " .. lines[5]] or "an unknown version"
        return true
      end
    end
  end, 10)
  vim.api.nvim_set_current_win(file)
  vim.cmd("silent only | diffoff!")
  return ("%s -> %s"):format(vim.fn.maparg(lhs, "n", false, true).desc, version)
end

vim.fn.writefile({
  "hd=[" .. diff("<leader>hd") .. "]",
  "hD=[" .. diff("<leader>hD") .. "]",
  "typed=[" .. typed .. "]",
  "unstaged=[" .. table.concat(unstaged, " ") .. "]",
  "jumps=" .. jumps,
  "attached=" .. tostring(attached),
  "tb=" .. tostring(vim.fn.maparg("<leader>tb", "n", false, true).desc),
  ("blame=%s,%s"):format(before, after),
  "undescribed=" .. table.concat(undescribed, " "),
}, vim.env.SANDBOX .. "/result")
vim.cmd("qa!")
LUA

SANDBOX="$SANDBOX" timeout 20 nvim --clean --headless -i NONE -c "luafile $SANDBOX/probe.lua" \
  >"$SANDBOX/output" 2>&1 </dev/null
RESULT="$(cat "$SANDBOX/result" 2>/dev/null || cat "$SANDBOX/output")"

test_attaches_to_a_tracked_file() {
  assert_contains "$RESULT" "attached=true"
}

# plugins.lua gives <leader>tb to Trouble; a buffer-local mapping would hide it.
test_the_trouble_mapping_stays_reachable() {
  assert_contains "$RESULT" "tb=global"
}

test_blame_toggle_mapping() {
  assert_contains "$RESULT" "blame=false,true"
}

test_hunk_jumps_work_without_the_deprecated_functions() {
  assert_contains "$RESULT" "jumps=5,15"
}

# A snippet placeholder is a Select mode selection, where typed text has to replace it.
test_typing_over_a_placeholder_is_not_a_mapping() {
  assert_contains "$RESULT" "typed=[ hs]"
}

test_a_visual_selection_can_be_staged() {
  assert_contains "$RESULT" "unstaged=[15]"
}

test_diff_mappings_say_what_they_compare_with() {
  assert_contains "$RESULT" "hd=[Diff against index -> the index]"
  assert_contains "$RESULT" "hD=[Diff against the commit before HEAD -> the commit before HEAD]"
}

test_every_mapping_has_a_description() {
  assert_contains "$RESULT" "undescribed="
  assert_equals "${RESULT##*undescribed=}" ""
}

run_test_functions
run_tests
