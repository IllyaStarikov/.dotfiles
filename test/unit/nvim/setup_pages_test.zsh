#!/usr/bin/env zsh
# Test: the keys that the migration page in doc/setup gives to people from another editor do what
# it says.
#
# This asks the complete configuration, with the installed plugins. usage_pages_test.zsh checks the
# Neovim commands on the pages in doc/setup.
# unit/config/docs_setup_test.zsh checks everything else on the pages.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

PAGES="$DOTFILES_DIR/doc/setup"

nvim_full_setup || exit $?
trap nvim_full_cleanup EXIT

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
]])

child.wait_for("_G.wrong_keys() == ''", 5000)
child.report("keys", child.lua("return _G.wrong_keys()"))

child.lua("vim.cmd.edit('.')")
child.report("directory", child.wait_for("#Snacks.picker.get({ source = 'explorer' }) == 1", 5000))
LUA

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
