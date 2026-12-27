#!/usr/bin/env zsh
# Test: the module loading helpers of src/neovim/utils.lua, with made-up modules.
# core_commands_test.zsh covers get_visual_selection().

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim utils"

# Module "good" loads, "broken" fails while loading and "missing" does not exist.
cat >"$NVIM_SANDBOX/utils_env.lua" <<'LUA'
local env = { messages = {}, good = { name = "good" } }
package.path = vim.env.DOTFILES .. "/src/neovim/?.lua;" .. package.path
package.preload.good = function()
  return env.good
end
package.preload.broken = function()
  error("broken on purpose")
end
vim.notify = function(message, level)
  table.insert(env.messages, { text = message, level = level })
end

-- Expect that the only notification so far is an error with these texts in it
function env.expect_error(...)
  assert(#env.messages == 1, "expected one notification: " .. vim.inspect(env.messages))
  local message = table.remove(env.messages)
  assert(message.level == vim.log.levels.ERROR, "level: " .. tostring(message.level))
  for _, text in ipairs({ ... }) do
    assert(message.text:find(text, 1, true), text .. " is not in: " .. message.text)
  end
end

function env.expect_none()
  assert(#env.messages == 0, "unexpected: " .. vim.inspect(env.messages))
end

env.utils = require("utils")
return env
LUA

test_safe_require_returns_the_module_or_reports_why_not() {
  nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/utils_env.lua")
local module, ok = env.utils.safe_require("good")
assert(module == env.good and ok == true, vim.inspect({ module, ok }))
env.expect_none()
module, ok = env.utils.safe_require("broken")
assert(module == nil and ok == false, vim.inspect({ module, ok }))
env.expect_error("broken", "broken on purpose")
module, ok = env.utils.safe_require("missing")
assert(module == nil and ok == false, vim.inspect({ module, ok }))
env.expect_error("missing")
LUA
}

test_batch_require_loads_the_rest_after_a_failure() {
  nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/utils_env.lua")
local loaded, errors = env.utils.batch_require({ "broken", "missing", "good" })
assert(vim.deep_equal(loaded, { good = env.good }), vim.inspect(loaded))
assert(#errors == 2, vim.inspect(errors))
assert(vim.startswith(errors[1], "broken: ") and vim.startswith(errors[2], "missing: "), errors[1])
env.expect_error("broken on purpose", "missing")
loaded, errors = env.utils.batch_require({ "good" })
assert(loaded.good == env.good and #errors == 0, vim.inspect(errors))
env.expect_none()
LUA
}

test_protected_call_passes_arguments_and_reports_errors() {
  nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/utils_env.lua")
local result, ok = env.utils.protected_call(math.max, "max", 3, 7)
assert(result == 7 and ok == true, vim.inspect({ result, ok }))
env.expect_none()
result, ok = env.utils.protected_call(error, "the thing", "went wrong")
assert(result == nil and ok == false, vim.inspect({ result, ok }))
env.expect_error("the thing", "went wrong")
LUA
}

test_setup_plugin_passes_the_options_and_reports_errors() {
  nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/utils_env.lua")
local options, seen = { a = 1 }, nil
env.good.setup = function(given)
  seen = given
end
local plugin, ok = env.utils.setup_plugin("good", options)
assert(seen == options, "setup() got " .. vim.inspect(seen))
assert(plugin == env.good and ok == true, vim.inspect({ plugin, ok }))
env.expect_none()
env.good.setup = function()
  error("bad option")
end
plugin, ok = env.utils.setup_plugin("good", options)
assert(plugin == nil and ok == false, vim.inspect({ plugin, ok }))
env.expect_error("good.setup", "bad option")
LUA
}

test_load_config_runs_the_module_or_reports_why_not() {
  nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/utils_env.lua")
assert(env.utils.load_config("good") == env.good, "a plain table is the result")
env.good.setup = function()
  return "setup"
end
assert(env.utils.load_config("good") == "setup", "setup() did not run")
package.preload.callable = function()
  return function()
    return "called"
  end
end
assert(env.utils.load_config("callable") == "called", "the function did not run")
env.expect_none()
assert(env.utils.load_config("broken") == nil, "a broken module gave a result")
env.expect_error("broken on purpose")
LUA
}

run_test_functions
run_tests
