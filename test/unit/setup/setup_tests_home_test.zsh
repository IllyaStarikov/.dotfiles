#!/usr/bin/env zsh
# The test files that execute setup scripts must stay inside their temp dir, and must work
# when started without the runner. Each one runs here with none of the runner's variables and
# with a decoy HOME that holds a Neovim link, and the decoy must not change.

source "${0:A:h:h:h}/lib/install_sandbox.zsh"

test_setup_tests_run_on_their_own_and_leave_home_alone() {
  local file name decoy tmp before rc
  local -a leftovers
  for file in \
    integration/setup_scripts_test.zsh \
    integration/setup_workflow_test.zsh \
    unit/setup/setup_test.zsh; do
    name="${${file:t}%.zsh}"
    decoy="$TEST_TMP_DIR/decoy/$name"
    tmp="$TEST_TMP_DIR/tmp/$name"
    mkdir -p "$decoy/.config" "$tmp"
    ln -s /nonexistent/neovim "$decoy/.config/nvim"
    before="$(tree_listing "$decoy")"

    rc=0
    OUT="$(env -u DOTFILES_DIR -u TEST_DIR -u TEST_TMP_DIR HOME="$decoy" TMPDIR="$tmp" \
      XDG_CONFIG_HOME="$decoy/.config" XDG_CACHE_HOME="$decoy/.cache" \
      XDG_STATE_HOME="$decoy/.local/state" XDG_DATA_HOME="$decoy/.local/share" \
      zsh -f "$DOTFILES_DIR/test/$file" </dev/null 2>&1)" || rc=$?
    assert_equals "$rc" 0 "$file: ${(F)${(@f)OUT}[-5,-1]}"
    assert_contains "$OUT" "PASSED" "$file ran no checks"
    assert_equals "$(tree_listing "$decoy")" "$before" "$file changed HOME"
    leftovers=("$tmp"/*(DN))
    assert_empty "$leftovers" "$file left its temp dir behind"
  done
}

# The setup writes to the repository through links in HOME. A checkout can itself consist of
# links, and following one of those would lead the script under test to the files it names.
test_a_sandbox_never_leads_back_to_the_checkout() {
  local checkout="$TEST_TMP_DIR/checkout" tmp="$TEST_TMP_DIR/linked" outside
  mkdir -p "$checkout/src" "$tmp"
  ln -s "$DOTFILES_DIR"/src/* "$checkout/src/"
  ln -s "$DOTFILES_DIR/config" "$checkout/config"
  outside="$(
    TEST_TMP_DIR="$tmp" DOTFILES_DIR="$checkout"
    new_sandbox
    for entry in "$SB_REPO"/**/*(DN); do
      [[ "${entry:A}" == "${tmp:A}"/* ]] || print -r -- "$entry"
    done
    [[ -f "$SB_REPO/src/git/gitconfig" ]] || print -r -- "the sandbox is empty"
  )"
  assert_empty "$outside" "sandbox files that are outside the sandbox"
}

run_test_functions
run_tests
