#!/usr/bin/env zsh
# Neovim under conditions that a normal day does not have: a huge file, many files,
# a configuration that is loaded again and again, and no network.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh" # for link_nvim_plugins

describe "Extreme conditions"

command -v nvim >/dev/null || skip_file "nvim is not installed"
nvim_plugins_synced || skip_file "the Neovim plugins are not installed"
setup_test

# Open files with the configuration of this checkout and run Lua code at the end
# of the start. Prints the output and fails when Neovim hangs, stops with an error
# or prints one: an error in an autocommand does not change the exit status.
# CI=true keeps it from downloading plugins and parsers that are not installed, and
# nvim_offline.lua from writing into the installed ones.
# Usage: open_files <file>... <lua code>
open_files() {
  local output rc
  output="$(CI=true timeout --kill-after=5 30 nvim --headless -i NONE \
    --cmd "lua dofile(vim.env.TEST_DIR .. '/lib/nvim_offline.lua').setup()" \
    -u "$DOTFILES_DIR/src/neovim/init.lua" "${@[1,-2]}" \
    -c "lua vim.api.nvim_create_autocmd('VimEnter', { callback = function() ${@[-1]} end })" \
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

  output="$(open_files "$file" 'io.write("FILETYPE ", vim.bo.filetype, "\n")')" \
    || { fail "$output"; return; }
  # This type keeps syntax highlighting, folding and the like away from the file.
  assert_contains "$output" "FILETYPE bigfile"
}

test_many_files_open() {
  local type output
  local -A first_line=(lua 'local x = 1' md '# Title' py 'x = 1' sh 'echo x' txt 'Text')
  mkdir "$TEST_TMP_DIR/many"
  for type in ${(k)first_line}; do
    print -r -- "$first_line[$type]" | tee "$TEST_TMP_DIR/many"/{1..10}.$type >/dev/null
  done

  # Neovim reads a file when its buffer is first shown, so show every one of them.
  output="$(open_files "$TEST_TMP_DIR/many"/* '
    local types = {}
    for _, buffer in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
      vim.cmd.buffer(buffer.bufnr)
      types[vim.bo.filetype] = (types[vim.bo.filetype] or 0) + 1
    end
    for _, type in ipairs({ "lua", "markdown", "python", "sh", "text" }) do
      io.write(type, " ", types[type] or 0, "\n")
    end')" || { fail "$output"; return; }
  assert_contains "$output" "lua 10
markdown 10
python 10
sh 10
text 10"
}

# `:source $MYVIMRC` is how a change is tried out without a new start.
test_configuration_loads_again() {
  local output
  output="$(open_files '
    local function count()
      return #vim.api.nvim_get_keymap("") + vim.tbl_count(vim.api.nvim_get_commands({}))
    end
    local before = count()
    for _ = 1, 10 do
      vim.cmd.source(vim.env.DOTFILES_DIR .. "/src/neovim/init.lua")
      assert(#vim.g.dotfiles_load_errors == 0, "Error: a part did not load again")
    end
    assert(before > 100 and count() == before, "Error: other keymaps or commands")
    io.write("LOADED AGAIN\n")')" || { fail "$output"; return; }
  assert_contains "$output" "LOADED AGAIN"
}

test_neovim_starts_without_a_network() {
  # New state and cache directories hold no record of an earlier download. The
  # plugins in XDG_DATA_HOME stay, or lazy.nvim would have to clone them.
  local -x XDG_STATE_HOME="$TEST_TMP_DIR/state" XDG_CACHE_HOME="$TEST_TMP_DIR/cache"
  local -x {http,https,all}_proxy=http://127.0.0.1:9 # nothing listens there
  local -x {HTTP,HTTPS,ALL}_PROXY=http://127.0.0.1:9
  local file="$TEST_TMP_DIR/example.lua" output
  print 'local x = 1' >"$file"

  output="$(open_files "$file" '
    if #vim.g.dotfiles_load_errors == 0 and require("lazy").stats().loaded > 1 then
      io.write("PLUGINS LOADED\n")
    end')" || { fail "$output"; return; }
  assert_contains "$output" "PLUGINS LOADED"
}

# A plugin and all parsers are missing, as after a change of plugins.lua until the next start
# of Neovim. Tests use no network, so open_files must leave them missing.
#
# Neovim may quit before the first download of a parser starts. So the test also asks whether
# nvim-treesitter has loaded the module that installs parsers, which it loads for nothing else.
# The require() after that fails if the module has got another name.
test_nothing_missing_is_downloaded() {
  local installed="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
  local downloads="$TEST_TMP_DIR/downloads" program output
  local -x XDG_DATA_HOME="$TEST_TMP_DIR/data" PATH="$TEST_TMP_DIR/bin:$PATH"
  link_nvim_plugins "$installed" "$XDG_DATA_HOME/nvim/lazy" || return
  rm -rf "$XDG_DATA_HOME/nvim/lazy/undotree" # holds only links to the installed plugin
  mkdir -p "$TEST_TMP_DIR/bin"
  for program in curl git; do
    stand_in "$TEST_TMP_DIR/bin/$program" <<EOF
# git also answers questions about the installed plugins.
[[ "\$*" != *://* ]] || echo "$program \$*" >>${(q)downloads}
exit 1
EOF
  done

  output="$(open_files '
    for name, plugin in pairs(require("lazy.core.config").plugins) do
      if not plugin._.installed then io.write("MISSING ", name, "\n") end
    end
    local installer = "nvim-treesitter.install"
    io.write("PARSERS REQUESTED: ", tostring(package.loaded[installer] ~= nil), "\n")
    require(installer)')" || fail "$output"
  assert_contains "$output" "MISSING undotree"
  assert_contains "$output" "PARSERS REQUESTED: false"
  [[ ! -e "$downloads" ]] || fail "Downloads: $(<"$downloads")"
}

run_test_functions
cleanup_test
run_tests
