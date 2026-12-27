#!/usr/bin/env zsh
# Test: how src/neovim/work-init.lua and work.lua map a hostname to a work profile.
# Uses a made-up config/hosts.json and a stubbed hostname.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Work machine detection"

private_dir="$NVIM_SANDBOX/dotfiles/.dotfiles.private"
mkdir -p "$private_dir/config"
cat >"$private_dir/config/hosts.json" <<'JSON'
{
  "acme-dev-*": "acme",
  "foo-*": "foo",
  "*.corp.example": "corp",
  "lab?": "lab",
  "exact-host": "exact",
  "web-a-*": "special",
  "web-a-1": "general",
  "web-a*": "general",
  "web-*": "general",
  "web*": "general",
  "we*": "general",
  "w*": "general",
  "*eb-a-1": "general",
  "web-?-1": "general"
}
JSON

# Both modules must agree. $1 is the hostname, $2 the profile or "personal".
detected_as() {
  test_case "$1 is $2"
  TEST_HOST="$1" TEST_PROFILE="$2" nvim_sandbox_driver <<'LUA' && pass
vim.g.dotfiles = vim.env.DOTFILES
package.path = vim.g.dotfiles .. "/src/neovim/?.lua;" .. package.path
vim.fn.hostname = function()
  return vim.env.TEST_HOST
end
local expected = vim.env.TEST_PROFILE
local init = require("work-init").detect_machine_type()
assert(init == expected, "work-init.lua says " .. init)
require("work").apply_overrides()
local profile = vim.g.work_profile or "personal"
assert(profile == expected, "work.lua says " .. profile)
LUA
}

detected_as acme-dev-01 acme
detected_as foo-1 foo
detected_as foobar personal
detected_as fo personal
detected_as x.corp.example corp
detected_as xcorp-example personal
detected_as lab1 lab
detected_as lab12 personal
detected_as exact-host exact
detected_as my-exact-host personal

# The first match in the file wins, even over the exact name, as in the private repo's
# check-machine. There are many general patterns because a lookup that loses the order of the file
# would find the right one of two by luck.
detected_as web-a-1 special

# The rest runs one script per case, with these modules and a hostname that matches nothing.
cat >"$NVIM_SANDBOX/detect.lua" <<'LUA'
vim.g.dotfiles = vim.env.DOTFILES
package.path = vim.g.dotfiles .. "/src/neovim/?.lua;" .. package.path
vim.fn.hostname = function()
  return "short"
end
return require("work-init")
LUA

test_machine_type_from_the_shell_identifies_the_machine() {
  mkdir -p "$private_dir/companies/acme"
  print 'return { setup = function() vim.g.acme_setup = 1 end }' \
    >"$private_dir/companies/acme/work_nvim.lua"
  nvim_sandbox_driver <<'LUA'
vim.env.MACHINE_TYPE = "acme"
local work_init = dofile(vim.env.NVIM_SANDBOX .. "/detect.lua")
local package_path = package.path
local detected = work_init.detect_machine_type()
assert(detected == "acme" and vim.g.work_machine_type == "acme", "detected " .. detected)
assert(package.path == package_path, "detection changed package.path")
require("work").apply_overrides()
assert(vim.g.work_profile == "acme", "profile: " .. tostring(vim.g.work_profile))
assert(vim.g.acme_setup == 1, "companies/acme/work_nvim.lua did not run")
LUA
}

test_an_inconclusive_machine_type_falls_through_to_the_hostname() {
  nvim_sandbox_driver <<'LUA'
for _, value in ipairs({ "", "personal", "unknown" }) do
  package.loaded["work-init"] = nil
  vim.g.work_machine_type = nil
  vim.env.MACHINE_TYPE = value
  local work_init = dofile(vim.env.NVIM_SANDBOX .. "/detect.lua")
  vim.fn.hostname = function()
    return "acme-dev-01"
  end
  local detected = work_init.detect_machine_type()
  assert(detected == "acme", "MACHINE_TYPE='" .. value .. "' gives " .. detected)
end
LUA
}

test_an_exported_hostname_wins_over_the_system_one() {
  nvim_sandbox_driver <<'LUA'
vim.env.HOSTNAME = "x.corp.example"
local detected = dofile(vim.env.NVIM_SANDBOX .. "/detect.lua").detect_machine_type()
assert(detected == "corp", "detected " .. detected)
LUA
}

test_work_reload_detects_the_machine_again() {
  nvim_sandbox_driver <<'LUA'
local detected = dofile(vim.env.NVIM_SANDBOX .. "/detect.lua").detect_machine_type()
assert(detected == "personal", "detected " .. detected)
require("work").apply_overrides()
assert(vim.g.work_profile == nil, "profile: " .. tostring(vim.g.work_profile))
vim.fn.hostname = function()
  return "foo-1"
end
vim.cmd("WorkReload")
assert(vim.g.work_profile == "foo", "profile: " .. tostring(vim.g.work_profile))
LUA
}

run_test_functions
run_tests
