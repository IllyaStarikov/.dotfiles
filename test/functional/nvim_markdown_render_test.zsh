#!/usr/bin/env zsh
# Checks how plugins/markdown-render.lua makes the installed render-markdown.nvim show a file.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup render-markdown.nvim || exit 77

# Usage: run, with Lua on stdin.
run() {
  {
    cat <<'LUA'
local child = embed.start({ "render-markdown.nvim" })
child.lua([[
  require("plugins.markdown-render")

  -- The text that is drawn over, or put into, the first line that contains `text`.
  function _G.drawn(text)
    local row = vim.fn.search("\\V" .. text, "cnw") - 1
    local result = {}
    for name, ns in vim.spairs(vim.api.nvim_get_namespaces()) do
      if vim.startswith(name, "render-markdown") then
        local range = { { row, 0 }, { row, -1 } }
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, range[1], range[2], {
          details = true,
        })) do
          for _, chunk in ipairs(mark[4].virt_text or {}) do
            table.insert(result, vim.trim(chunk[1]))
          end
        end
      end
    end
    return table.concat(result)
  end

  -- Open a file of these lines, with the cursor on the last one.
  function _G.open(...)
    vim.fn.writefile({ ... }, "note.md")
    vim.cmd.edit("note.md")
    vim.cmd("normal! G")
  end
]])
LUA
    cat
    print -r -- "child.stop()"
  } | nvim_embed_run
}

test_the_text_is_drawn_with_the_chosen_symbols() {
  local out="$(run <<'LUA'
child.lua([[
  open(
    "# One", "", "## Two", "",
    "- item", "  - nested", "- [ ] open", "- [x] done", "- [-] half", "",
    "[page](page.md)", "",
    "| a | b |", "| - | - |", "| 1 | 2 |", "",
    "end"
  )
]])
for _, case in ipairs({
  { "# One", "❯" },
  { "## Two", "❯❯" },
  { "- item", "✦" },
  { "- nested", "▪" },
  { "open", "□" },
  { "done", "✓" },
  { "half", "◐" },
  { "[page]", "◉" },
  { "| a", "│ a │ b │" },
}) do
  child.report(case[1], ("drawn(%q)"):format(case[1]), case[2])
end
LUA
)"
  assert_equals "$out" "# One=❯
## Two=❯❯
- item=✦
- nested=▪
open=□
done=✓
half=◐
[page]=◉
| a=│ a │ b │"
}

test_only_the_cursor_line_is_raw_while_typing() {
  local out="$(run <<'LUA'
child.lua([[open("- one", "- two")]])
child.report("other line", "drawn('one')", "✦")
child.keys("A!")
child.wait_for([[text() == "- one|- two!"]])
child.report("mode", "vim.fn.mode()", "i")
child.report("cursor line", "drawn('two')", "")
child.report("other line", "drawn('one')", "✦")
child.report("conceallevel", "vim.wo.conceallevel", 3)
LUA
)"
  assert_equals "$out" "other line=✦
mode=i
cursor line=
other line=✦
conceallevel=3"
}

test_every_option_is_one_the_plugin_knows() {
  local out="$(run <<'LUA'
child.report("problems", [[require("render-markdown.state").validate()]], {})
LUA
)"
  assert_equals "$out" "problems=[]"
}

run_test_functions
run_tests
