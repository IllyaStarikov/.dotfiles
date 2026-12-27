#!/usr/bin/env zsh
# Integration tests for the dotfiles step of src/setup/update.sh.
#
# Each case runs the script inside a temporary clone of a temporary upstream
# repository, with real git, a private HOME and a fake Neovim that rewrites the
# tracked lockfile as the plugin sync does.

export TEST_DIR="${TEST_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"
source "$TEST_DIR/lib/test_helpers.zsh"

command_exists git || { echo "git is not installed"; exit 77; }

LOCK="src/neovim/lazy-lock.json"

# Ignore the git configuration and repository of whoever runs the tests.
unset ${(k)parameters[(I)GIT_*]}
export GIT_CONFIG_NOSYSTEM=1

commit_upstream() {
  git -C "$UPSTREAM" add -A && git -C "$UPSTREAM" commit -qm "$1"
}

commit_local() {
  git -C "$CLONE" add -A && git -C "$CLONE" commit -qm "$1"
}

# Give the case its own upstream, guide submodule, clone and HOME.
new_sandbox() {
  SANDBOX="$(mktemp -d "$TEST_TMP_DIR/sync.XXXXXX")" || return 1
  UPSTREAM="$SANDBOX/upstream"
  CLONE="$SANDBOX/clone"
  export GIT_CONFIG_GLOBAL="$SANDBOX/gitconfig"
  mkdir -p "$SANDBOX"/{home,bin} "$UPSTREAM"/src/{setup,scripts,neovim}
  print -l '[user]' 'name = Test' 'email = test@example.org' \
    '[init]' 'defaultBranch = main' '[pull]' 'rebase = true' \
    '[protocol "file"]' 'allow = always' >"$GIT_CONFIG_GLOBAL"

  git init -q "$SANDBOX/guide"
  git -C "$SANDBOX/guide" commit -q --allow-empty -m one

  git init -q "$UPSTREAM"
  cp "$DOTFILES_DIR"/src/setup/{update,symlinks}.sh "$UPSTREAM/src/setup/"
  cp -R "$DOTFILES_DIR/src/lib" "$UPSTREAM/src/lib"
  print -l one two three >"$UPSTREAM/$LOCK"
  echo notes >"$UPSTREAM/notes"
  git -C "$UPSTREAM" submodule --quiet add "$SANDBOX/guide" guide
  commit_upstream base
  git clone -q --recurse-submodules "$UPSTREAM" "$CLONE" 2>/dev/null

  local tool
  for tool in zsh sh git cat head tail sort grep sed awk find xargs rm mkdir mv ln readlink \
    dirname basename date uname id tr; do
    ln -s "$(whence -p "$tool")" "$SANDBOX/bin/$tool"
  done
  for tool in du df; do stand_in "$SANDBOX/bin/$tool" <<<'exit 0'; done
  stand_in "$SANDBOX/bin/nvim" <<STUB
git -C '$CLONE' rev-parse HEAD >>'$SANDBOX/head_at_plugin_sync'
echo plugin >>'$CLONE/$LOCK'
STUB
}

# Usage: in_sandbox <script below the clone> [arguments]
in_sandbox() {
  local script="$1"
  shift
  env -i HOME="$SANDBOX/home" TERM=dumb DOTFILES="$CLONE" PATH="$SANDBOX/bin" \
    GIT_CONFIG_GLOBAL="$GIT_CONFIG_GLOBAL" GIT_CONFIG_NOSYSTEM=1 DOTFILES_SKIP_THEME_CACHE=1 \
    zsh -f "$CLONE/$script" "$@" 2>&1 </dev/null
}

# Sets OUTPUT and RC.
run_update() {
  OUTPUT="$(in_sandbox src/setup/update.sh --skip-system --skip-packages --skip-languages "$@")"
  RC=$?
}

head_of() { git -C "$1" rev-parse HEAD; }

test_pulls_before_the_plugin_sync() {
  new_sandbox
  echo new >"$UPSTREAM/notes"
  commit_upstream notes
  run_update
  assert_equals "$RC" 0
  assert_equals "$(head_of "$CLONE")" "$(head_of "$UPSTREAM")"
  assert_equals "$(head -1 "$SANDBOX/head_at_plugin_sync")" "$(head_of "$UPSTREAM")" \
    "Neovim should sync plugins with the pulled config"
  assert_file_contains "$CLONE/$LOCK" plugin
}

