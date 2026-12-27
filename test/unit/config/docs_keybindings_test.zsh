#!/usr/bin/env zsh
# Test: the key tables in doc/usage/keybindings list keys that exist, with what they do.
#
# neovim.md is compared with src/neovim/keymaps/KEYMAPS.md, which nvim/keymaps_doc_test.zsh
# compares with the live mappings. That one needs the installed plugins, and this one does not.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

readonly PAGES="$DOTFILES_DIR/doc/usage/keybindings"
readonly KEYMAPS="$DOTFILES_DIR/src/neovim/keymaps/KEYMAPS.md"

# Print each row of the key tables of a page as "keys: action", with every leader key written
# out. In a section titled "Name (`<leader>x`)", KEYMAPS.md leaves <leader> out of the keys.
# Usage: neovim_keys <file>
neovim_keys() {
  awk '
    /^#/ {
      prefix = ""
      if (match($0, /\(`<leader>[a-z]+`/)) prefix = substr($0, RSTART + 10, RLENGTH - 11)
      # The first table lists prefixes and not keys.
      prefixes = /Prefixes$/
      # Keys of the completion menu, which KEYMAPS.md does not have
      skipped = /^### Completion/
    }
    !/^\| `/ || skipped { next }
    {
      gsub(/\\\|/, "\001")
      split($0, cell, /[ ]*\|[ ]*/)
      keys = cell[2]
      if (prefixes) sub(/`<leader>/, "`", keys)
      if (prefixes) sub(/`/, "`prefix ", keys)
      if (prefix != "" && index(keys, "`" prefix) == 1) sub(/`/, "`<leader>", keys)
      line = keys ": " cell[3]
      gsub("\001", "|", line)
      print line
    }
  ' "$1" | LC_ALL=C sort -u
}

test_neovim_keys_are_the_ones_of_the_configuration() {
  local -a listed=("${(@f)$(neovim_keys "$PAGES/neovim.md")}")
  assert_greater_than ${#listed} 150 "the keys should be found"
  assert_contains "${(F)listed}" '`<leader>w|`: Split vertical'
  assert_empty "$(LC_ALL=C comm -23 <(print -rl -- $listed) <(neovim_keys "$KEYMAPS"))" \
    "neovim.md differs from KEYMAPS.md here"
}

run_test_functions
run_tests
