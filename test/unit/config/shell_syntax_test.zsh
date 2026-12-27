#!/usr/bin/env zsh
# Unit tests for test/lib/check_shell_syntax.zsh
#
# Runs it on throwaway repositories that hold copies of the repo's scripts.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

readonly REPO="$TEST_TMP_DIR/repo"

# Start an empty repository.
new_repo() {
  rm -rf "$REPO"
  mkdir -p "$REPO"
  git -C "$REPO" init -q --template=
}

# Write a file into the repository. Usage: write_file <path> <content>
write_file() {
  mkdir -p "$REPO/${1:h}"
  print -r -- "$2" >"$REPO/$1"
}

# Check the repository. Sets RC and OUT.
check() {
  RC=0
  OUT="$(zsh "$DOTFILES_DIR/test/lib/check_shell_syntax.zsh" "$REPO" 2>&1)" || RC=$?
}

test_a_broken_script_is_reported_whatever_its_name() {
  local file
  local -a files=(
    # keep-sorted start
    src/git/install-git-hooks
    src/git/pre-commit-hook
    src/scripts/censor-env
    src/scripts/fixy
    src/setup/bootstrap.sh
    src/setup/install.sh
    src/setup/symlinks.sh
    src/setup/uninstall.sh
    src/setup/update.sh
    src/theme/generate-theme.sh
    src/theme/switch-theme.sh
    src/theme/tokyonight/storm/colors.sh
    src/theme/validate-themes.sh
    src/zsh/aliases.zsh
    src/zsh/completions/_theme
    src/zsh/zshenv
    src/zsh/zshrc
    test/lib/guard/tmux
    test/runner.zsh
    # keep-sorted end
  )
  new_repo
  for file in "${files[@]}"; do
    mkdir -p "$REPO/${file:h}"
    cp "$DOTFILES_DIR/$file" "$REPO/$file" || return
  done
  check
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "${#files} "

  for file in "${files[@]}"; do
    print '\nif true; then' >>"$REPO/$file"
  done
  check
  assert_equals "$RC" 1 "$OUT"
  for file in "${files[@]}"; do
    # The message of the shell: file, line, reason
    assert_match "$OUT" "$file:[^"$'\n'"]*[0-9]+:" "$file"
  done
}

test_each_script_is_read_by_its_own_shell() {
  new_repo
  # Valid in the first shell only, and in every version of it: the bash of macOS is 3.2. In the
  # second script, zsh trips over the lone brace, and sh over the process substitution.
  write_file zsh.sh $'#!/usr/bin/env zsh\n{ : } always { : }'
  write_file bash.sh $'#!/usr/bin/env bash\necho } <(:)'
  check
  assert_equals "$RC" 0 "$OUT"

  write_file bash.sh $'#!/bin/bash\n{ : } always { : }'
  check
  assert_equals "$RC" 1 "$OUT"
}

test_other_files_are_left_out() {
  new_repo
  write_file good.zsh ':'
  # tmux reads this one, and the editor shows it as a shell script.
  write_file tmux.conf $'#!/usr/bin/env bash\nif-shell "true" { set -g status on'
  write_file src/zsh/README.md 'if true; then'
  write_file tool.py $'#!/usr/bin/env python3\nif True: pass'
  write_file ignored/bad.zsh 'if true; then'
  write_file .gitignore 'ignored/'
  check
  assert_equals "$RC" 0 "$OUT"
}

test_nothing_to_check_is_an_error() {
  new_repo
  write_file README.md '# Title'
  check
  assert_equals "$RC" 1 "$OUT"
  assert_contains "$OUT" "No shell script found"

  rm -rf "$REPO"
  mkdir -p "$REPO"
  # Without the ceiling, git would find a repository around the temp dir.
  GIT_CEILING_DIRECTORIES="$TEST_TMP_DIR:${TEST_TMP_DIR:A}" check
  assert_equals "$RC" 1 "$OUT"
  assert_contains "$OUT" "No shell script found"
}

run_test_functions
run_tests