test_pulls_when_unrelated_files_have_local_edits() {
  new_sandbox
  echo local >>"$CLONE/$LOCK"
  echo new >"$UPSTREAM/notes"
  commit_upstream notes
  run_update
  assert_equals "$RC" 0
  assert_equals "$(head_of "$CLONE")" "$(head_of "$UPSTREAM")"
  assert_file_contains "$CLONE/$LOCK" local
}

test_overlapping_edits_are_kept_and_reported() {
  new_sandbox
  echo local >>"$CLONE/$LOCK"
  echo upstream >>"$UPSTREAM/$LOCK"
  commit_upstream lock
  local before="$(head_of "$CLONE")"
  run_update
  assert_equals "$RC" 1
  assert_contains "$OUTPUT" "⚠ dotfiles"
  assert_equals "$(head_of "$CLONE")" "$before"
  assert_file_contains "$CLONE/$LOCK" local
  assert_not_contains "$(<"$CLONE/$LOCK")" "<<<<<<<"
  assert_empty "$(git -C "$CLONE" stash list)"
}

test_local_commits_are_rebased_onto_upstream() {
  new_sandbox
  echo mine >"$CLONE/mine"
  git -C "$CLONE" add mine
  git -C "$CLONE" commit -qm mine
  echo new >"$UPSTREAM/notes"
  commit_upstream notes
  run_update
  assert_equals "$RC" 0
  assert_equals "$(git -C "$CLONE" rev-parse HEAD^)" "$(head_of "$UPSTREAM")"
}

test_conflicting_commits_are_kept_and_reported() {
  new_sandbox
  echo mine >"$CLONE/notes"
  commit_local mine
  echo theirs >"$UPSTREAM/notes"
  commit_upstream theirs
  local before="$(head_of "$CLONE")"
  run_update
  assert_equals "$RC" 1
  assert_contains "$OUTPUT" "⚠ dotfiles"
  assert_contains "$OUTPUT" "The local commits could not be rebased"
  assert_equals "$(<"$CLONE/notes")" mine
  assert_equals "$(head_of "$CLONE")" "$before"
  assert_equals "$(git -C "$CLONE" symbolic-ref --short HEAD)" main
  assert_empty "$(print -l "$CLONE"/.git/rebase-*(N))" "No rebase should be left over"
}

test_a_conflict_in_the_global_git_config_is_undone() {
  new_sandbox
  # symlinks.sh links ~/.gitconfig to a tracked file, so git reads the conflict markers.
  cp "$GIT_CONFIG_GLOBAL" "$UPSTREAM/gitconfig"
  commit_upstream "add gitconfig"
  git -C "$CLONE" pull -q
  print -l '[color]' 'ui = never' >>"$CLONE/gitconfig"
  commit_local mine
  print -l '[color]' 'ui = always' >>"$UPSTREAM/gitconfig"
  commit_upstream theirs
  local before="$(head_of "$CLONE")"
  GIT_CONFIG_GLOBAL="$CLONE/gitconfig" run_update
  assert_equals "$RC" 1
  assert_contains "$OUTPUT" "⚠ dotfiles"
  assert_equals "$(git config -f "$CLONE/gitconfig" color.ui 2>&1)" never
  assert_equals "$(head_of "$CLONE")" "$before"
  assert_empty "$(print -l "$CLONE"/.git/rebase-*(N))" "No rebase should be left over"
}

test_an_unfinished_rebase_or_am_is_left_alone() {
  local state before
  for state in rebase-merge rebase-apply; do
    new_sandbox
    echo mine >"$CLONE/notes"
    commit_local mine
    # Both stop with a clean tree. The patch is already applied, so it does not fit.
    case "$state" in
      rebase-merge) git -C "$CLONE" rebase --exec false HEAD^ ;;
      rebase-apply) git -C "$CLONE" format-patch -1 --stdout | git -C "$CLONE" am ;;
    esac &>/dev/null
    assert_directory_exists "$CLONE/.git/$state" "The case should start with $state"
    before="$(head_of "$CLONE")"
    echo new >"$UPSTREAM/other"
    commit_upstream other
    run_update
    assert_equals "$RC" 1 "$state"
    assert_contains "$OUTPUT" "⚠ dotfiles" "$state"
    assert_contains "$OUTPUT" "unfinished rebase or 'git am' in $CLONE" "$state"
    assert_directory_exists "$CLONE/.git/$state" "It should still be in progress"
    assert_equals "$(head_of "$CLONE")" "$before" "$state"
  done
}

