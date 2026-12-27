#!/usr/bin/env zsh
# Clones every Neovim plugin from GitHub at the commit that lazy-lock.json pins, which
# shows that a new machine can still get what the lock file names.
#
# It needs the network and downloads a lot, so nothing runs it by default:
#
#   NETWORK_TESTS=1 ./test/runner.zsh functional/optional_plugin_test.zsh
#
# It only clones. A full start of the configuration in an empty home would compile plugins
# with cargo and install every Mason tool through npm, for several minutes on all cores.

export DOTFILES_DIR="${DOTFILES_DIR:-${0:A:h:h:h}}"
if [[ -z "${TEST_TMP_DIR:-}" ]]; then
  # Without the runner, nothing else removes the clones, which are large.
  export TEST_TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nvim-plugins.XXXXXX")"
  trap 'rm -rf "$TEST_TMP_DIR"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
fi
source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

describe "Installing the Neovim plugins"

if [[ "${NETWORK_TESTS:-0}" != 1 ]]; then
  skip_file "downloads every Neovim plugin; set NETWORK_TESTS=1 to run it"
fi
for tool in nvim git; do
  command -v $tool >/dev/null || skip_file "$tool is not installed"
done

readonly LOCK="$DOTFILES_DIR/src/neovim/lazy-lock.json"
readonly WORK="$TEST_TMP_DIR/plugins"
readonly LOG="$WORK/clone.log"

# An empty home, with a copy of the configuration because lazy.nvim writes the lock file
# that is next to it.
export HOME="$WORK/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
cp -R "$DOTFILES_DIR/src/neovim" "$XDG_CONFIG_HOME/nvim"

cat >"$WORK/clone.lua" <<'LUA'
-- Read the plugin list of the configuration, then let lazy.nvim clone it.
local spec, opts
package.loaded.lazy = {
  setup = function(...)
    spec, opts = ...
  end,
}
dofile(vim.fn.stdpath("config") .. "/plugins.lua")
package.loaded.lazy = nil

-- That has cloned the latest release of lazy.nvim, which does not move itself to its pin.
local lock_file = io.open(vim.fn.stdpath("config") .. "/lazy-lock.json")
local pin = vim.json.decode(lock_file:read("*a"))["lazy.nvim"]
lock_file:close()
if pin then
  local lazy_dir = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
  print(vim.fn.system({ "git", "-C", lazy_dir, "checkout", "--quiet", pin.commit }))
end

-- Keep only what says where a plugin comes from. Its other fields build, configure or load
-- it, or leave it out on some machines.
local origin = { "url", "name", "branch", "tag", "commit", "version", "submodules" }
local function clone_only(item)
  if type(item) == "string" then
    item = { item }
  elseif #item > 1 or vim.islist(item) then
    return vim.tbl_map(clone_only, item)
  end
  local plugin = { item[1], build = false, lazy = true }
  for _, field in ipairs(origin) do
    plugin[field] = item[field]
  end
  if item.dependencies then
    plugin.dependencies = clone_only(item.dependencies)
  end
  return plugin
end

opts = vim.tbl_deep_extend("force", opts or {}, {
  install = { missing = true },
  rocks = { enabled = false },
  -- The cache names its files after whole paths, which are too long below some temp dirs.
  performance = { cache = { enabled = false } },
})
require("lazy").setup(clone_only(spec), opts)
LUA

lock_before="$(<$LOCK)"
nvim --headless -i NONE -u "$WORK/clone.lua" +qa >"$LOG" 2>&1 </dev/null

test_every_pinned_plugin_is_cloned_at_its_commit() {
  local line plugins="$XDG_DATA_HOME/nvim/lazy" dir commit
  local -A pin
  while IFS= read -r line; do
    [[ "$line" =~ '^ *"([^"]+)": .*"commit": "([0-9a-f]+)"' ]] && pin[$match[1]]="$match[2]"
  done <"$LOCK"
  assert_greater_than "${#pin}" 0 "no plugin found in $LOCK" || return

  for name in ${(ko)pin}; do
    commit="$(git -C "$plugins/$name" rev-parse HEAD 2>&1)"
    assert_equals "$commit" "$pin[$name]" "$name"
  done
  for dir in "$plugins"/*(N/); do
    [[ -n "${pin[${dir:t}]:-}" ]] || fail "${dir:t} is not in the lock file"
  done
}

test_the_lock_file_of_the_repo_is_unchanged() {
  assert_equals "$(<$LOCK)" "$lock_before"
}

run_test_functions
(( FAILED )) && { print "End of the output of lazy.nvim:"; tail -n 40 "$LOG"; }
run_tests
exit $(( FAILED > 0 ))
