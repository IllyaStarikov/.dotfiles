#!/usr/bin/env zsh
# Neovim under conditions that a normal day does not have: a huge file and no
# network. heavy_usage_test.zsh opens many files.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

describe "Extreme conditions"

command -v nvim >/dev/null || skip_file "nvim is not installed"
nvim_plugins_synced || skip_file "the Neovim plugins are not installed"
setup_test

# Open a file with the configuration of this checkout and run Lua code at the end
# of the start. Prints the output and fails when Neovim hangs, stops with an error
# or prints one: an error in an autocommand does not change the exit status.
# Usage: open_file <file> <lua code>
open_file() {
  local output rc
  output="$(timeout --kill-after=5 30 nvim --headless -i NONE \
    -u "$DOTFILES_DIR/src/neovim/init.lua" "$1" \
    -c "lua vim.api.nvim_create_autocmd('VimEnter', { callback = function() $2 end })" \
    -c 'autocmd VimEnter * qa!' 2>&1 </dev/null)"
  rc=$?
  print -r -- "$output"
  if (( rc )); then
    print -r -- "nvim: exit status $rc (124: it was still running after 30 s)"
    return 1
  fi
  ! print -r -- "$output" | grep -qE 'Error|E[0-9]+:'
}

test_huge_file_opens() {
  local file="$TEST_TMP_DIR/huge.log" output
  yes 'A line of a log file, about as long as they usually are, again and again.' \
    | head -c 50000000 >"$file"

  output="$(open_file "$file" 'io.write("FILETYPE ", vim.bo.filetype, "\n")')" \
    || { fail "$output"; return; }
  # This type keeps syntax highlighting, folding and the like away from the file.
  assert_contains "$output" "FILETYPE bigfile"
}

test_neovim_starts_without_a_network() {
  # New state and cache directories hold no record of an earlier download. The
  # plugins in XDG_DATA_HOME stay, or lazy.nvim would have to clone them.
  local -x XDG_STATE_HOME="$TEST_TMP_DIR/state" XDG_CACHE_HOME="$TEST_TMP_DIR/cache"
  local -x {http,https,all}_proxy=http://127.0.0.1:9 # nothing listens there
  local -x {HTTP,HTTPS,ALL}_PROXY=http://127.0.0.1:9
  local file="$TEST_TMP_DIR/example.lua" output
  print 'local x = 1' >"$file"

  output="$(open_file "$file" '
    if #vim.g.dotfiles_load_errors == 0 and require("lazy").stats().loaded > 1 then
      io.write("PLUGINS LOADED\n")
    end')" || { fail "$output"; return; }
  assert_contains "$output" "PLUGINS LOADED"
}

run_test_functions
cleanup_test
run_tests
