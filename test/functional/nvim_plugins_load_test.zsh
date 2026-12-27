#!/usr/bin/env zsh
# Loads every plugin of the configuration, one after the other, and looks for errors. Most
# plugins wait for a key, a command or a file type, so an option or a module that is gone after
# an update would otherwise show up only when that plugin is used.
#
# The check also runs on a small configuration with broken plugins, to show that it finds them.
# Nothing is installed or downloaded: CI=true turns that off in lazy.nvim, Mason is a stand-in,
# blink.cmp uses the matcher that it does not have to download, and curl and wget reach nothing.

source "${0:A:h:h}/lib/test_helpers.zsh"

command -v nvim >/dev/null 2>&1 || skip_file "nvim is not installed"
nvim_plugins_synced || skip_file "the Neovim plugins are not installed"

readonly SANDBOX="${TEST_TMP_DIR:A}/plugins-load"
readonly PLUGIN_DATA="${${XDG_DATA_HOME:-$HOME/.local/share}:A}/nvim"
mkdir -p "$SANDBOX"/{bin,dotfiles}
# The dotfiles without the private clone, which adds plugins on a work machine.
ln -s "$DOTFILES_DIR/src" "$SANDBOX/dotfiles/src"
print -r -- $'#!/bin/sh\nexit 1' >"$SANDBOX/bin/wget"
# Ollama runs, because plugins/minuet.lua warns when it does not.
print -r -- $'#!/bin/sh\ncase "$*" in *:11434/api/version) exit 0 ;; esac\nexit 1' \
  >"$SANDBOX/bin/curl"
chmod +x "$SANDBOX/bin"/{curl,wget}

