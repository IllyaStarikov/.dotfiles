#!/usr/bin/env zsh
# Regression Tests: Ensure key functionality doesn't break
# TEST_SIZE: medium

# The runner sets these. The defaults are for a file that is started directly.
export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

# Assert that a Lua function is true for every item in the configured Neovim. A failure shows the
# items for which it is, or else what Neovim printed.
# Usage: expect_in_nvim <Lua function> <item>...
expect_in_nvim() {
  nvim_plugins_synced || { skip "the Neovim plugins are not installed"; return; }
  # Dotfiles without a private clone: on a work machine that one replaces the language servers.
  local dotfiles="$TEST_TMP_DIR/dotfiles" output
  mkdir -p "$dotfiles"
  ln -sfn "$DOTFILES_DIR/src" "$dotfiles/src"
  ln -sfn "$DOTFILES_DIR/config" "$dotfiles/config"

  local -a items=("${(@)argv[2,-1]}")
  local list="${(j:, :)${(@qq)items}}"
  # CI=true keeps lazy.nvim from installing a plugin that is missing.
  output="$(env -u MACHINE_TYPE CI=true DOTFILES="$dotfiles" timeout 20 nvim --headless -i NONE \
    -c "lua io.stdout:write('ITEMS=' .. vim.iter({ $list }):filter($1):join(' '))" \
    -c "qa!" 2>&1 </dev/null)"
  assert_equals "${output##*ITEMS=}" "$items"
}

test_neovim_modules_are_loaded() {
  # Lua keeps a userdata in package.loaded for a module that raised an error.
  expect_in_nvim "function(name)
    return package.loaded[name] and type(package.loaded[name]) ~= 'userdata'
  end" core.options keymaps lazy
}

test_critical_keybindings() {
  expect_in_nvim "function(key) return vim.fn.maparg(key, 'n') ~= '' end" "<C-p>" "<leader>ff"
}

test_language_servers_are_enabled() {
  expect_in_nvim vim.lsp.is_enabled lua_ls ts_ls pyright gopls
}

test_theme_switch() {
  command -v jq >/dev/null || { skip "jq is not installed"; return; }
  local config="$TEST_TMP_DIR/theme_home/.config" output rc file
  output="$(
    sandbox_theme
    # No kitty is running as far as the switcher can tell.
    mkdir -p "$TEST_TMP_DIR/stubs"
    print -r -- $'#!/bin/sh\nexit 1' >"$TEST_TMP_DIR/stubs/pgrep"
    chmod +x "$TEST_TMP_DIR/stubs/pgrep"
    PATH="$TEST_TMP_DIR/stubs:$PATH" \
      "$DOTFILES_DIR/src/theme/switch-theme.sh" tokyonight_night 2>&1 </dev/null
  )"
  rc=$?
  assert_equals "$rc" 0 "$output"
  assert_file_contains "$config/theme/current-theme.sh" 'MACOS_THEME="tokyonight_night"'
  for file in tmux/theme.conf kitty/theme.conf; do
    assert_file_exists "$config/$file"
  done
}

test_fixy_dry_run() {
  local file="$TEST_TMP_DIR/fixy_test.sh" before output rc
  printf '%s\n' '#!/bin/bash' 'echo "test"' '   echo "indented"' >"$file"
  before="$(<"$file")"
  output="$("$DOTFILES_DIR/src/scripts/fixy" --dry-run "$file" 2>&1 </dev/null)"
  rc=$?
  assert_equals "$rc" 0 "$output"
  assert_contains "$output" "fixy_test.sh"
  assert_contains "$output" "Would process: 1 files"
  assert_equals "$(<"$file")" "$before" "The file after a dry run"
}

test_update_script_help() {
  local output rc
  output="$("$DOTFILES_DIR/src/setup/update.sh" --help 2>&1 </dev/null)"
  rc=$?
  assert_equals "$rc" 0 "$output"
  assert_contains "$output" "Usage: update.sh"
}

test_git_hook_can_run() {
  local hook="$DOTFILES_DIR/src/git/pre-commit-hook" output rc
  assert_executable "$hook"
  output="$(zsh -n "$hook" 2>&1)"
  rc=$?
  assert_equals "$rc" 0 "$output"
}

# A second definition replaces the first without a word. Only the branches that run count: many
# names have a definition for each platform or tool. The output must be the number of aliases,
# with at least two digits.
test_no_alias_is_defined_twice() {
  local platform
  for platform in darwin linux-gnu; do
    assert_match "$(zsh -fc '
      OSTYPE="$1"
      typeset -A defined
      function alias {
        local definition name
        for definition in "$@"; do
          name="${definition%%=*}"
          (( ${+defined[$name]} )) && print -r -- "$name is defined twice"
          defined[$name]=1
        done
        builtin alias "$@"
      }
      source "$2"
      print -r -- "${#defined} aliases"
    ' zsh "$platform" "$DOTFILES_DIR/src/zsh/aliases.zsh" 2>&1 </dev/null)" \
      '^[1-9][0-9]+ aliases$' "$platform"
  done
}

test_completion_system() {
  assert_equals "$(zsh -c 'source "$1" >/dev/null 2>&1; print -r -- "${+functions[compdef]}"' \
    zsh "$DOTFILES_DIR/src/zsh/zshrc" </dev/null)" 1 "zshrc loads the completion system"
}

run_test_functions
run_tests
