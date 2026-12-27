#!/usr/bin/env zsh
# Test: what the README files under src/neovim say can be followed.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim README files"

setopt extended_glob
readmes=("$DOTFILES_DIR"/src/neovim/**/README.md(N))

test_relative_links_resolve() {
  local readme target line
  local -a broken
  local -i checked=0
  for readme in $readmes; do
    while IFS= read -r line; do
      while [[ "$line" =~ '\]\(([^)#]+)(#[^)]*)?\)' ]]; do
        target="$match[1]"
        line="${line#*"$MATCH"}"
        [[ "$target" == [a-z]##:* ]] && continue
        checked+=1
        [[ -e "${readme:h}/$target" ]] || broken+=("${readme#$DOTFILES_DIR/}: $target")
      done
    done <"$readme"
  done
  (( checked > 0 )) || { fail "no links found"; return 1; }
  (( $#broken == 0 )) || fail "broken links: ${(j:, :)broken}"
}

test_quoted_module_names_have_no_config_prefix() {
  local found
  found="$(grep -nE "require\(?[\"' ]*config\." $readmes)"
  assert_equals "$found" "" "the modules are core.*, not config.core.*"
}

test_quoted_commands_exist() {
  nvim_sandbox_config <<'LUA'
-- lazy.nvim sends this after startup; some commands are defined only then.
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
-- The sandbox has no plugins, so these are taken on trust.
local from_plugins = { "^Lazy$", "^Mason$", "^MasonUpdate$", "^TS%u%a+$" }
local checked = 0
for _, file in ipairs({ "README.md", "core/README.md" }) do
  for _, line in ipairs(vim.fn.readfile(vim.fn.stdpath("config") .. "/" .. file)) do
    for name in line:gmatch("%f[:]:(%u%a+)") do
      checked = checked + 1
      local known = vim.fn.exists(":" .. name) == 2
      for _, pattern in ipairs(from_plugins) do
        known = known or name:find(pattern) ~= nil
      end
      assert(known, file .. " mentions :" .. name .. ", which does not exist")
    end
  end
end
assert(checked > 0, "no commands found")
LUA
}

run_test_functions
run_tests