# The installed plugins, with a matcher for blink.cmp that belongs to another release. blink.cmp
# would download the right one into its directory, and note in the file version that it did.
readonly MATCHER="$SANDBOX/plugins/blink.cmp/target/release"
mkdir -p "$MATCHER"
print -n v1.0.0 >"$MATCHER/version"
# lazy.nvim does not take a link for a plugin, so only the entries of each one are links.
for plugin in "$PLUGIN_DATA/lazy"/*(-/); do
  mkdir -p "$SANDBOX/plugins/${plugin:t}"
  links=("$plugin"/*(DN))
  links=("${(@)links:#*/blink.cmp/target}")
  (( ${#links} )) && ln -s "${links[@]}" "$SANDBOX/plugins/${plugin:t}/"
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

-- The programs that plugins have started and that have not ended yet, by the ID of the process.
_G.running = {}
local system = vim.system
vim.system = function(cmd, opts, on_exit)
  if type(opts) == "function" then
    opts, on_exit = nil, opts
  end
  if not on_exit then
    return system(cmd, opts)
  end
  local process
  process = system(cmd, opts, function(result)
    _G.running[process.pid] = nil
    on_exit(result)
  end)
  _G.running[process.pid] = table.concat(cmd, " ")
  return process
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
-- blink.cmp has a matcher in Lua as well. For the other one it writes into the directory of the
-- plugin, whenever the installed one is missing or belongs to another release.
package.preload["plugins.completion"] = function()
  local options = dofile(vim.fn.stdpath("config") .. "/plugins/completion.lua")
  options.fuzzy.implementation = "lua"
  return options
end
LUA

# Runs after the configuration. Writes the names of the plugins and the problems to files.
cat >"$SANDBOX/after.lua" <<'LUA'
-- Wait for errors that come later: lazy.nvim reports them in the next turn of the event loop, and
-- a plugin when a program that it started has ended.
local function wait_for_reports()
  repeat
    local ended = vim.wait(10000, function()
      return next(_G.running) == nil
    end, 5)
    vim.wait(20)
  until not ended or next(_G.running) == nil
  for pid, command in pairs(_G.running) do
    table.insert(_G.problems, _G.loading .. ": still running: " .. command)
    _G.running[pid] = nil
  end
end

local function load_all()
  local plugins = require("lazy.core.config").plugins
  local names = vim.fn.sort(vim.tbl_keys(plugins))
  local installed = vim.tbl_filter(function(name)
    return plugins[name]._.installed
  end, names)
  vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
  wait_for_reports()
  for _, name in ipairs(installed) do
    _G.loading = name
    require("lazy").load({ plugins = { name } })
    wait_for_reports()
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
  ln -s "$SANDBOX/plugins" "$home/.local/share/nvim/lazy"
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

# Check what load_plugins found. A plugin that is not installed skips the test, or fails it with
# REQUIRE_NVIM_PLUGINS=1, and must not hide the errors of the others. lazy.nvim reports it as
# well, also for every plugin that depends on it.
assert_plugins_load() {
  local name
  local -a problems=("${(@f)PROBLEMS}")
  for name in "${MISSING[@]}"; do
    problems=("${(@)problems:#*: Plugin $name is not installed}")
  done
  assert_equals "${(F)problems}" "done"
  (( ${#MISSING} )) || return 0
  if [[ "${REQUIRE_NVIM_PLUGINS:-0}" == 1 ]]; then
    fail "not installed: $MISSING"
  else
    skip "not installed: $MISSING"
  fi
}

# Print how assert_plugins_load counts what is in PROBLEMS and MISSING.
# Usage: verdict <value of REQUIRE_NVIM_PLUGINS>
verdict() (
  FAILED=0 SKIPPED=0 REQUIRE_NVIM_PLUGINS="$1"
  assert_plugins_load >/dev/null
  print "$FAILED failed, $SKIPPED skipped"
)

test_a_missing_plugin_skips_or_fails() {
  local PROBLEMS="done" message="startup: Plugin absent is not installed"
  local -a MISSING=()
  assert_equals "$(verdict 1)" "0 failed, 0 skipped" "nothing is wrong"
  MISSING=(absent) PROBLEMS="$message"$'\ndone'
  assert_equals "$(verdict 0)" "0 failed, 1 skipped" "a plugin is missing"
  assert_equals "$(verdict 1)" "1 failed, 0 skipped" "a plugin that has to be there is missing"
  PROBLEMS="good: bad option"$'\n'"$PROBLEMS"
  assert_equals "$(verdict 0)" "1 failed, 1 skipped" "another plugin breaks as well"
}

test_the_check_finds_plugins_that_break() {
  local config="$SANDBOX/fixture" output
  mkdir -p "$config"/plugin-{good,config,module,later,program,dependent}/lua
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
  plugin("program", {
    config = function()
      vim.system({ "sh", "-c", "sleep 0.3; exit 3" }, vim.schedule_wrap(function(result)
        vim.notify("ended with " .. result.code, vim.log.levels.WARN)
      end))
    end,
  }),
  { "nobody/absent", lazy = false },
  plugin("dependent", { dependencies = { "nobody/absent" } }),
}, { lockfile = vim.fn.stdpath("state") .. "/lock.json", install = { missing = false } })
LUA
  load_plugins "$config"
  assert_equals "$INSTALLED" "config dependent good later lazy.nvim module program"
  assert_equals "$MISSING" "absent"
  assert_contains "$PROBLEMS" "startup: too old"
  assert_match "$PROBLEMS" "config: Failed to run .config. for config"
  assert_contains "$PROBLEMS" "bad option"
  assert_match "$PROBLEMS" "module: Failed to run .config. for module"
  assert_contains "$PROBLEMS" "program: ended with 3"
  assert_not_contains "$PROBLEMS" "good: "

  # lazy.nvim reports the missing plugin by itself, and again for the one that depends on it.
  assert_contains "$PROBLEMS" "startup: Plugin absent is not installed"
  assert_contains "$PROBLEMS" "dependent: Plugin absent is not installed"
  output="$(assert_plugins_load)"
  assert_contains "$output" "bad option" "the errors of the others should be reported"
  assert_contains "$output" "not installed: absent"
  assert_not_contains "$output" "Plugin absent is not installed" "one report is enough"
}

test_every_plugin_of_the_configuration_loads() {
  load_plugins "$DOTFILES_DIR/src/neovim"
  assert_plugins_load
  assert_equals "$(<"$MATCHER/version")" v1.0.0 "blink.cmp wrote into the installed plugin"
  (( ${#MISSING} )) && return
  # A few that load late, to know that the real configuration was read.
  assert_greater_than "${INSTALLED[(I)telescope.nvim]}" 0
  assert_greater_than "${INSTALLED[(I)vimtex]}" 0
}

run_test_functions
run_tests
