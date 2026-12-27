#!/usr/bin/env zsh
# Loads every plugin of the configuration, one after the other, and looks for errors. Most
# plugins wait for a key, a command or a file type, so an option or a module that is gone after
# an update would otherwise show up only when that plugin is used.
#
# The check also runs on a small configuration with broken plugins, to show that it finds them.
# Nothing is installed or downloaded: CI=true turns that off in lazy.nvim, Mason is a stand-in,
# and curl and wget always fail.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"

command -v nvim >/dev/null 2>&1 || skip_file "nvim is not installed"
nvim_plugins_synced || skip_file "the Neovim plugins are not installed"

readonly SANDBOX="${TEST_TMP_DIR:A}/plugins-load"
readonly PLUGIN_DATA="${${XDG_DATA_HOME:-$HOME/.local/share}:A}/nvim"
mkdir -p "$SANDBOX"/{bin,dotfiles}
# The dotfiles without the private clone, which adds plugins on a work machine.
ln -s "$DOTFILES_DIR/src" "$SANDBOX/dotfiles/src"
for name in curl wget; do
  print -r -- $'#!/bin/sh\nexit 1' >"$SANDBOX/bin/$name"
  chmod +x "$SANDBOX/bin/$name"
done

# Runs before the configuration.
cat >"$SANDBOX/before.lua" <<'LUA'
_G.problems = {}
_G.loading = "startup"
local function notify(message, level)
  if (level or vim.log.levels.INFO) >= vim.log.levels.WARN then
    table.insert(_G.problems, _G.loading .. ": " .. vim.trim(tostring(message)))
  end
end
-- snacks.nvim puts its own function in place of vim.notify, which must not get past this one.
vim.notify = nil
local meta = getmetatable(vim)
local index = meta.__index
meta.__index = function(self, key)
  if key == "notify" then
    return notify
  end
  return type(index) == "function" and index(self, key) or index[key]
end
meta.__newindex = function(self, key, value)
  if key ~= "notify" then
    rawset(self, key, value)
  end
end

local function nothing() end
vim.lsp.enable = nothing
-- The byte-code cache puts a file's whole path in one file name, which gets too long here.
vim.loader.enable = nothing
for name, module in pairs({
  ["mason"] = { setup = nothing },
  ["mason-lspconfig"] = { setup = nothing },
  ["mason-registry"] = {
    refresh = nothing,
    on = nothing,
    sources = { append = nothing },
    get_installed_package_names = function()
      return {}
    end,
    has_package = function()
      return false
    end,
  },
}) do
  package.preload[name] = function()
    return module
  end
end
LUA

# Runs after the configuration. Writes the names of the plugins and the problems to files.
cat >"$SANDBOX/after.lua" <<'LUA'
local function load_all()
  local plugins = require("lazy.core.config").plugins
  local names = vim.fn.sort(vim.tbl_keys(plugins))
  local installed = vim.tbl_filter(function(name)
    return plugins[name]._.installed
  end, names)
  vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
  vim.wait(20) -- lazy.nvim reports errors in the next turn of the event loop
  for _, name in ipairs(installed) do
    _G.loading = name
    require("lazy").load({ plugins = { name } })
    vim.wait(20)
    if not plugins[name]._.loaded then
      table.insert(_G.problems, name .. ": not loaded")
    end
  end
  vim.fn.writefile(installed, vim.env.REPORT .. ".installed")
  vim.fn.writefile(
    vim.tbl_filter(function(name)
      return not plugins[name]._.installed
    end, names),
    vim.env.REPORT .. ".missing"
  )
end

local ok, err = xpcall(load_all, debug.traceback)
table.insert(_G.problems, ok and "done" or err)
vim.fn.writefile(vim.split(table.concat(_G.problems, "\n"), "\n"), vim.env.REPORT)
vim.cmd("qall!")
LUA

