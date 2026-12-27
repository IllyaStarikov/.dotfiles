#!/usr/bin/env zsh
# Test: the debug log of the Neovim config (src/neovim/logging.lua) and NVIM_LOG_LEVEL.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim debug log"

# Loads logging.lua with a given NVIM_LOG_LEVEL and returns it with the lines it has logged.
cat >"$NVIM_SANDBOX/log.lua" <<'LUA'
package.path = vim.env.DOTFILES .. "/src/neovim/?.lua;" .. package.path
local file = vim.env.XDG_STATE_HOME .. "/nvim/work-debug.log"
return function(level)
  vim.env.NVIM_LOG_LEVEL = level
  package.loaded.logging = nil
  vim.fn.delete(file)
  return require("logging"), function()
    return vim.fn.filereadable(file) == 1 and table.concat(vim.fn.readfile(file), "\n") or ""
  end
end
LUA

test_level_names_work_in_any_case() {
  nvim_sandbox_driver <<'LUA'
local load = dofile(vim.env.NVIM_SANDBOX .. "/log.lua")
for _, level in ipairs({ "debug", "Debug", "DEBUG" }) do
  local logging, logged = load(level)
  logging.debug("TEST", "a detail")
  logging.log(logging.levels.TRACE, "TEST", "too fine")
  assert(logged():find("[DEBUG] [TEST] a detail", 1, true), level .. " logged: " .. logged())
  assert(not logged():find("too fine", 1, true), level .. " logged a trace message")
end
LUA
}

test_an_unknown_level_means_info() {
  nvim_sandbox_driver <<'LUA'
local logging, logged = dofile(vim.env.NVIM_SANDBOX .. "/log.lua")("bogus")
logging.info("TEST", "news")
logging.debug("TEST", "a detail")
assert(logged():find("news", 1, true) and not logged():find("a detail", 1, true), logged())
LUA
}

test_nothing_is_logged_by_default() {
  nvim_sandbox_driver <<'LUA'
local load = dofile(vim.env.NVIM_SANDBOX .. "/log.lua")
for _, level in ipairs({ false, "" }) do
  local logging, logged = load(level or nil)
  logging.info("TEST", "news")
  assert(not logging.is_debug_enabled() and logged() == "", "logged: " .. logged())
end
LUA
}

test_starting_with_a_log_level_enables_the_debug_commands() {
  nvim_sandbox_config --cmd "let \$NVIM_LOG_LEVEL = 'debug'" <<'LUA'
assert(vim.fn.exists(":DebugWork") == 2, ":DebugWork is missing")
local file = vim.fn.stdpath("state") .. "/work-debug.log"
local log = table.concat(vim.fn.readfile(file), "\n")
assert(log:find("Log level: DEBUG", 1, true), log)
LUA
}

run_test_functions
run_tests
