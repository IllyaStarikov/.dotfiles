#!/usr/bin/env zsh
# TEST_SIZE: medium
# The setup scripts as a user meets them: each one can be started by its path, symlinks.sh can
# show what it would do, and programs find their settings through the links. Whole runs of
# install.sh are in setup_workflow_test.zsh, and its steps in test/unit/setup/.

source "${0:A:h:h}/lib/install_sandbox.zsh"

test_every_setup_script_can_be_started() {
  local script before
  new_sandbox
  before="$(snapshot_dir "$SB_HOME")"
  for script in install.sh symlinks.sh uninstall.sh update.sh; do
    in_sandbox "$SB_REPO/src/setup/$script" --help
    assert_equals "$RC" 0 "$script: $OUT_END"
    assert_match "$OUT" "(USAGE|Usage):" "$script"
  done
  # The one for a new Linux system has no help of its own and passes the option on
  in_sandbox "$SB_REPO/src/setup/bootstrap.sh" --help
  assert_equals "$RC" 0 "bootstrap.sh: $OUT_END"
  assert_contains "$OUT" "install.sh [OPTIONS]" "bootstrap.sh"
  assert_equals "$(snapshot_dir "$SB_HOME")" "$before" "files in HOME"
}

test_symlinks_dry_run_only_shows_the_links() {
  local before
  new_sandbox
  before="$(snapshot_dir "$SB_HOME")"
  in_sandbox "$SB_REPO/src/setup/symlinks.sh" --dry-run
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "$SB_HOME/.zshrc"
  assert_equals "$(snapshot_dir "$SB_HOME")" "$before" "files in HOME"
}

test_git_finds_its_settings_through_the_links() {
  local setting
  new_sandbox
  run_install --symlinks
  assert_equals "$RC" 0 "$OUT_END"
  rm "$SANDBOX/bin/git"
  ln -s "$(whence -p git)" "$SANDBOX/tools/git"
  for setting in user.name user.email core.editor; do
    in_sandbox git config --global --get "$setting"
    assert_equals "$RC" 0 "git has no $setting"
    assert_not_empty "$OUT" "$setting"
  done
  # Paths in the settings lead to other links
  in_sandbox git config --global --type=path --get core.excludesFile
  assert_file_exists "$OUT" "core.excludesFile"
}

run_test_functions
run_tests
