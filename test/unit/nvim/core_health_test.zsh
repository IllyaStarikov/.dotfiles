#!/usr/bin/env zsh
# Test: `:checkhealth dotfiles` (src/neovim/lua/dotfiles/health.lua), with a made-up PATH.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim health check"

# A state file, its colorscheme, and the formatter, as on a machine that is set up.
mkdir -p "$NVIM_SANDBOX/home/.config/theme" "$NVIM_SANDBOX/home/.cache/nvim/colors"
print 'export MACOS_THEME="tokyonight_moon"' \
  >"$NVIM_SANDBOX/home/.config/theme/current-theme.sh"
print 'vim.g.colors_name = "tokyonight_moon"' \
  >"$NVIM_SANDBOX/home/.cache/nvim/colors/tokyonight_moon.lua"
print '#!/bin/sh' >"$NVIM_SANDBOX/dotfiles/src/scripts/fixy"
chmod +x "$NVIM_SANDBOX/dotfiles/src/scripts/fixy"

# The only tool that the health check starts. The others just have to be on the PATH.
stand_in "$NVIM_SANDBOX/DevToolsSecurity" <<'SH'
[ -z "$DEVELOPER_MODE" ] || echo "Developer mode is currently $DEVELOPER_MODE."
SH

# report(options) runs the health check and returns its text. options.without lists tools that
# are not installed; options.developer_mode is what macOS says about it: "" for no answer, and
# nil on other systems.
cat >"$NVIM_SANDBOX/health.lua" <<'LUA'
return function(options)
  local bin = vim.fn.tempname()
  vim.fn.mkdir(bin, "p")
  local function tool(name)
    vim.fn.writefile({ "#!/bin/sh" }, bin .. "/" .. name)
    vim.fn.setfperm(bin .. "/" .. name, "rwxr-xr-x")
  end
  for _, name in ipairs({ "git", "rg", "fd", "make", "tree-sitter", "cc" }) do
    if not vim.tbl_contains(options.without or {}, name) then
      tool(name)
    end
  end
  if options.developer_mode then
    vim.env.DEVELOPER_MODE = options.developer_mode
    local name = "/DevToolsSecurity"
    assert(vim.uv.fs_symlink(vim.env.NVIM_SANDBOX .. name, bin .. name))
  end
  local has = vim.fn.has
  vim.fn.has = function(feature)
    if feature == "mac" then
      return options.developer_mode and 1 or 0
    end
    return has(feature)
  end
  vim.env.PATH = bin
  vim.cmd("checkhealth dotfiles")
  local text
  local function complete() -- the last check is about lazy.nvim
    text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    return text:find("dotfiles: plugins.*lazy%.nvim") ~= nil
  end
  assert(vim.wait(10000, complete, 10), "the health check did not finish: " .. text)
  return text
end
LUA

test_a_complete_setup_has_no_errors_and_no_missing_tools() {
  nvim_sandbox_config <<'LUA'
local text = dofile(vim.env.NVIM_SANDBOX .. "/health.lua")({})
assert(text:find("tree-sitter present", 1, true), text)
assert(not text:find("ERROR", 1, true), text)
assert(not text:find("not on PATH", 1, true), text)
assert(not text:find("WARNING [^\n]*[Tt]heme") and not text:find("WARNING [^\n]*fixy"), text)
LUA
}

test_missing_tools_are_reported() {
  nvim_sandbox_config <<'LUA'
local report = dofile(vim.env.NVIM_SANDBOX .. "/health.lua")
local text = report({ without = { "tree-sitter", "cc", "make" } })
for _, tool in ipairs({ "tree%-sitter", "C compiler", "make" }) do
  assert(text:find("WARNING [^\n]*" .. tool), tool .. " is not reported: " .. text)
end
LUA
}

test_a_missing_tree_sitter_comes_with_the_command_that_installs_it() {
  nvim_sandbox_config <<'LUA'
local report = dofile(vim.env.NVIM_SANDBOX .. "/health.lua")
-- The answer about Developer Mode is what makes it a Mac.
local text = report({ without = { "tree-sitter" }, developer_mode = "enabled" })
assert(text:find("brew install tree-sitter-cli", 1, true), text)
vim.cmd("bwipeout!")
text = report({ without = { "tree-sitter" } })
assert(text:find("cargo install tree-sitter-cli", 1, true), text)
assert(not text:find("brew install", 1, true), text)
vim.cmd("bwipeout!")
text = report({ without = { "make" } })
assert(not text:find("tree-sitter-cli", 1, true), text)
LUA
}

test_a_missing_formatter_and_colorscheme_are_reported() {
  nvim_sandbox_config <<'LUA'
vim.fn.setfperm(vim.g.dotfiles .. "/src/scripts/fixy", "rw-r--r--")
vim.fn.delete(vim.env.XDG_CACHE_HOME .. "/nvim/colors/tokyonight_moon.lua")
local text = dofile(vim.env.NVIM_SANDBOX .. "/health.lua")({})
assert(text:find("WARNING [^\n]*fixy"), text)
assert(text:find("WARNING [^\n]*tokyonight_moon"), text)
LUA
  local rc=$?
  chmod +x "$NVIM_SANDBOX/dotfiles/src/scripts/fixy"
  print 'vim.g.colors_name = "tokyonight_moon"' \
    >"$NVIM_SANDBOX/home/.cache/nvim/colors/tokyonight_moon.lua"
  return $rc
}

test_developer_mode_is_reported_as_macos_answers() {
  nvim_sandbox_config <<'LUA'
local report = dofile(vim.env.NVIM_SANDBOX .. "/health.lua")
local text = report({ developer_mode = "disabled" })
assert(text:find("sudo DevToolsSecurity -enable", 1, true), text)
vim.cmd("bwipeout!")
text = report({ developer_mode = "enabled" })
assert(not text:find("sudo DevToolsSecurity", 1, true), text)
assert(text:find("OK Developer Mode is on", 1, true), text)
vim.cmd("bwipeout!")
text = report({ developer_mode = "" })
assert(text:find("Developer Mode", 1, true), text)
assert(not text:find("Developer Mode is on", 1, true), text)
LUA
}

test_a_core_module_that_fails_to_load_is_an_error() {
  nvim_sandbox_config --cmd 'lua package.preload.commands = function() error("no commands") end' \
    <<'LUA'
local text = dofile(vim.env.NVIM_SANDBOX .. "/health.lua")({})
assert(text:find("ERROR commands failed to load", 1, true), text)
assert(text:find("OK fixy\n", 1, true), "the other modules are not reported: " .. text)
assert(not text:find("core modules loaded", 1, true), text)
LUA
}

test_the_theme_file_is_looked_up_in_xdg_config_home() {
  nvim_sandbox_config -u "$NVIM_SANDBOX/dotfiles/src/neovim/init.lua" \
    --cmd "let \$XDG_CONFIG_HOME = '$NVIM_SANDBOX/elsewhere'" <<'LUA'
local health = loadfile(vim.g.dotfiles .. "/src/neovim/lua/dotfiles/health.lua")()
local said = {}
for _, kind in ipairs({ "start", "ok", "info", "warn", "error" }) do
  vim.health[kind] = function(message)
    table.insert(said, kind .. ": " .. message)
  end
end
health.check()
local missing = "warn: theme state file missing: " .. vim.env.NVIM_SANDBOX .. "/elsewhere/theme/"
assert(table.concat(said, "\n"):find(missing, 1, true), table.concat(said, "\n"))
LUA
}

run_test_functions
run_tests
