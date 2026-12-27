#!/usr/bin/env zsh
# Test: the Neovim commands on the pages in doc/setup exist, and the keys that the migration page
# gives to people from another editor do what it says.
#
# This asks the complete configuration, with the installed plugins.
# unit/config/docs_setup_test.zsh checks everything else on the pages.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

PAGES="$DOTFILES_DIR/doc/setup"

nvim_full_setup || exit $?
trap nvim_full_cleanup EXIT

# Print each Neovim command on a page: the lines of the code blocks and the code spans that start
# with a colon, without the comment behind them. A colon alone opens the command line.
editor_commands() {
  awk '/^```/ { code = !code; next } code && /^:/' "$1" \
    | sed -E 's/[[:blank:]]+[#"][[:blank:]].*$//'
  grep -oE '`:[^`]+`' "$1" | tr -d '`'
}

# Print "purpose<TAB>key" for each key in the last column of the tables whose last title is
# Neovim. The first column says what the key is for.
migration_keys() {
  awk '
    !/^\|/ { row = 0; next }
    {
      gsub(/^\| *| *\|$/, "")
      cells = split($0, cell, / *\| */)
    }
    ++row == 1 { wanted = cell[cells] == "Neovim" }
    row > 2 && wanted {
      while (match(cell[cells], /`[^`]+`/)) {
        print cell[1] "\t" substr(cell[cells], RSTART + 1, RLENGTH - 2)
        cell[cells] = substr(cell[cells], RSTART + RLENGTH)
      }
    }
  ' "$PAGES/migration.md"
}

cd "$NVIM_FULL_FILES" || exit 1
# Text, for which lsp.lua has no server: the keys must not come from one that is installed here.
print 'some text' >example.txt
for page in "$PAGES"/*.md; do
  editor_commands "$page" | sed "s|^|${page:t}	|"
done >commands
migration_keys >keys
grep -oE '<leader>[^` ]+' "$PAGES/migration.md" | sed 's/\\|/|/' | sort -u >leader_keys

nvim_full_run example.txt <<'LUA'
child.lua([[
  -- A language server without a process. lsp.lua gives a buffer its keys when a server attaches
  -- that is enabled, so vim.lsp.start alone would not do.
  vim.lsp.config("stand-in", {
    cmd = function()
      return {
        request = function(method, _, callback)
          callback(nil, method == "initialize" and { capabilities = {} } or nil)
          return true, 1
        end,
        notify = function() return true end,
        is_closing = function() return false end,
        terminate = function() end,
      }
    end,
  })
  vim.lsp.enable("stand-in")

  -- What a mapping says that it does, or nil. In Visual mode when there is none in Normal mode.
  function _G.description_of(key)
    for _, mode in ipairs({ "n", "x" }) do
      local map = vim.fn.maparg(key, mode, false, true)
      if map.desc then
        return map.desc
      end
    end
  end

  -- The words of a text that say what a key is about, without a plural s
  local function topics_of(text)
    local words = {}
    for word in text:lower():gmatch("%a+") do
      if not vim.list_contains({ "a", "all", "find", "go", "in", "line", "open", "or", "start",
        "the", "to", "toggle" }, word) then
        words[word:gsub("s$", "") .. ""] = true
      end
    end
    return words
  end

  function _G.wrong_keys()
    local wrong = {}
    for _, line in ipairs(vim.fn.readfile("keys")) do
      local purpose, key = line:match("^(.-)\t(.*)$")
      local lhs = key:gsub("^(F%d+)$", "<%1>")
      local description = _G.description_of(lhs)
      local topics = topics_of(purpose)
      if not description or not vim.iter(vim.spairs(topics_of(description))):any(function(word)
        return topics[word]
      end) then
        table.insert(wrong, ("%s is %s, not %s"):format(key, description or "no key", purpose))
      end
    end
    for _, key in ipairs(vim.fn.readfile("leader_keys")) do
      if not _G.description_of(key) then
        table.insert(wrong, key .. " is no key")
      end
    end
    return table.concat(wrong, "; ")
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
    elseif parsed.cmd == "Lazy" then
      local name = parsed.args[1]
      if name and not require("lazy.view.config").commands[name] then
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

child.wait_for("_G.wrong_keys() == ''", 5000)
child.report("keys", child.lua("return _G.wrong_keys()"))

child.lua("vim.cmd.edit('.')")
child.report("directory", child.wait_for("#Snacks.picker.get({ source = 'explorer' }) == 1", 5000))
LUA

test_commands_exist() {
  assert_greater_than ${#${(f)"$(<commands)"}} 5 "the pages should have commands"
  assert_empty "${fact[commands]-(not reported)}"
}

test_keys_do_what_the_page_says() {
  assert_greater_than ${#${(f)"$(<keys)"}} 5 "the page should have keys"
  assert_empty "${fact[keys]-(not reported)}"
}

# The page says so about "vi .".
test_a_directory_opens_in_the_explorer() {
  assert_equals "${fact[directory]-(not reported)}" true
}

run_test_functions
run_tests