bump_guide_upstream() {
  git -C "$SANDBOX/guide" commit -q --allow-empty -m two
  git -C "$UPSTREAM/guide" pull -q
  commit_upstream "bump guide"
}

test_a_submodule_bump_is_checked_out() {
  new_sandbox
  bump_guide_upstream
  run_update
  assert_equals "$RC" 0
  assert_equals "$(head_of "$CLONE/guide")" "$(head_of "$SANDBOX/guide")"
}

test_a_submodule_that_was_never_cloned_stays_that_way() {
  new_sandbox
  git -C "$CLONE" submodule --quiet deinit -f guide
  git -C "$CLONE" config --unset submodule.active  # set by clone --recurse-submodules
  bump_guide_upstream
  run_update
  assert_equals "$RC" 0
  assert_match "$(git -C "$CLONE" submodule status)" '^-'
}

test_a_local_submodule_checkout_is_kept() {
  new_sandbox
  git -C "$CLONE/guide" commit -q --allow-empty -m local
  local before="$(head_of "$CLONE/guide")"
  echo new >"$UPSTREAM/notes"
  commit_upstream notes
  run_update
  assert_equals "$RC" 0
  assert_equals "$(head_of "$CLONE")" "$(head_of "$UPSTREAM")"
  assert_equals "$(head_of "$CLONE/guide")" "$before"
}

test_new_files_that_need_a_link_are_named() {
  new_sandbox
  in_sandbox src/setup/symlinks.sh >/dev/null
  print '#!/bin/sh' >"$UPSTREAM/src/scripts/new-tool"
  chmod +x "$UPSTREAM/src/scripts/new-tool"
  commit_upstream "add new-tool"
  run_update
  assert_equals "$RC" 0
  assert_contains "$OUTPUT" "$SANDBOX/home/.local/bin/new-tool"
  assert_contains "$OUTPUT" "$CLONE/src/setup/symlinks.sh"
  [[ ! -e "$SANDBOX/home/.local/bin/new-tool" ]] || fail "update should not create links"

  # Once it is linked there is nothing to report.
  in_sandbox src/setup/symlinks.sh >/dev/null
  git -C "$CLONE" checkout -q -- "$LOCK"
  echo new >"$UPSTREAM/notes"
  commit_upstream notes
  run_update
  assert_equals "$(head_of "$CLONE")" "$(head_of "$UPSTREAM")"
  assert_not_contains "$OUTPUT" "symlinks.sh"
}

test_links_that_lost_their_file_are_named() {
  new_sandbox
  local tool
  for tool in old-tool kept-tool; do
    print '#!/bin/sh' >"$UPSTREAM/src/scripts/$tool"
    chmod +x "$UPSTREAM/src/scripts/$tool"
  done
  commit_upstream "add two tools"
  git -C "$CLONE" pull -q
  in_sandbox src/setup/symlinks.sh >/dev/null
  rm "$UPSTREAM/src/scripts/old-tool"
  commit_upstream "remove old-tool"
  run_update
  assert_equals "$RC" 0
  assert_contains "$OUTPUT" "Would remove stale link: $SANDBOX/home/.local/bin/old-tool"
  assert_not_contains "$OUTPUT" "Would link:" "No link is missing in this case"
  # The advice has to fit a list that holds no link to create.
  assert_contains "$OUTPUT" "To apply these changes, run: $CLONE/src/setup/symlinks.sh"
  [[ -L "$SANDBOX/home/.local/bin/old-tool" ]] || fail "update should not remove links"
}

test_dry_run_does_not_pull() {
  new_sandbox
  echo new >"$UPSTREAM/notes"
  commit_upstream notes
  local before="$(head_of "$CLONE")"
  run_update --dry-run
  assert_equals "$RC" 0
  assert_equals "$(head_of "$CLONE")" "$before"
  assert_empty "$(git -C "$CLONE" status --porcelain)"
}

describe "Dotfiles sync"
setup_test
run_test_functions
cleanup_test
run_tests
