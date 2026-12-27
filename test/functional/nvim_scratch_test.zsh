#!/usr/bin/env zsh
# Checks which lines <cr> runs in a scratch buffer (plugins/snacks.lua). The request to
# sniprun's runner is recorded instead of sent, so no code runs.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup snacks.nvim sniprun || exit 77

# Usage: run, with Lua on stdin.
run() {
  {
    cat <<'LUA'
local child = embed.start({ "snacks.nvim", "sniprun" })
child.lua([[
  vim.cmd.edit("start.txt") -- an empty first buffer would open the dashboard
  require("plugins.snacks").setup()
  require("sniprun").setup({})
  _G.ran = "nothing"
  require("sniprun").notify = function(method, first, last)
    _G.ran = ("%s %d-%d"):format(method, first, last)
  end
]])
-- Press keys in a scratch buffer of three lines, starting on the second one.
local function press(ft, keys, expected)
  child.lua(
    [[
      _G.ran = "nothing"
      Snacks.scratch({ ft = ... })
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a = 1", "b = 2", "c = 3" })
      vim.api.nvim_win_set_cursor(0, { 2, 3 })
    ]],
    ft
  )
  child.keys(keys)
  child.report(ft .. " " .. keys, "_G.ran", expected)
end
LUA
    cat
    print -r -- "child.stop()"
  } | nvim_embed_run
}

test_enter_runs_the_whole_scratch_buffer() {
  local out="$(run <<'LUA'
for _, ft in ipairs({ "python", "javascript", "typescript", "sh", "go", "rust" }) do
  press(ft, "<CR>", "run 1-3")
  child.report("cursor", "vim.api.nvim_win_get_cursor(0)", { 2, 3 })
  child.lua("vim.cmd.close()")
end
LUA
)"
  local ft expected=""
  for ft in python javascript typescript sh go rust; do
    expected+="$ft <CR>=run 1-3"$'\ncursor=[2,3]\n'
  done
  assert_equals "$out" "${expected%$'\n'}"
}

test_enter_runs_the_selected_lines() {
  local out="$(run <<'LUA'
press("python", "Vk<CR>", "run 1-2")
child.report("mode", "vim.fn.mode()", "n")
child.lua("vim.cmd.close()")
press("sh", "vj<CR>", "run 2-3")
LUA
)"
  assert_equals "$out" $'python Vk<CR>=run 1-2\nmode=n\nsh vj<CR>=run 2-3'
}

run_test_functions
run_tests
