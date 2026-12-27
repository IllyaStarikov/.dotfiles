#!/usr/bin/env zsh
# Loads every file in src/neovim/snippets and expands every snippet in it.
#
# This file checks what has to hold for all snippets, so that a new one is covered as soon as it
# is written. snippet_expansion_test.zsh compares the text that single snippets insert.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

describe "Neovim snippets"

nvim_embed_setup LuaSnip || exit 77

# One Neovim, with LuaSnip and without the configuration, does all the work. It prints one line
# per problem, "<check>: <problem>", and each test function looks at the lines of one check.
REPORT="$(nvim_embed_run <<'LUA'
local child = embed.start({ "LuaSnip" })
print(child.lua(
  [==[
    local directory = ...
    local ls = require("luasnip")
    local report, snippets = {}, 0

    -- The treesitter parser for the code in a snippet file
    local PARSERS = {
      c = "c",
      cpp = "cpp",
      java = "java",
      javascript = "javascript",
      python = "python",
      sh = "bash",
      typescript = "typescript",
    }
    -- Snippets that parse only when an empty placeholder is filled in or inside other code
    local FRAGMENTS = {
      c = { "pr" },
      cpp = { "cerr", "cin", "cout", "cref", "fwd", "move", "template" },
      java = { "ctor", "lambda", "souf" },
      javascript = { "exp", "method", "tl" },
    }
    -- One of its alternatives, 2>&1, has no placeholder and ends the choice.
    local LEAVES_CHOICE = { sh = { "redirect" } }

    local function add(check, ...)
      local line = check .. ": " .. string.format(...)
      table.insert(report, (line:gsub("\n", "\\n")))
    end

    local function listed(list, filetype, trigger)
      return vim.list_contains(list[filetype] or {}, trigger)
    end

    -- Expand the trigger as if it had been typed, and go to the last placeholder. On the way, try
    -- every alternative of every choice. Calls `visit` with a description after each change.
    local function walk(filetype, trigger, visit)
      vim.cmd("enew!")
      vim.bo.filetype = filetype
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { trigger })
      vim.api.nvim_win_set_cursor(0, { 1, #trigger })
      assert(ls.expand(), "does not expand")
      visit("as inserted")

      local buf, seen, stop = vim.api.nvim_get_current_buf(), {}, 1
      while true do
        -- A choice stays active at each placeholder inside it, and changing it goes back to the
        -- first of them. Doing that more than once would never end.
        local choice = ls.session.active_choice_nodes[buf]
        if choice and not seen[choice] then
          seen[choice] = true
          local count = #ls.get_current_choices()
          for n = 2, count do
            if not ls.choice_active() then
              if not listed(LEAVES_CHOICE, filetype, trigger) then
                add("choice", "%s.lua: %q: stuck at %d of %d", filetype, trigger, n - 1, count)
              end
              break
            end
            ls.change_choice(1)
            visit(("placeholder %d, alternative %d"):format(stop, n))
          end
        end
        if not ls.jumpable(1) then
          return
        end
        stop = stop + 1
        assert(stop < 50, "jumping forward never ends")
        ls.jump(1)
      end
    end

    vim.o.virtualedit = "onemore" -- lets the cursor sit after the trigger outside insert mode
    local filetypes = vim.fn.getcompletion("", "filetype")
    local files = vim.fn.glob(directory .. "/*.lua", true, true)

    for _, file in ipairs(files) do
      local name = vim.fs.basename(file)
      local filetype = name:gsub("%.lua$", "")
      if filetype == "all" then
        filetype = "lua" -- any filetype that has a comment syntax
      elseif not vim.list_contains(filetypes, filetype) then
        add("file", "%s: there is no filetype of this name", name)
      end

      local loaded, entries = pcall(dofile, file)
      if not loaded then
        add("file", "%s does not load: %s", name, entries)
        entries = {}
      elseif type(entries) ~= "table" or #entries == 0 then
        add("file", "%s returns no snippets", name)
        entries = {}
      end

      local triggers, usable = {}, {}
      for n, entry in ipairs(entries) do
        local trigger = type(entry) == "table" and entry.trigger
        if type(trigger) ~= "string" or trigger == "" then
          add("file", "%s: entry %d has no trigger", name, n)
        elseif vim.list_contains(triggers, trigger) then
          add("file", "%s defines %q twice", name, trigger)
        else
          table.insert(triggers, trigger)
          table.insert(usable, entry)
        end
      end

      local parser = PARSERS[filetype]
      if parser then
        local ok, added = pcall(vim.treesitter.language.add, parser)
        if not (ok and added) then
          add("no parser", "%s", parser)
          parser = nil
        end
      end

      ls.cleanup()
      ls.add_snippets(filetype, usable)
      for _, trigger in ipairs(triggers) do
        snippets = snippets + 1
        local parses = parser and not listed(FRAGMENTS, filetype, trigger)
        local ok, err = pcall(walk, filetype, trigger, function(state)
          if not parses then
            return
          end
          -- A preprocessor directive needs the line break at the end.
          local code = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") .. "\n"
          if vim.treesitter.get_string_parser(code, parser):parse()[1]:root():has_error() then
            add("syntax", "%s: %q, %s: %s", name, trigger, state, code)
          end
        end)
        if not ok then
          add("expansion", "%s: %q: %s", name, trigger, err)
        end
      end
    end
    add("finished", "%d files, %d snippets", #files, snippets)
    return table.concat(report, "\n")
  ]==],
  os.getenv("DOTFILES_DIR") .. "/src/neovim/snippets"
))
child.stop()
LUA
)"

# Usage: expect_none <check>. Fails with the problems that this check found.
expect_none() {
  if [[ "$REPORT" != *"finished: "[1-9]*" files, "[1-9]*" snippets" ]]; then
    fail "Neovim did not get to the end: $REPORT"
    return
  fi
  local -a problems=(${(M)${(f)REPORT}:#$1: *})
  problems=("${(@)problems#$1: }")
  (( ${#problems} == 0 )) || fail "${(F)problems}"
}

test_files_return_snippets_with_unique_triggers() {
  expect_none file
}

test_snippets_expand_and_end() {
  expect_none expansion
}

test_every_alternative_of_a_choice_can_be_reached() {
  expect_none choice
}

test_inserted_code_has_no_syntax_errors() {
  expect_none syntax || return
  local -a missing=(${(M)${(f)REPORT}:#no parser: *})
  missing=(${missing#no parser: })
  (( ${#missing} == 0 )) || skip "Not checked without a treesitter parser: ${(j:, :)missing}"
}

run_test_functions
run_tests
