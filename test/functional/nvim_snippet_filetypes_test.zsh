#!/usr/bin/env zsh
# Checks which snippets plugins/snippets.lua offers in filetypes that have no snippet file of
# their own, together with the installed friendly-snippets, and what it asks of LuaSnip.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup LuaSnip friendly-snippets || exit 77

# Usage: run, with Lua on stdin.
run() {
  {
    cat <<'LUA'
local child = embed.start({ "friendly-snippets", "LuaSnip" })
child.lua([[
  require("plugins.snippets").setup()

  -- How many snippets with each trigger a buffer of this filetype gets.
  function _G.triggers(ft)
    vim.cmd("enew!")
    vim.bo.filetype = ft
    local ls, count = require("luasnip"), {}
    for _, source in ipairs(ls.get_snippet_filetypes()) do
      for _, snippet in ipairs(ls.get_snippets(source)) do
        count[snippet.trigger] = (count[snippet.trigger] or 0) + 1
      end
    end
    return count
  end
]])
LUA
    cat
    print -r -- "child.stop()"
  } | nvim_embed_run
}

test_related_filetypes_share_the_custom_snippets() {
  local out="$(run <<'LUA'
for ft, trigger in vim.spairs({
  bash = "errexit",
  javascriptreact = "desa",
  typescript = "desa",
  typescriptreact = "desa",
  zsh = "errexit",
}) do
  print(ft, trigger, child.lua("return triggers(...)", ft)[trigger] or 0)
end
LUA
)"
  assert_equals "$out" $'bash errexit 1
javascriptreact desa 1
typescript desa 1
typescriptreact desa 1
zsh errexit 1'
}

test_friendly_snippets_stay_available_for_typescript_and_react() {
  local out="$(run <<'LUA'
-- A trigger that only friendly-snippets defines.
for _, ft in ipairs({ "typescript", "typescriptreact" }) do
  print(ft, child.lua("return triggers(...)", ft).iface)
end
LUA
)"
  assert_equals "$out" $'typescript 1\ntypescriptreact 1'
}

test_shell_triggers_are_offered_once() {
  local out="$(run <<'LUA'
for _, ft in ipairs({ "sh", "bash", "zsh" }) do
  local total = 0
  for trigger, count in vim.spairs(child.lua("return triggers(...)", ft)) do
    total = total + 1
    if count > 1 then
      print(ft, trigger, count)
    end
  end
  print(ft, total > 10)
end
LUA
)"
  assert_equals "$out" $'sh true\nbash true\nzsh true'
}

test_setup_asks_only_for_what_luasnip_documents() {
  local out="$(nvim_embed_run <<'LUA'
local child = embed.start({ "friendly-snippets", "LuaSnip" })
child.lua([[
  -- The bullet of a deprecated setting says so before its colon.
  local documented = {}
  for line in io.lines(vim.env.NVIM_TEST_DATA .. "/lazy/LuaSnip/DOC.md") do
    local name = line:match("^%- `([%w_]+)`:")
    if name then
      documented[name] = true
    end
  end

  _G.settings, _G.undocumented, _G.missing_modules = 0, {}, {}
  local config = require("luasnip").config
  local set_config = config.set_config
  config.set_config = function(settings)
    for name in vim.spairs(settings) do
      _G.settings = _G.settings + 1
      if not documented[name] then
        table.insert(_G.undocumented, name)
      end
    end
    return set_config(settings)
  end

  local real_require = require
  function _G.require(name)
    local found, result = pcall(real_require, name)
    if found then
      return result
    end
    if vim.startswith(name, "luasnip.") then
      table.insert(_G.missing_modules, name)
    end
    error(result, 0)
  end

  require("plugins.snippets").setup()
]])
print("settings checked", child.lua("return _G.settings > 0"))
print("undocumented", child.lua([[return table.concat(_G.undocumented, " ")]]))
print("missing modules", child.lua([[return table.concat(_G.missing_modules, " ")]]))
child.stop()
LUA
)"
  assert_equals "$out" $'settings checked true\nundocumented \nmissing modules '
}

test_finished_snippets_can_be_entered_again() {
  local out="$(run <<'LUA'
child.lua([[vim.cmd.edit("a.txt")]])
child.keys("i")
child.wait_for([[vim.fn.mode() == "i"]])
child.lua([[
  local ls = require("luasnip")
  ls.snip_expand(ls.parser.parse_snippet("x", "<$1>"))
  ls.jump(1)
]])
child.report("at the end", "vim.api.nvim_win_get_cursor(0)", { 1, 2 })
child.lua([[require("luasnip").jump(-1)]])
child.report("back inside", "vim.api.nvim_win_get_cursor(0)", { 1, 1 })
LUA
)"
  assert_equals "$out" $'at the end=[1,2]\nback inside=[1,1]'
}

test_mirrored_text_follows_typing() {
  local out="$(run <<'LUA'
child.lua([[vim.cmd.edit("a.txt")]])
child.keys("i")
child.wait_for([[vim.fn.mode() == "i"]])
child.lua([[
  local ls = require("luasnip")
  ls.snip_expand(ls.parser.parse_snippet("x", "$1 = $1"))
]])
child.keys("ab")
child.report("text", "text()", "ab = ab")
LUA
)"
  assert_equals "$out" "text=ab = ab"
}

run_test_functions
run_tests
