#!/usr/bin/env zsh
# Test: the first start of Neovim on a machine that has no plugins, where src/neovim/plugins.lua
# gets the plugin manager lazy.nvim from GitHub.
#
# Runs the config in a sandbox (see test/lib/nvim_sandbox.zsh) with a stand-in for git, so nothing
# is downloaded. What the plugins do is tested in plugin_spec_behavior_test.zsh and
# functional/nvim_plugins_load_test.zsh, on machines that have them.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim on a machine without plugins"

# The sandbox has an empty plugins.lua. Take the real one, and a lockfile of its own.
config="$NVIM_SANDBOX/dotfiles/src/neovim"
rm "$config"/{plugins.lua,lazy-lock.json}
ln -s "$DOTFILES_DIR/src/neovim/plugins.lua" "$config/"
cp "$DOTFILES_DIR/src/neovim/lazy-lock.json" "$config/"
lazy_dir="$NVIM_SANDBOX/home/.local/share/nvim/lazy/lazy.nvim"

# git notes how it was called, and clones the directory $LAZY_SOURCE. Without one it fails.
mkdir "$NVIM_SANDBOX/bin"
cat >"$NVIM_SANDBOX/bin/git" <<'SH'
#!/bin/sh
echo "$*" >>"$NVIM_SANDBOX/git.log"
for target; do :; done
if [ -z "$LAZY_SOURCE" ]; then
  echo "fatal: unable to access GitHub" >&2
  exit 128
fi
mkdir -p "$(dirname "$target")" && cp -R "$LAZY_SOURCE" "$target"
SH
chmod +x "$NVIM_SANDBOX/bin/git"
export PATH="$NVIM_SANDBOX/bin:$PATH"

# Usage: new_machine, at the start of a test
new_machine() {
  rm -rf "$lazy_dir" "$NVIM_SANDBOX/git.log"
  unset LAZY_SOURCE
}

test_a_headless_start_without_network_fails_with_the_reason() {
  new_machine
  local output rc=0
  output="$(nvim_sandbox_exec --headless -c 'qa!')" || rc=$?
  assert_equals "$rc" 1
  assert_contains "$output" "Failed to clone lazy.nvim: fatal: unable to access GitHub"
}

test_without_network_the_reason_stays_on_the_screen_until_a_key_is_pressed() {
  new_machine
  nvim_sandbox_driver <<'LUA'
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
vim.cmd("enew")
local job = vim.fn.jobstart({ "nvim", "-i", "NONE" }, { term = true })
local function screen()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end
driver.wait_for("the message", function()
  return screen():find("Press any key to exit", 1, true)
end)
assert(screen():find("fatal: unable to access GitHub", 1, true), screen())
assert(vim.fn.jobwait({ job }, 500)[1] == -1, "Neovim did not wait for a key")
vim.fn.chansend(job, "x")
local status = vim.fn.jobwait({ job }, 10000)[1]
assert(status == 1, "after a key: status " .. status)
LUA
}

test_lazy_is_cloned_once_and_gets_the_list_of_plugins() {
  new_machine
  export LAZY_SOURCE="$NVIM_SANDBOX/lazy.nvim"
  mkdir -p "$LAZY_SOURCE/lua/lazy"
  print 'return { setup = function(specs) _G.specs = specs end }' >"$LAZY_SOURCE/lua/lazy/init.lua"
  local start
  for start in first second; do
    nvim_sandbox_config <<'LUA' || return 1
assert(#vim.g.dotfiles_load_errors == 0, vim.inspect(vim.g.dotfiles_load_errors))
local names = vim.tbl_map(function(spec)
  return spec[1]
end, _G.specs)
for _, name in ipairs({
  "lewis6991/gitsigns.nvim",
  "nvim-telescope/telescope.nvim",
  "nvim-treesitter/nvim-treesitter",
}) do
  assert(vim.tbl_contains(names, name), name .. " is not in the list")
end
LUA
  done
  assert_equals "$(<"$NVIM_SANDBOX/git.log")" "clone --filter=blob:none --branch=stable \
https://github.com/folke/lazy.nvim.git $lazy_dir"
}

run_test_functions
run_tests