# Set PROBLEMS to what went wrong and then "done", and INSTALLED and MISSING to the plugins.
# Usage: load_plugins <config directory>
load_plugins() {
  local home="$SANDBOX/home" report="$SANDBOX/report" output
  rm -rf "$home" "$report"{,.installed,.missing}
  mkdir -p "$home"/{.config,.cache} "$home/.local/share/nvim" "$home/.local/state/nvim/lazy"
  ln -s "$1" "$home/.config/nvim"
  ln -s "$PLUGIN_DATA/lazy" "$home/.local/share/nvim/lazy"
  [[ -d "$PLUGIN_DATA/site" ]] && ln -s "$PLUGIN_DATA/site" "$home/.local/share/nvim/site"
  # A fresh time of the last check keeps lazy.nvim from fetching updates.
  print "{\"checker\":{\"last_check\":$(date +%s)}}" >"$home/.local/state/nvim/lazy/state.json"

  output="$(
    cd "$home" || exit 1
    unset NVIM NVIM_APPNAME NVIM_DEBUG NVIM_DEBUG_WORK VIMRUNTIME TMUX KITTY_LISTEN_ON
    HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_CACHE_HOME="$home/.cache" \
      XDG_DATA_HOME="$home/.local/share" XDG_STATE_HOME="$home/.local/state" \
      PATH="$SANDBOX/bin:$PATH" CI=true DOTFILES="$SANDBOX/dotfiles" REPORT="$report" \
      timeout 25 nvim --headless -i NONE --cmd "luafile $SANDBOX/before.lua" \
      -c "luafile $SANDBOX/after.lua" 2>&1 </dev/null
  )"
  PROBLEMS="Neovim wrote no report: $output"
  INSTALLED=() MISSING=()
  [[ -f "$report" ]] && PROBLEMS="$(<"$report")"
  [[ -f "$report.installed" ]] && INSTALLED=("${(@f)$(<"$report.installed")}")
  [[ -s "$report.missing" ]] && MISSING=("${(@f)$(<"$report.missing")}")
  return 0
}

test_the_check_finds_plugins_that_break() {
  local config="$SANDBOX/fixture"
  mkdir -p "$config"/plugin-{good,config,module,later}/lua
  print 'return { setup = function() end }' >"$config/plugin-good/lua/good.lua"
  cat >"$config/init.lua" <<'LUA'
vim.opt.runtimepath:prepend(vim.fn.stdpath("data") .. "/lazy/lazy.nvim")
local function plugin(name, spec)
  spec.name, spec.dir = name, vim.fn.stdpath("config") .. "/plugin-" .. name
  spec.lazy = spec.lazy ~= false
  return spec
end
require("lazy").setup({
  plugin("good", { opts = {} }),
  plugin("config", { config = function() error("bad option") end }),
  plugin("module", { main = "gone", opts = {} }),
  plugin("later", {
    lazy = false,
    config = function()
      vim.notify = print
      vim.schedule(function() vim.notify("too old", vim.log.levels.WARN) end)
    end,
  }),
}, { lockfile = vim.fn.stdpath("state") .. "/lock.json" })
LUA
  load_plugins "$config"
  assert_equals "$INSTALLED" "config good later lazy.nvim module"
  assert_contains "$PROBLEMS" "startup: too old"
  assert_match "$PROBLEMS" "config: Failed to run .config. for config"
  assert_contains "$PROBLEMS" "bad option"
  assert_match "$PROBLEMS" "module: Failed to run .config. for module"
  assert_not_contains "$PROBLEMS" "good: "
}

test_every_plugin_of_the_configuration_loads() {
  load_plugins "$DOTFILES_DIR/src/neovim"
  if (( ${#MISSING} )); then
    skip "not installed: $MISSING"
    return
  fi
  assert_equals "$PROBLEMS" "done"
  # A few that load late, to know that the real configuration was read.
  assert_greater_than "${INSTALLED[(I)telescope.nvim]}" 0
  assert_greater_than "${INSTALLED[(I)vimtex]}" 0
}

run_test_functions
run_tests
