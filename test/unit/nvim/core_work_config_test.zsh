#!/usr/bin/env zsh
# Test: how src/neovim/work.lua loads companies/<name>/work_nvim.lua and what it reports.
# The private repo is a made-up one with the company "acme".

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Work configuration"

private_dir="$NVIM_SANDBOX/dotfiles/.dotfiles.private"
acme_dir="$private_dir/companies/acme"

# Records every notification. The hostname decides the profile: acme-1 is acme, home is personal.
cat >"$NVIM_SANDBOX/work_env.lua" <<'LUA'
local env = { host = "acme-1", messages = {} }
vim.g.dotfiles = vim.env.DOTFILES
package.path = vim.g.dotfiles .. "/src/neovim/?.lua;" .. package.path
vim.fn.hostname = function()
  return env.host
end
vim.notify = function(message, level)
  table.insert(env.messages, { text = message, level = level })
end

-- The notifications since the last call
function env.take()
  local messages = env.messages
  env.messages = {}
  return messages
end

-- Expect exactly one notification, with this level and these texts in it
function env.expect_one(level, ...)
  local messages = env.take()
  assert(#messages == 1, "expected one notification: " .. vim.inspect(messages))
  assert(messages[1].level == level, "wrong level: " .. vim.inspect(messages))
  for _, text in ipairs({ ... }) do
    assert(messages[1].text:find(text, 1, true), text .. " is not in: " .. messages[1].text)
  end
end

function env.expect_none()
  local messages = env.take()
  assert(#messages == 0, "unexpected: " .. vim.inspect(messages))
end

env.work = require("work")
return env
LUA

# Start from a private repo whose only company file is work_nvim.lua with the text $1.
# Without an argument the company has no work_nvim.lua.
private_repo() {
  rm -rf "$private_dir"
  mkdir -p "$private_dir/config" "$acme_dir"
  print '{ "acme-*": "acme" }' >"$private_dir/config/hosts.json"
  (( $# == 0 )) || print -r -- "$1" >"$acme_dir/work_nvim.lua"
}

# The broken work_nvim.lua $1 is reported once with the text $2, at startup and by :WorkReload.
reports_broken_config() {
  private_repo "$1"
  EXPECTED="$2" nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/work_env.lua")
local ERROR = vim.log.levels.ERROR
local applied = env.work.apply_overrides()
env.expect_one(ERROR, "companies/acme/work_nvim.lua", vim.env.EXPECTED)
assert(applied == false, "apply_overrides() returned " .. tostring(applied))
vim.cmd("WorkReload")
env.expect_one(ERROR, "companies/acme/work_nvim.lua", vim.env.EXPECTED)
LUA
}

test_a_syntax_error_is_reported() {
  reports_broken_config 'not lua (' "unexpected symbol"
}

test_a_module_without_setup_is_reported() {
  reports_broken_config 'return {}' "setup"
}

test_a_file_that_returns_nothing_is_reported() {
  reports_broken_config 'vim.g.acme_loaded = 1' "setup"
}

test_a_runtime_error_in_setup_is_reported() {
  reports_broken_config 'return { setup = function() error("acme is down") end }' "acme is down"
}

test_a_working_config_is_applied_and_reloaded() {
  private_repo 'return { setup = function() vim.g.acme = (vim.g.acme or 0) + 1 end }'
  nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/work_env.lua")
local private = vim.g.dotfiles .. "/.dotfiles.private"
require("work-init").init() -- as init.lua does, before the rest of the config
assert(env.work.apply_overrides() == true, "apply_overrides() did not return true")
env.expect_none()
assert(vim.g.acme == 1, "setup() ran " .. tostring(vim.g.acme) .. " times")
local expected = { profile = "acme", config_dir = private }
assert(vim.deep_equal(env.work.get_profile(), expected), vim.inspect(env.work.get_profile()))
vim.cmd("WorkStatus")
env.expect_one(
  vim.log.levels.INFO,
  "Work Profile: acme\nConfig Dir: " .. private .. "\nLSP Override: active"
)
vim.cmd("WorkReload")
env.expect_one(vim.log.levels.INFO, "reloaded: acme")
assert(vim.g.acme == 2, "setup() ran " .. tostring(vim.g.acme) .. " times")
LUA
}

test_a_company_without_work_nvim_is_not_an_error() {
  private_repo
  nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/work_env.lua")
assert(env.work.apply_overrides() == true, "apply_overrides() did not return true")
env.expect_none()
assert(vim.g.work_profile == "acme", "profile: " .. tostring(vim.g.work_profile))
vim.cmd("WorkReload")
env.expect_one(vim.log.levels.INFO, "reloaded: acme")
LUA
}

# :WorkReload does not start or stop language servers, so it must not change the flag that says
# whose they are. $1 is the flag before it, as :WorkStatus shows it: active or inactive.
reload_keeps_lsp_override() {
  LSP_OVERRIDE="$1" nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/work_env.lua")
require("work-init").init()
env.work.apply_overrides()
if vim.env.LSP_OVERRIDE == "inactive" then
  vim.g.work_lsp_override = nil -- lsp.lua does this when it starts the standard servers
end
vim.cmd("WorkReload")
env.take()
vim.cmd("WorkStatus")
env.expect_one(vim.log.levels.INFO, "LSP Override: " .. vim.env.LSP_OVERRIDE)
LUA
}

test_reload_keeps_the_lsp_override_of_a_company_without_work_nvim() {
  private_repo
  reload_keeps_lsp_override active && reload_keeps_lsp_override inactive
}

test_reload_keeps_the_lsp_override_when_work_nvim_claims_it() {
  private_repo 'return { setup = function() vim.g.work_lsp_override = true end }'
  reload_keeps_lsp_override active && reload_keeps_lsp_override inactive
}

test_reload_picks_up_an_edited_hosts_file() {
  private_repo
  nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/work_env.lua")
require("work-init").init()
env.work.apply_overrides()
local hosts = vim.g.dotfiles .. "/.dotfiles.private/config/hosts.json"
vim.fn.writefile({ '{ "acme-*": "other" }' }, hosts)
vim.cmd("WorkReload")
env.expect_one(vim.log.levels.INFO, "reloaded: other")
assert(vim.g.work_profile == "other", "profile: " .. tostring(vim.g.work_profile))
assert(vim.g.work_machine_type == "other", "type: " .. tostring(vim.g.work_machine_type))
LUA
}

# Expect a personal machine: silent at startup, and the commands say so. $1 is the hostname.
is_personal() {
  TEST_HOST="$1" nvim_sandbox_driver <<'LUA'
local env = dofile(vim.env.NVIM_SANDBOX .. "/work_env.lua")
env.host = vim.env.TEST_HOST
local work_init = require("work-init")
assert(work_init.init() == false, "work-init.lua set up a work environment")
assert(env.work.apply_overrides() == nil, "apply_overrides() did not return nil")
env.expect_none()
assert(work_init.get_profile().type == "personal", vim.inspect(work_init.get_profile()))
for _, name in ipairs({ "work_profile", "work_config_dir", "work_lsp_override" }) do
  assert(vim.g[name] == nil, name .. " is " .. tostring(vim.g[name]))
end
vim.cmd("WorkStatus")
env.expect_one(vim.log.levels.INFO, "No work environment detected")
vim.cmd("WorkReload")
env.expect_one(vim.log.levels.WARN, "No work profile detected")
LUA
}

test_an_unknown_host_is_personal() {
  private_repo 'error("must not be loaded")'
  is_personal home
}

test_no_private_repo_is_personal() {
  rm -rf "$private_dir"
  is_personal acme-1
}

test_a_malformed_hosts_file_is_personal() {
  local content
  for content in '{ "acme-*": ' '"acme"' ''; do
    private_repo 'error("must not be loaded")'
    print -r -- "$content" >"$private_dir/config/hosts.json"
    is_personal acme-1 || return 1
  done
}

test_early_init_marks_a_work_machine() {
  private_repo
  nvim_sandbox_driver <<'LUA'
dofile(vim.env.NVIM_SANDBOX .. "/work_env.lua").expect_none()
local work_init = require("work-init")
assert(work_init.init() == true, "init() did not return true")
assert(vim.g.work_profile == "acme", "profile: " .. tostring(vim.g.work_profile))
local expected = { type = "acme", active = true, lsp_override = true }
assert(vim.deep_equal(work_init.get_profile(), expected), vim.inspect(work_init.get_profile()))
LUA
}

run_test_functions
run_tests
