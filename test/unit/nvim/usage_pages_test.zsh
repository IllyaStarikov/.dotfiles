#!/usr/bin/env zsh
# Test: the Neovim commands on the pages in doc/usage and doc/setup exist, the keys of its menus on
# the pages in doc/usage do what the pages say, and the table of the leader keys says what each
# mapping does.
#
# This asks the complete configuration, with the installed plugins. The keys on the other pages
# are compared with the table without them, in unit/config/docs_usage_tools_test.zsh.
# setup_pages_test.zsh checks the keys in doc/setup.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

USAGE="$DOTFILES_DIR/doc/usage"

# The pages that these tests cover. Those in doc/setup are not listed by name, because no other
# test checks the Neovim commands on a page that is added there.
setup_pages=("$DOTFILES_DIR"/doc/setup/*.md(:t))
pages=(
  README.md reference.md tools/{README,git,neovim}.md
  workflows/{README,daily,debugging,features,review}.md
  ../setup/$^setup_pages
)

nvim_full_setup || exit $?
trap nvim_full_cleanup EXIT

# Print each Neovim command on a page: the lines of the code blocks and the code spans that start
# with a colon, without the comment behind them.
editor_commands() {
  awk '/^```/ { code = !code; next } code && /^:/' "$1" \
    | sed -E 's/[[:blank:]]+[#"][[:blank:]].*$//'
  grep -oE '`:[^`]+`' "$1" | tr -d '`'
}

# Print "key<TAB>description" for the table in one section of a page.
# Usage: section_keys <page> <title>
section_keys() {
  awk -v title="### $2" '/^#/ { wanted = $0 == title } wanted && /^\| `/' "$USAGE/$1" \
    | sed -nE 's/^\| `([^`]+)` +\| (.*[^ ]) +\|$/\1	\2/p'
}

cd "$NVIM_FULL_FILES" || exit 1
print 'local x = 1' >example.lua
for page in $pages; do
  editor_commands "$USAGE/$page" | sed "s|^|$page	|"
done >commands
section_keys tools/neovim.md Completion >completion_keys
section_keys tools/neovim.md "File Explorer" >explorer_keys
# <leader>d is a key and also the prefix of the debug keys, so its rows do not say what it does.
sed -nE 's/^\| `(<leader>[^`]+)` +\| (.*[^ ]) +\|$/\1	\2/p' "$USAGE/keybindings/neovim.md" \
  | sed 's/\\|/|/g' | grep -v '^<leader>d	' >leader_keys

# Each fact says what is wrong, and how many keys were checked.
nvim_full_run example.lua <<'LUA'
child.lua([[
  -- The words of a text as a set, in lower case and without a plural s
  local function words_of(text)
    local words = {}
    for word in text:lower():gmatch("%a+") do
      words[word:gsub("s$", "") .. ""] = true
    end
    return words
  end

  -- Not counting short words such as "go" and "to"
  local function count_common_words(first, second)
    local count, others = 0, words_of(second)
    for word in pairs(words_of(first)) do
      count = count + (#word > 2 and others[word] and 1 or 0)
    end
    return count
  end

  -- Compare the lines "key<TAB>action" in the file "leader_keys" with the descriptions of the
  -- mappings that a Lua file has. Of the keys that differ only in the last character, no other
  -- may fit the action better.
  function _G.compare_leader_keys()
    -- Descriptions that need other words
    local clearer = {
      ["Quickfix Prev"] = "Previous quickfix item",
      ["Window Delete"] = "Close window",
      ["Window Only"] = "Close other windows",
      ["Window Tab Only"] = "Close other tabs",
    }
    local rows, wrong = {}, {}
    for _, line in ipairs(vim.fn.readfile("leader_keys")) do
      local key, action = line:match("^(.-)\t(.*)$")
      local descriptions = {}
      for _, mode in ipairs({ "n", "x" }) do
        local map = vim.fn.maparg(key, mode, false, true)
        table.insert(descriptions, clearer[map.desc] or map.desc)
      end
      if descriptions[1] then
        local description = table.concat(descriptions, ", ")
        table.insert(rows, { key = key, action = action, description = description })
      end
    end
    for _, row in ipairs(rows) do
      local common = count_common_words(row.action, row.description)
      if common == 0 then
        table.insert(wrong, ("%s is %s, not %s"):format(row.key, row.description, row.action))
      end
      for _, other in ipairs(rows) do
        if
          other.key:sub(1, -2) == row.key:sub(1, -2)
          and count_common_words(row.action, other.description) > common
        then
          local text = "%s is %s, and %s is %s"
          table.insert(wrong, text:format(row.key, row.description, row.action, other.key))
        end
      end
    end
    return { table.concat(wrong, "; "), #rows }
  end

  -- Compare the lines "key<TAB>description" in a file with the actions of a menu.
  -- actions: name of a key -> its action
  function _G.compare_keys(file, actions)
    local wrong, checked = {}, 0
    for _, line in ipairs(vim.fn.readfile(file)) do
      local cell, text = line:match("^(.-)\t(.*)$")
      for key in vim.gsplit(cell, "/", { plain = true }) do
        checked = checked + 1
        key = key:gsub("^C%-(.)$", "<C-%1>"):gsub("^(%a%a+)$", "<%1>")
        key = vim.fn.keytrans(vim.keycode(key))
        local action = actions[key]
        local common = action and vim.iter(vim.spairs(words_of(text))):any(function(word)
          return words_of(action)[word] ~= nil
        end)
        if not common then
          table.insert(wrong, ("%s is %s, not %s"):format(key, action or "no key", text))
        end
      end
    end
    return { table.concat(wrong, "; "), checked }
  end

  -- What is wrong with a command line, or nil
  local function mistake_in(command)
    local ok, parsed = pcall(vim.api.nvim_parse_cmd, command, {})
    if not ok then
      return "does not exist"
    elseif parsed.cmd == "checkhealth" then
      for _, name in ipairs(parsed.args) do
        local path = "lua/" .. name:gsub("%.", "/") .. "/health"
        local found = vim.api.nvim_get_runtime_file(path .. ".lua", false)[1]
          or vim.api.nvim_get_runtime_file(path .. "/init.lua", false)[1]
        if not found then
          return "names no health check"
        end
      end
    elseif parsed.cmd == "Lazy" and parsed.args[1] then
      if not vim.list_contains(vim.fn.getcompletion("Lazy ", "cmdline"), parsed.args[1]) then
        return "is not a command of Lazy"
      end
    elseif parsed.cmd == "TSInstall" then
      -- "all" is not in this list. Its more than 300 parsers take very long to build.
      local available = require("nvim-treesitter").get_available()
      for _, name in ipairs(parsed.args) do
        if not vim.list_contains(available, name) then
          return "names no parser"
        end
      end
    end
  end

  -- Say what is wrong with the commands in the file "commands", or return "". Call it again to
  -- look only for those that were wrong: some plugins add their commands after the start, and
  -- the one of Mason is gone when its stand-in has loaded.
  local remaining = vim.fn.readfile("commands")
  function _G.wrong_commands()
    local wrong = {}
    remaining = vim.tbl_filter(function(line)
      local page, command = line:match("^(.-)\t:(.*)$")
      local mistake = mistake_in(command)
      if mistake then
        table.insert(wrong, ("%s: :%s %s"):format(page, command, mistake))
      end
      return mistake ~= nil
    end, remaining)
    return table.concat(wrong, "; ")
  end
]])

child.wait_for("_G.wrong_commands() == ''", 5000)
child.report("commands", child.lua("return _G.wrong_commands()"))

local leader = child.lua("return _G.compare_leader_keys()")
child.report("leader", leader[1])
child.report("leader checked", leader[2])

local completion = child.lua([[
  local actions = {}
  local config = require("blink.cmp.config").keymap
  for key, list in pairs(require("blink.cmp.keymap").get_mappings(config, "default")) do
    list = vim.tbl_filter(function(action) return type(action) == "string" end, list)
    actions[vim.fn.keytrans(vim.keycode(key))] = table.concat(list, " "):gsub("_", " ") .. ""
  end
  return _G.compare_keys("completion_keys", actions)
]])
child.report("completion", completion[1])
child.report("completion checked", completion[2])

local explorer = child.lua([[
  -- The names of the actions say what they do, apart from these.
  local clearer = { confirm = "open", explorer_del = "delete" }
  local actions = {}
  for key, action in pairs(Snacks.picker.config.get({ source = "explorer" }).win.list.keys) do
    action = type(action) == "table" and action[1] or action
    if type(action) == "string" then
      key = vim.fn.keytrans(vim.keycode(key))
      actions[key] = (clearer[action] or action):gsub("_", " ") .. ""
    end
  end
  return _G.compare_keys("explorer_keys", actions)
]])
child.report("explorer", explorer[1])
child.report("explorer checked", explorer[2])
LUA

test_commands_exist() {
  assert_greater_than ${#${(f)"$(<commands)"}} 30 "the pages should have commands"
  assert_empty "${fact[commands]-(not reported)}"
}

test_leader_keys_do_what_the_table_says() {
  assert_greater_than "${fact[leader checked]:-0}" 150 "the table should list keys"
  assert_empty "${fact[leader]-(not reported)}"
}

test_completion_keys_do_what_the_page_says() {
  assert_greater_than "${fact[completion checked]:-0}" 4 "the page should list keys"
  assert_empty "${fact[completion]-(not reported)}"
}

test_explorer_keys_do_what_the_page_says() {
  assert_greater_than "${fact[explorer checked]:-0}" 3 "the page should list keys"
  assert_empty "${fact[explorer]-(not reported)}"
}

run_test_functions
run_tests
