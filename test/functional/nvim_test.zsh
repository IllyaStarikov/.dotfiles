#!/usr/bin/env zsh
# The Neovim configuration as a whole: it starts without a complaint and edits a file.
#
# The other nvim_*_test.zsh files and unit/nvim cover what the single modules do. Only the cases
# with every plugin loaded need the installed plugins.

source "${0:A:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

describe "The complete Neovim configuration"

nvim_sandbox_init || exit $?
trap 'nvim_sandbox_cleanup; nvim_full_cleanup' EXIT

# =============================================================================
# WITHOUT PLUGINS
# =============================================================================

test_case "A saved edit can be undone after a restart"
print 'before' >"$NVIM_SANDBOX/work/notes.txt"
nvim_sandbox_config notes.txt <<'LUA'
vim.api.nvim_set_current_line("after")
vim.cmd("silent write")
LUA
nvim_sandbox_config notes.txt <<'LUA' && pass
assert(vim.api.nvim_get_current_line() == "after", "the edit was not saved")
vim.cmd("silent undo")
assert(vim.api.nvim_get_current_line() == "before", "nothing was undone")
LUA

# =============================================================================
# WITH EVERY PLUGIN
# =============================================================================

# The installed plugins, with a matcher for blink.cmp that belongs to another release. blink.cmp
# would download the right one into its directory, and note in the file version that it did.
if command -v nvim >/dev/null && nvim_plugins_synced; then
  installed="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
  export XDG_DATA_HOME="${TEST_TMP_DIR:A}/data"
  matcher="$XDG_DATA_HOME/nvim/lazy/blink.cmp/target/release"
  mkdir -p "$matcher"
  touch "$matcher"/libblink_cmp_fuzzy.{dylib,so}
  print -n v1.0.0 >"$matcher/version"
  # lazy.nvim does not take a link for a plugin, so only the entries of each one are links.
  for plugin in "$installed"/lazy/*(-/); do
    mkdir -p "$XDG_DATA_HOME/nvim/lazy/${plugin:t}"
    links=()
    for entry in "$plugin"/*(D); do
      [[ "$entry" == */blink.cmp/target ]] || links+=("$entry")
    done
    ln -s "${links[@]}" "$XDG_DATA_HOME/nvim/lazy/${plugin:t}/"
  done
  [[ -d "$installed/site" ]] && ln -s "$installed/site" "$XDG_DATA_HOME/nvim/"
fi

test_case "The plugins are installed"
if nvim_full_setup; then
  pass
else
  run_tests
  exit
fi

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git() {
  command git -C "$NVIM_FULL_FILES" -c user.name=test -c user.email=test@example.com "$@"
}
print 'print(1)' >"$NVIM_FULL_FILES/app.py"
git init --quiet
git add app.py
git commit --quiet --message "add app.py"

nvim_full_run app.py <<'LUA'
-- which-key is one of the plugins that load once the screen has been drawn.
child.wait_for([[package.loaded["which-key"] ~= nil]])
child.report("load_errors", child.lua([[
  local errors = vim.g.dotfiles_load_errors
  return errors and table.concat(errors, " ") or "init.lua did not run to its end"
]]))
child.report("messages", child.lua("return vim.fn.execute('messages')"))
child.report("notifications", child.lua([[
  if not Snacks then
    return "snacks.nvim, which shows them, is not loaded"
  end
  return vim.iter(Snacks.notifier.get_history()):map(function(item)
    return item.msg
  end):join(" ")
]]))

child.keys("Goprint(2)<Esc>:write<CR>")
child.report("changed_lines", child.wait_for("(vim.b.gitsigns_status_dict or {}).added == 1"))
child.wait_for([[package.loaded["blink.cmp.completion"] ~= nil]])
child.report("messages_after_editing", child.lua("return vim.fn.execute('messages')"))
child.report("undo_file", child.lua("return vim.fn.undofile(vim.fn.expand('%:p'))"))
LUA

expect_fact "Every module of the configuration loads" load_errors ""
expect_fact "Starting leaves no message" messages ""
expect_fact "Starting shows no notification" notifications ""
expect_fact "The new line is marked as changed in git" changed_lines true

expect_fact "Editing leaves no message" messages_after_editing ""

test_case "The installed plugins are only read"
assert_equals "$(cat "$matcher/version")" v1.0.0 && pass

test_case "Mason does not start to download its packages"
if [[ -e "$XDG_DATA_HOME/nvim/mason" ]]; then
  fail "It made $(cd "$XDG_DATA_HOME/nvim" && find mason)"
else
  pass
fi

test_case "It is written to the file"
assert_equals "$(cat "$NVIM_FULL_FILES/app.py")" $'print(1)\nprint(2)' && pass

test_case "Its undo history stays in the home directory of the test"
assert_equals "${fact[undo_file]-}" \
  "$XDG_DATA_HOME/nvim/undo/${NVIM_FULL_FILES//\//%}%app.py" \
  && assert_file_exists "${fact[undo_file]}" && pass

run_tests
