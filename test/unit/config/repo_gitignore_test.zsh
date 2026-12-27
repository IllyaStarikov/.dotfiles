#!/usr/bin/env zsh
# Unit tests for the .gitignore of this repo. test/unit/scripts/gitignore_test.zsh tests the global
# one, src/git/gitignore.
#
# Asks git without a global ignore file, because a new clone has none until the setup links it.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

readonly REPO="$TEST_TMP_DIR/repo"
git init -q --template= "$REPO"
cp "$DOTFILES_DIR/.gitignore" "$REPO/"

# Print those of the given paths that the repo ignores by itself.
ignored() {
  git -C "$REPO" -c core.excludesFile=/dev/null check-ignore -- "$@"
}

test_generated_and_private_files_are_ignored() {
  local name
  for name in \
    src/cortex/cortex/__pycache__/cli.cpython-313.pyc src/cortex/cortex_ai.egg-info/PKG-INFO \
    src/kitty/theme.conf src/wezterm/theme.lua src/zsh/.zcompdump \
    test/test-results.xml test/reports/1.txt nvim.log \
    bugreport_20260101_000000/system/info.txt dotfiles_bugreport_20260101_000000.tar.gz \
    .dotfiles.private/config/hosts.json .claude/settings.local.json; do
    assert_equals "$(ignored "$name")" "$name" "not ignored: $name"
  done
}

# Nothing generates these. A pattern for them would only hide a file that somebody adds.
test_files_that_nothing_generates_are_not_hidden() {
  assert_empty "$(ignored log.txt log_2.txt debug-neovim-config.sh template/public/index.html \
    src/lazy-lock.json src/neovim/lazy-lock.json src/neovim/spell/en.utf-8.add)"
}

test_no_tracked_file_is_ignored() {
  git -C "$DOTFILES_DIR" rev-parse HEAD >/dev/null 2>&1 || { skip "not a git checkout"; return; }
  assert_empty "$(git -C "$DOTFILES_DIR" -c core.excludesFile=/dev/null \
    ls-files -ci --exclude-standard)"
}

run_test_functions
run_tests
