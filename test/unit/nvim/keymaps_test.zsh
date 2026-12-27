#!/usr/bin/env zsh
# What the editing, window, list and language server keys of src/neovim/keymaps/ do when they are
# typed.
#
# The first part runs the config without plugins (see test/lib/nvim_sandbox.zsh), so it also works
# where they are not installed. The second part types into the complete config, where a plugin
# could take a key over. keymaps_behavior_test.zsh covers the other keys of these modules, and
# plugin_configs_test.zsh the ones that open a window of a plugin.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

nvim_sandbox_init || exit $?
trap 'nvim_sandbox_cleanup; nvim_full_cleanup' EXIT

describe "Neovim keymaps"

cat >"$NVIM_SANDBOX/helpers.lua" <<'LUA'
-- In place of the clipboard of the machine that runs the test, which must not change.
clipboard = {}
local function copy(lines, kind)
  clipboard = { lines, kind }
end
local function paste()
  return clipboard
end
vim.g.clipboard = {
  name = "test",
  copy = { ["+"] = copy, ["*"] = copy },
  paste = { ["+"] = paste, ["*"] = paste },
}

-- Type keys as a user would, mappings included.
function feed(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mtx", false)
end

function buffer(lines)
  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
end

function text()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|")
end

local wrong = {}
function check(what, actual, expected)
  if not vim.deep_equal(actual, expected) then
    local message = "%s: expected %s, got %s"
    table.insert(wrong, message:format(what, vim.inspect(expected), vim.inspect(actual)))
  end
end

function finish()
  assert(#wrong == 0, table.concat(wrong, "\n"))
end
LUA

# Run the Lua code on stdin, which types keys, and report all the checks that did not hold.
type_keys() {
  {
    print -r -- 'dofile(vim.env.NVIM_SANDBOX .. "/helpers.lua")'
    cat
    print -r -- 'finish()'
  } | nvim_sandbox_config "$@"
}

# --- Editing ------------------------------------------------------------------

test_selecting_and_indenting() {
  type_keys <<'LUA'
buffer({ "foo bar", "baz" })
feed("<C-a>rx")
check("<C-a> selects everything", text(), "xxxxxxx|xxx")

buffer({ "foo bar baz", "next" })
feed("w<Space><Space>rx")
check("<leader><leader> selects to the end of the line", text(), "foo xxxxxxx|next")

buffer({ "a", "b", "c" })
feed("Vj>><Esc>")
check("> keeps the selection for another >", text(), "    a|    b|c")
feed("ggVj<lt><lt><Esc>")
check("< keeps it too", text(), "a|b|c")
LUA
}

test_moving_lines() {
  type_keys <<'LUA'
buffer({ "a", "b", "c", "d" })
feed("<A-j><A-j>")
check("<A-j> moves the line down", text(), "b|c|a|d")
feed("<A-k>")
check("<A-k> moves it up", text(), "b|a|c|d")

for down, up in pairs({ J = "K", ["<A-j>"] = "<A-k>" }) do
  buffer({ "a", "b", "c", "d" })
  feed("Vj" .. down .. down)
  check(down .. " moves the selection down", text(), "c|d|a|b")
  feed(up)
  check(up .. " moves it up", text(), "c|a|b|d")
  feed("<Esc>")
end
LUA
}

test_registers_and_the_clipboard() {
  type_keys <<'LUA'
-- Without it a plain y copies to the clipboard as well.
vim.o.clipboard = ""
vim.fn.mkdir("sub")
vim.cmd("edit sub/notes.txt")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo bar", "next" })
for keys, expected in vim.spairs({
  ["<Space>yiw"] = "foo",
  ["viw<Space>y"] = "foo",
  ["w<Space>Y"] = "foo bar|",
  [",cs"] = "sub/notes.txt",
  [",cl"] = vim.fn.getcwd() .. "/sub/notes.txt",
  ["<Space>yp"] = vim.fn.getcwd() .. "/sub/notes.txt",
}) do
  clipboard = { {} }
  feed("gg0" .. keys)
  check(keys .. " copies", table.concat(clipboard[1], "|"), expected)
end

for keys, expected in vim.spairs({
  ["<Space>dd"] = "next",
  ["viw<Space>d"] = " bar|next",
  ["viw<Space>p"] = "KEPT bar|next",
}) do
  buffer({ "foo bar", "next" })
  vim.fn.setreg('"', "KEPT")
  feed(keys)
  check(keys .. " changes the text", text(), expected)
  check(keys .. " leaves the register alone", vim.fn.getreg('"'), "KEPT")
end
LUA
}

test_replacing_a_word_and_repeating_a_macro() {
  type_keys <<'LUA'
buffer({ "foo food foo", "Foo foo" })
feed("<Space>swd<CR>")
check("<leader>sw replaces the word in the file", text(), "food food food|Foo food")

vim.fn.setreg("q", "Ax\27")
buffer({ "a", "b", "c" })
feed("Q")
check("Q plays macro q", text(), "ax|b|c")
feed("jVjQ")
check("Q plays it on every selected line", text(), "ax|bx|cx")
LUA
}

test_latex_styles_on_a_selection() {
  type_keys <<'LUA'
for keys, expected in vim.spairs({
  ["<Space>llb"] = [[a \textbf{word} b]],
  ["<Space>lli"] = [[a \textit{word} b]],
  ["<Space>ll$"] = "a $word$ b",
}) do
  buffer({ "a word b" })
  vim.bo.filetype = "tex"
  feed("wviw" .. keys)
  check(keys, text(), expected)
end
LUA
}

# --- Moving around ------------------------------------------------------------

test_j_and_k_follow_wrapped_lines() {
  type_keys <<'LUA'
vim.wo.number, vim.wo.relativenumber = false, false
vim.wo.signcolumn, vim.wo.foldcolumn = "no", "0"
buffer({ ("x"):rep(200), ("y"):rep(200) })
local function place(keys)
  feed(keys)
  return vim.fn.line(".") .. ":" .. vim.fn.col(".")
end
check("j goes to the next screen line", place("j"), "1:81")
check("k goes back", place("k"), "1:1")
check("a count means whole lines", place("1j"), "2:1")
check("a count means whole lines for k", place("j1k"), "1:81")
LUA
}

test_jumps_leave_the_cursor_in_the_middle_of_the_window() {
  type_keys <<'LUA'
local lines = {}
for number = 1, 200 do
  lines[number] = number % 5 == 0 and "foo food" or "x"
end
buffer(lines)
local middle = math.ceil(vim.api.nvim_win_get_height(0) / 2)
-- The targets are near the cursor: Neovim itself centers one that is far off the screen.
for keys, target in vim.spairs({
  ["<C-d>"] = 100 + vim.wo.scroll,
  ["<C-u>"] = 100 - vim.wo.scroll,
  n = 105,
  N = 95,
  ["*"] = 105,
  ["#"] = 95,
  ["g*"] = 100, -- the second word of the line
  ["g#"] = 95,
}) do
  vim.fn.setreg("/", [[\<foo\>]])
  vim.v.searchforward = 1
  vim.fn.cursor(100, 1)
  vim.cmd("normal! zt")
  feed(keys)
  check(keys .. " goes to line", vim.fn.line("."), target)
  check(keys .. " centers it", vim.fn.winline(), middle)
end
LUA
}

test_escape_ends_the_search_highlight() {
  type_keys <<'LUA'
buffer({ "foo", "bar" })
feed("/bar<CR>")
check("a search highlights its matches", vim.v.hlsearch, 1)
feed("<Esc>")
check("<Esc> ends that", vim.v.hlsearch, 0)
feed("n")
check("n shows them again", vim.v.hlsearch, 1)
LUA
}

# --- Windows and lists --------------------------------------------------------

test_window_keys() {
  type_keys <<'LUA'
vim.cmd("vsplit | split")
local function place()
  local row, column = unpack(vim.fn.win_screenpos(0))
  return (row < 5 and "top " or "bottom ") .. (column == 1 and "left" or "right")
end
check("the start", place(), "bottom right")
for _, keys in ipairs({
  { "<C-k>", "<C-h>", "<C-l>", "<C-j>" },
  { "<Up>", "<Left>", "<Right>", "<Down>" },
}) do
  for index, expected in ipairs({ "top right", "top left", "top right", "bottom right" }) do
    feed(keys[index])
    check(keys[index], place(), expected)
  end
end

for key, change in vim.spairs({
  ["<S-Up>"] = { 2, 0 },
  ["<S-Down>"] = { -2, 0 },
  ["<S-Right>"] = { 0, 2 },
  ["<S-Left>"] = { 0, -2 },
}) do
  local height, width = vim.fn.winheight(0), vim.fn.winwidth(0)
  feed(key)
  check(key, { vim.fn.winheight(0) - height, vim.fn.winwidth(0) - width }, change)
end

-- The split that a key makes: "row" is side by side.
local function layout()
  local kind, windows = unpack(vim.fn.winlayout())
  return kind == "leaf" and kind or kind .. " of " .. #windows
end
feed("<Space>wo")
check("<leader>wo closes the other windows", layout(), "leaf")
feed("<Space>w-")
check("<leader>w- splits", layout(), "col of 2")
feed("<Space>wd")
check("<leader>wd closes the window", layout(), "leaf")
feed("<Space>w|")
check("<leader>w| splits side by side", layout(), "row of 2")
vim.cmd("vertical resize 20")
feed("<Space>w=")
check("<leader>w= evens them out", math.abs(vim.fn.winwidth(1) - vim.fn.winwidth(2)) <= 1, true)

local function tabs()
  return vim.fn.tabpagenr() .. " of " .. vim.fn.tabpagenr("$")
end
for _, step in ipairs({
  { "<Space>wn", "2 of 2" },
  { "<Space>wh", "1 of 2" },
  { "<Space>wl", "2 of 2" },
  { "<Space>wc", "1 of 1" },
}) do
  feed(step[1])
  check(step[1], tabs(), step[2])
end
feed("<Space>wn<Space>wn<Space>wO")
check("<leader>wO closes the other tabs", tabs(), "1 of 1")
LUA
}

test_quickfix_and_location_list_keys() {
  type_keys <<'LUA'
buffer({ "one", "two", "three" })
local items = {}
for line = 1, 3 do
  items[line] = { bufnr = vim.api.nvim_get_current_buf(), lnum = line }
end
vim.fn.setqflist(items)
vim.fn.setloclist(0, items)
local editor = vim.api.nvim_get_current_win()
local function window_of_list(open, close, get)
  feed(open)
  check(open .. " opens the list", get().winid ~= 0, true)
  feed(close)
  check(close .. " closes it", get().winid, 0)
  check(close .. " goes back", vim.api.nvim_get_current_win(), editor)
end
window_of_list("<Space>qo", "<Space>qc", function()
  return vim.fn.getqflist({ winid = 0 })
end)
window_of_list("<Space>ql", "<Space>qL", function()
  return vim.fn.getloclist(0, { winid = 0 })
end)
for next_key, previous_key in pairs({ ["<Space>qn"] = "<Space>qp", ["]l"] = "[l" }) do
  vim.fn.cursor(1, 1)
  feed(next_key .. next_key)
  check(next_key .. " goes to the next entry", vim.fn.line("."), 3)
  feed(previous_key)
  check(previous_key .. " goes to the previous one", vim.fn.line("."), 2)
end
LUA
}

# --- Language servers ---------------------------------------------------------

test_code_keys_ask_the_language_server() {
  type_keys <<'LUA'
local asked
-- A server that runs inside Neovim and has no answers.
local function server()
  return {
    request = function(method, _, callback)
      asked = method
      local features = {
        codeActionProvider = true,
        declarationProvider = true,
        definitionProvider = true,
        hoverProvider = true,
        implementationProvider = true,
        referencesProvider = true,
        renameProvider = true,
        typeDefinitionProvider = true,
      }
      vim.schedule(function()
        callback(nil, method == "initialize" and { capabilities = features } or nil)
      end)
      return true, 1
    end,
    notify = function()
      return true
    end,
    is_closing = function()
      return false
    end,
    terminate = function() end,
  }
end
buffer({ "word" })
vim.lsp.start({ name = "test", cmd = server })
assert(vim.wait(5000, function()
  local client = vim.lsp.get_clients({ bufnr = 0 })[1]
  return client and client.initialized
end, 5), "the server did not start")
vim.ui.input = function(_, on_confirm)
  on_confirm("renamed")
end
vim.notify = function() end -- that there is no answer

for keys, request in vim.spairs({
  ["<C-\\>"] = "references",
  ["<Space>ca"] = "codeAction",
  ["<Space>cd"] = "definition",
  ["<Space>cD"] = "declaration",
  ["<Space>ch"] = "hover",
  ["<Space>ci"] = "implementation",
  ["<Space>ct"] = "typeDefinition",
  ["<Space>rn"] = "rename",
}) do
  asked = nil
  feed(keys)
  vim.wait(5000, function()
    return asked ~= nil
  end, 5)
  check(keys .. " asks for", asked, "textDocument/" .. request)
end
LUA
}

# --- With every plugin --------------------------------------------------------

test_the_keys_work_in_the_complete_config() {
  nvim_full_setup || return $?
  print -l 'local x = 1' '-- TODO: first' 'print(x)' '-- FIXME: second' >"$NVIM_FULL_FILES/a.lua"
  print b >"$NVIM_FULL_FILES/b.txt"
  print c >"$NVIM_FULL_FILES/c.txt"
  # In a file that git tracks, gitsigns.nvim adds keys of its own.
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  local -a git=(git -C "$NVIM_FULL_FILES" -c user.name=test -c user.email=test@example.com)
  $git init --quiet && $git add a.lua && $git commit --quiet --message "add a.lua"

  nvim_full_run a.lua b.txt c.txt <<'LUA'
child.wait_for([[package.loaded["which-key"] ~= nil and vim.b.gitsigns_head ~= nil]])

-- Loads the keymap modules once more to see which keys they map, and compares each with the
-- mapping that is in effect, for this buffer or for all of them.
local changed, count = unpack(child.lua([[
  local plugins = require("lazy.core.config").plugins
  require("lazy").load({ plugins = vim.tbl_keys(plugins) })
  for module in pairs(package.loaded) do
    if module == "keymaps" or vim.startswith(module, "keymaps.") then
      package.loaded[module] = nil
    end
  end
  local set, changed, count = vim.keymap.set, {}, 0
  vim.keymap.set = function(modes, lhs, _, opts)
    for _, mode in ipairs(type(modes) == "table" and modes or { modes }) do
      count = count + 1
      local key = lhs:gsub("<[Ll]eader>", "<Space>")
      local active = vim.fn.maparg(key, mode, false, true)
      if active.desc ~= opts.desc then
        table.insert(changed, ("%s %s: %s"):format(mode, lhs, active.desc or active.rhs or "none"))
      end
    end
  end
  require("keymaps")
  vim.keymap.set = set
  return { table.concat(changed, "\n"), count }
]]))
child.report("changed", changed)
child.report("compared", count > 100)

local function file()
  return child.lua("return vim.fn.expand('%:t')")
end
local function goes_to(key, name)
  child.keys(key)
  child.wait_for(("vim.fn.expand('%%:t') == %q"):format(name))
  return file()
end
child.report("next_buffer", goes_to("<S-l>", "b.txt") .. " " .. goes_to("]b", "c.txt"))
child.report("previous_buffer", goes_to("<S-h>", "b.txt") .. " " .. goes_to("[b", "a.lua"))

local function line_after(key, line)
  child.keys(key)
  child.wait_for("vim.fn.line('.') == " .. line)
  return child.lua("return vim.fn.line('.')")
end
child.report("todo", line_after("]t", 2) .. line_after("]t", 4) .. line_after("[t", 2))
child.lua([[
  vim.fn.setqflist({ { bufnr = vim.fn.bufnr(), lnum = 1 }, { bufnr = vim.fn.bufnr(), lnum = 3 } })
]])
child.report("quickfix", line_after("]q", 3) .. line_after("[q", 1))

child.keys(":split | terminal cat<CR>i")
child.report("terminal", child.wait_for("vim.fn.mode() == 't'"))
child.keys("<Esc>")
child.report("terminal_escape", child.wait_for("vim.fn.mode(1) == 'nt'"))
child.keys("<C-k>")
child.report("window_above", child.wait_for("vim.fn.expand('%:t') == 'a.lua'"))
LUA
  assert_equals "${fact[changed]-}" "" "A plugin has taken over a key"
  assert_equals "${fact[compared]-}" true "The keymap modules map more than 100 keys"
  assert_equals "${fact[next_buffer]-}" "b.txt c.txt" "<S-l> and ]b go to the next buffer"
  assert_equals "${fact[previous_buffer]-}" "b.txt a.lua" "<S-h> and [b go to the previous one"
  assert_equals "${fact[todo]-}" 242 "]t and [t go to the next and the previous comment"
  assert_equals "${fact[quickfix]-}" 31 "]q and [q go through the quickfix list"
  assert_equals "${fact[terminal]-}" true "The terminal takes input"
  assert_equals "${fact[terminal_escape]-}" true "<Esc> leaves Terminal mode"
  assert_equals "${fact[window_above]-}" true "<C-k> goes from the terminal to the window above"
}

run_test_functions
run_tests
