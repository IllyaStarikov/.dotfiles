#!/usr/bin/env zsh
# Checks what plugins/snacks.lua shows with the installed snacks.nvim: the start screen, and the
# windows that take the place of Neovim's own prompts.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup snacks.nvim || exit 77

test_the_dashboard_lists_have_icons() {
  local project="$TEST_TMP_DIR/project"
  mkdir -p "$project/.git"
  print hi >"$project/note.txt"

  local out="$({
    print -r -- "local file = [[$project/note.txt]]"
    cat <<'LUA'
local child = embed.start({ "snacks.nvim" })
child.lua(
  [[
    vim.v.oldfiles = { ... }
    package.loaded["lazy.stats"] = {
      stats = function()
        return { startuptime = 1, loaded = 1, count = 1 }
      end,
    }
    require("plugins.snacks").setup()

    -- The first character of the line that ends in this title, and the line below it.
    function _G.list(title)
      local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
      for i, line in ipairs(lines) do
        if vim.endswith(vim.trim(line), title) then
          local icon = vim.fn.char2nr(vim.trim(line))
          return ("U+%04X over %s"):format(icon, vim.fs.basename(lines[i + 1]):match("^%S+"))
        end
      end
      return "not shown"
    end
  ]],
  file
)
child.report("Files", "list('Files')", "U+F15B over note.txt")
child.report("Projects", "list('Projects')", "U+F07C over project")
child.stop()
LUA
  } | nvim_embed_run)"
  assert_equals "$out" $'Files=U+F15B over note.txt\nProjects=U+F07C over project'
}

test_prompts_open_in_a_window() {
  local out="$(nvim_embed_run <<'LUA'
local child = embed.start({ "snacks.nvim" })
child.lua([[
  vim.cmd.edit("start.txt") -- an empty first buffer would open the dashboard
  require("plugins.snacks").setup()
  vim.ui.input({ prompt = "Name" }, function(name)
    _G.name = name
  end)
]])
child.report("input", "vim.bo.filetype", "snacks_input")
child.wait_for([[vim.fn.mode() == "i"]])
child.keys("Ada")
child.wait_for([[text() == "Ada"]])
child.keys("<CR>")
child.report("name", "_G.name", "Ada")

child.lua([[
  vim.ui.select({ "red", "green" }, { prompt = "Color" }, function(color)
    _G.color = color
  end)
]])
child.report("select", "vim.bo.filetype", "snacks_picker_input")
child.wait_for([[vim.fn.mode() == "i"]])
child.keys("gre")
child.wait_for([[(Snacks.picker.get()[1]:current() or {}).item == "green"]])
child.keys("<CR>")
child.report("color", "_G.color", "green")
child.stop()
LUA
)"
  assert_equals "$out" $'input=snacks_input\nname=Ada\nselect=snacks_picker_input\ncolor=green'
}

run_test_functions
run_tests
