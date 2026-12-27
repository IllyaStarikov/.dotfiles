#!/usr/bin/env zsh
# Presses the emphasis keys that plugins/markdown-editing.lua sets up in the installed
# markdown.nvim.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup markdown.nvim || exit 77

# Usage: press <keys> <line>. Prints what the keys make of the line, typed on its last word.
press() {
  {
    print -r -- "local keys, line = [[$1]], [[$2]]"
    cat <<'LUA'
local child = embed.start({ "markdown.nvim" })
child.lua([=[
  require("plugins.markdown-editing")
  vim.cmd.edit("note.md")
  vim.api.nvim_set_current_line(...)
  vim.cmd("normal! $")
  vim.fn.search([[\a]], "bc") -- not on the markers after the word
]=], line)
child.keys(keys)
child.wait_for(("text() ~= %q"):format(line))
print(child.lua("return text()"))
LUA
  } | nvim_embed_run
}

test_styles_are_toggled_over_a_motion() {
  assert_equals "$(press gsiwb "some text")" "some **text**" "bold word" &&
    assert_equals "$(press gsiwb "some **text**")" "some text" "bold word again"
}

test_styles_are_toggled_on_the_line() {
  assert_equals "$(press gssi "some text")" "*some text*" "italic" &&
    assert_equals "$(press gsss "some text")" "~~some text~~" "strikethrough"
}

test_styles_are_toggled_on_a_selection() {
  assert_equals "$(press viwgsc "some text")" 'some `text`'
}

test_styles_are_deleted_and_changed() {
  assert_equals "$(press gsdb "some **text**")" "some text" "delete" &&
    assert_equals "$(press gsrbi "some **text**")" "some *text*" "change"
}

run_test_functions
run_tests
