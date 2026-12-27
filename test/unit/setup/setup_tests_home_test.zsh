#!/usr/bin/env zsh
# The test files that execute setup scripts must stay inside their temp dir. Each one runs
# here with a decoy HOME that holds a Neovim link, and the decoy must not change.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"
source "$DOTFILES_DIR/test/lib/install_sandbox.zsh"

test_setup_tests_leave_home_alone() {
  local file name decoy before
  for file in \
    integration/setup_scripts_test.zsh \
    integration/setup_workflow_test.zsh \
    unit/setup/comprehensive_setup_test.zsh \
    unit/setup/setup_test.zsh; do
    name="${${file:t}%.zsh}"
    decoy="$TEST_TMP_DIR/decoy/$name"
    mkdir -p "$decoy/.config" "$TEST_TMP_DIR/run/$name"
    ln -s /nonexistent/neovim "$decoy/.config/nvim"
    before="$(tree_listing "$decoy")"

    # Only whether the decoy changed matters here; the runner reports the file's own result.
    OUT="$(env HOME="$decoy" XDG_CONFIG_HOME="$decoy/.config" XDG_CACHE_HOME="$decoy/.cache" \
      XDG_STATE_HOME="$decoy/.local/state" TEST_TMP_DIR="$TEST_TMP_DIR/run/$name" \
      TEST_DIR="$DOTFILES_DIR/test" zsh -f "$DOTFILES_DIR/test/$file" </dev/null 2>&1)" || :
    assert_contains "$OUT" "PASSED" "$file ran no checks"
    assert_equals "$(tree_listing "$decoy")" "$before" "$file changed HOME"
  done
}

run_test_functions
run_tests
