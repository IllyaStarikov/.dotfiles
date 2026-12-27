#!/usr/bin/env zsh
# Test: the options that src/neovim/core/*.lua and ui.lua set.
#
# Runs the config without plugins in a sandbox (see test/lib/nvim_sandbox.zsh) and compares the
# global values. An editor option that a plugin or a filetype changes later is not covered here.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT
unset TERM_PROGRAM # autocmds.lua has settings for WezTerm

describe "Neovim core options"

test_options_have_the_chosen_values() {
  nvim_sandbox_config <<'LUA'
local wrong = {}
for file, options in pairs({
  ["core/options.lua"] = {
    clipboard = "unnamedplus",
    completeopt = "menu,menuone,noselect",
    scrolloff = 8,
    sidescrolloff = 8,
    timeoutlen = 500, -- which-key opens after this
    updatetime = 300,
    virtualedit = "block",
  },
  ["core/search.lua"] = {
    gdefault = false, -- it would turn the g flag of every :s command around
    hlsearch = true,
    ignorecase = true,
    incsearch = true,
    smartcase = true,
  },
  ["core/backup.lua"] = {
    swapfile = false,
    undofile = true,
    undolevels = 50000,
    undoreload = 50000,
    writebackup = true, -- without a swap file, all that survives a failed write
  },
  ["core/indentation.lua"] = {
    expandtab = true,
    shiftwidth = 2,
    smartindent = true,
    softtabstop = 2,
    tabstop = 2,
  },
  ["core/folding.lua"] = {
    foldcolumn = "1",
    foldexpr = "v:lua.vim.treesitter.foldexpr()",
    foldlevelstart = 99,
    foldmethod = "expr",
  },
  ["core/performance.lua"] = {
    maxmempattern = 50000,
    redrawtime = 10000,
    synmaxcol = 4096,
    ttimeoutlen = 10,
  },
  ["ui.lua"] = {
    cursorline = true,
    number = true,
    relativenumber = true,
    signcolumn = "yes",
    splitbelow = true,
    splitright = true,
    termguicolors = true,
  },
}) do
  for name, expected in pairs(options) do
    local actual = vim.go[name]
    if actual ~= expected then
      local message = "%s: %s should be %s, but is %s"
      table.insert(wrong, message:format(file, name, vim.inspect(expected), vim.inspect(actual)))
    end
  end
end
table.sort(wrong)
assert(#wrong == 0, table.concat(wrong, "\n"))
LUA
}

test_cursor_events_are_less_frequent_in_wezterm() {
  TERM_PROGRAM=WezTerm nvim_sandbox_config <<'LUA'
assert(vim.go.updatetime == 4000, "updatetime is " .. vim.go.updatetime)
LUA
}

# The Neovim that runs this code stands for the terminal on the local machine: what the one on the
# remote machine copies with OSC 52 arrives in its clipboard.
test_a_yank_over_ssh_reaches_the_clipboard_of_the_local_machine() {
  # In place of the clipboard of the machine that runs the test, which must not change.
  local bin="$NVIM_SANDBOX/bin" name
  mkdir -p "$bin"
  for name in pbcopy pbpaste wl-copy wl-paste xclip xsel; do
    print '#!/bin/sh\nexit 1' >"$bin/$name"
    chmod +x "$bin/$name"
  done
  PATH="$bin:$PATH" nvim_sandbox_driver <<'LUA'
local copied
local function copy(lines)
  copied = table.concat(lines, "|")
end
local function paste()
  return { "asked the terminal" }
end
vim.g.clipboard = {
  name = "local machine",
  copy = { ["+"] = copy, ["*"] = copy },
  paste = { ["+"] = paste, ["*"] = paste },
}
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
local ui = driver.start({ "--cmd", "let $SSH_TTY = '/dev/pts/1'" })
ui.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'some text' })")
ui.lua("vim.api.nvim_input('yy')")
driver.wait_for("the yanked line", function()
  return copied ~= nil
end)
assert(copied == "some text|", copied)

-- Most terminals do not answer when a program asks for the clipboard, and Neovim would wait.
ui.lua("vim.api.nvim_input('p')")
driver.wait_for("the pasted line", function()
  return ui.lua("return vim.api.nvim_buf_line_count(0)") == 2
end)
local pasted = ui.lua("return vim.fn.getline(2)")
assert(pasted == "some text", pasted)
ui.stop()
LUA
}

run_test_functions
run_tests
