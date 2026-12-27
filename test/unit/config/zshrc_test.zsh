#!/usr/bin/env zsh
# Test: zshenv and zshrc load without errors when a script sources them, and set
# up the environment. functional/zsh_test.zsh checks an interactive shell.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

# Source both files, then run the code. Without -i zsh does not complain about
# the missing terminal, so every line on stderr is an error of ours.
source_zshrc() {
  sandbox_zsh -f -c 'source "$HOME/.zshenv" && source "$HOME/.zshrc"
    print -r -- "RESULT status $?"
    eval "$1"' zsh "$1"
}

test_zsh_files_parse() {
  local file
  for file in "$DOTFILES_DIR"/src/zsh/{zshenv,zshrc,aliases.zsh,completion-fix.zsh}; do
    zsh -n "$file" || fail "${file:t} has a syntax error"
  done
}

test_readme_lists_the_files() {
  local -a listed files=("$DOTFILES_DIR"/src/zsh/*(N:t))
  files=(${(o)files:#README.md})
  listed=(${(f)"$(sed -n '/^## Files/,/^## Key/s/^- `\([^`]*\)`.*/\1/p' \
    "$DOTFILES_DIR/src/zsh/README.md")"})
  listed=(${(o)listed%/})
  assert_equals "${(j: :)listed}" "${(j: :)files}"
}

test_sourcing_prints_no_errors() {
  new_sandbox zshrc_errors
  assert_contains "$(source_zshrc :)" "RESULT status 0"
  assert_empty "$(<"$SANDBOX/stderr")"
}

# Installers run commands such as `echo ... >>~/.zshrc`.
test_a_line_that_is_appended_runs() {
  new_sandbox zshrc_appended
  local file
  for file in zshenv zshrc; do
    rm "$SANDBOX/.$file"
    cp "$DOTFILES_DIR/src/zsh/$file" "$SANDBOX/.$file"
    echo "APPENDED+=($file)" >>"$SANDBOX/.$file"
  done
  assert_contains "$(source_zshrc 'print -r -- "RESULT appended $APPENDED"')" \
    "RESULT appended zshenv zshrc"
}

test_environment_is_exported() {
  new_sandbox zshrc_environment
  make_stub "$STUBS/nvim" ''
  local output
  # env shows what a program started from the shell receives.
  output="$(source_zshrc 'env | sed "s/^/RESULT /"')"
  assert_contains "$output" "RESULT EDITOR=nvim"
  assert_contains "$output" "RESULT VISUAL=nvim"
  assert_contains "$output" "RESULT DOTFILES=$SANDBOX/.dotfiles"
  assert_contains "$output" "RESULT LC_ALL=en_US.UTF-8"
  assert_contains "$output" "RESULT LESS=-R -S -M -i"
}

test_current_theme_and_local_settings_are_loaded() {
  new_sandbox zshrc_local
  mkdir -p "$SANDBOX/.config/theme"
  print 'export MACOS_THEME=marker' >"$SANDBOX/.config/theme/current-theme.sh"
  print 'alias gs=local-gs' >"$SANDBOX/.zshrc.local"
  local output
  output="$(source_zshrc 'print -r -- "RESULT $MACOS_THEME $aliases[gs]"')"
  assert_contains "$output" "RESULT marker local-gs"
}

test_sandboxed_shells_cannot_reach_the_live_tmux_server() {
  (( ${+commands[tmux]} )) || { skip "tmux is not installed"; return; }
  new_sandbox zshrc_tmux
  # Only look the command up: without the guard, tmux would answer from the live server.
  assert_contains "$(source_zshrc 'print -r -- "RESULT $commands[tmux]"')" \
    "RESULT $DOTFILES_DIR/test/lib/guard/tmux"
}

run_test_functions
run_tests
