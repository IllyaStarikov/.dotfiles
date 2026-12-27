#!/usr/bin/env zsh
# Unit tests for src/editorconfig, which every editor on the machine applies to files in
# projects without one of their own. Neovim reads it here and reports what it made of it.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

if ! command -v nvim >/dev/null 2>&1; then
  skip "nvim is not installed"
  exit 77
fi

EDITOR_SANDBOX="${TEST_TMP_DIR:A}/editorconfig"

# Print the options that a new file with the given name gets, and anything Neovim complains
# about: "<indent width> <spaces|tabs> width=<text width> trim=<true|false>".
# Usage: options_of <file name> [Neovim command to run first]
options_of() {
  HOME="$EDITOR_SANDBOX" XDG_STATE_HOME="$EDITOR_SANDBOX/state" NVIM_LOG_FILE=/dev/null \
    nvim --clean --headless -i NONE -n "$EDITOR_SANDBOX/$1" -c "${2:-}" -c 'lua
      local applied = vim.b.editorconfig or {}
      io.stdout:write(("%d %s width=%d trim=%s"):format(
        vim.bo.shiftwidth, vim.bo.expandtab and "spaces" or "tabs", vim.bo.textwidth,
        applied.trim_trailing_whitespace))' -c 'qall!' 2>&1 </dev/null
}

test_code_is_indented_as_the_style_guides_say() {
  assert_equals "$(options_of code.py)" "4 spaces width=100 trim=true"
  assert_equals "$(options_of code.lua)" "2 spaces width=100 trim=true"
  assert_equals "$(options_of code.zsh)" "2 spaces width=100 trim=true"
  assert_equals "$(options_of code.cpp)" "2 spaces width=100 trim=true"
  assert_equals "$(options_of code.rs)" "4 spaces width=100 trim=true"
}

test_makefiles_and_go_use_tabs() {
  assert_equals "$(options_of Makefile)" "4 tabs width=0 trim=true"
  assert_equals "$(options_of GNUmakefile)" "4 tabs width=0 trim=true"
  assert_equals "$(options_of Makefile.am)" "4 tabs width=0 trim=true"
  assert_equals "$(options_of rules.mk)" "4 tabs width=0 trim=true"
  assert_equals "$(options_of code.go)" "4 tabs width=0 trim=true"
}

# Two blanks at the end of a line are a line break in Markdown.
test_markdown_keeps_trailing_blanks() {
  assert_equals "$(options_of note.md)" "2 spaces width=100 trim=false"
}

# Blanks at the end of a line, and a missing last newline, are part of what a patch changes.
test_saving_a_patch_leaves_it_as_it_is() {
  local name content=$' context  \n+added  \n \n+no newline'
  for name in fix.patch addp-hunk-edit.diff; do
    print -rn -- "$content" >"$EDITOR_SANDBOX/$name"
    options_of "$name" write >/dev/null
    assert_equals "$(<"$EDITOR_SANDBOX/$name")" "$content"
    assert_equals "$(wc -c <"$EDITOR_SANDBOX/$name" | tr -d ' ')" "${#content}" "$name grew"
  done
}

test_tab_separated_values_keep_their_tabs_and_empty_columns() {
  assert_equals "$(options_of table.tsv)" "2 tabs width=0 trim=false"
}

test_other_files_get_the_defaults() {
  assert_equals "$(options_of settings.unknown)" "2 spaces width=0 trim=true"
}

mkdir -p "$EDITOR_SANDBOX"
cp "$DOTFILES_DIR/src/editorconfig" "$EDITOR_SANDBOX/.editorconfig"
run_test_functions
run_tests
