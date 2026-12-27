#!/usr/bin/env zsh
# The test files listed below execute setup scripts. They must stay inside their temp dir, and
# must work when started without the runner. Each one runs here with none of the runner's
# variables and with a decoy HOME that holds a Neovim link, and the decoy must not change.
# Others that execute setup scripts are not listed: symlinks_test.zsh and uninstall_test.zsh
# set a private HOME themselves, and the install, update and README tests give every script
# the HOME of a sandbox.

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
    echo mine >"$decoy/.zshrc"
    before="$(snapshot_dir "$decoy")"

    rc=0
    OUT="$(env -u DOTFILES_DIR -u TEST_DIR -u TEST_TMP_DIR HOME="$decoy" TMPDIR="$tmp" \
      XDG_CONFIG_HOME="$decoy/.config" XDG_CACHE_HOME="$decoy/.cache" \
      XDG_STATE_HOME="$decoy/.local/state" XDG_DATA_HOME="$decoy/.local/share" \
      zsh -f "$DOTFILES_DIR/test/$file" </dev/null 2>&1)" || rc=$?
    assert_equals "$rc" 0 "$file: $(print -r -- "$OUT" | tail -n 5)"
    assert_contains "$OUT" "PASSED" "$file ran no checks"
    assert_equals "$(snapshot_dir "$decoy")" "$before" "$file changed HOME"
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

# Most of the fakes and expected values are made with jq.
test_files_that_use_the_sandbox_are_skipped_without_jq() {
  local missing expected
  for missing expected in '' 0 jq 77; do
    new_sandbox $missing
    in_sandbox zsh -f -c 'source "$1"; echo loaded' test "$TEST_DIR/lib/install_sandbox.zsh"
    assert_equals "$RC" "$expected" "without ${missing:-nothing}: $OUT_END"
  done
  assert_contains "$OUT" "jq is not installed"
  assert_not_contains "$OUT" "loaded"
}

# macOS checks every new executable file when it is started for the first time, which takes a
# second or more on a busy machine, and the setup tests make hundreds of fakes.
test_fakes_are_links_to_one_program() {
  local first
  new_sandbox
  first="$SANDBOX"
  fake one
  fake two
  new_sandbox
  fake one
  [[ "$first/bin/two" -ef "$first/bin/one" ]] || fail "two fakes are two programs"
  [[ "$SANDBOX/bin/one" -ef "$first/bin/one" ]] || fail "a second sandbox has its own program"
}

test_a_fake_records_its_call_and_runs_its_body() {
  local name
  new_sandbox
  fake silent
  fake answer 'shift; echo "got $*"; exit 3'
  # The setup links to commands under other names
  ln -s "$SANDBOX/bin/answer" "$SANDBOX/bin/absolute"
  ln -s absolute "$SANDBOX/bin/relative"
  for name in answer absolute relative; do
    : >"$SB_CALLS"
    in_sandbox $name 'a\nb' 'c  d' '$HOME'
    assert_equals "$RC" 3 "$name"
    assert_equals "$OUT" 'got c  d $HOME' "$name"
    assert_equals "$(calls)" 'answer a\nb c  d $HOME' "$name"
  done
  in_sandbox silent
  assert_equals "$RC$OUT" 0 "a fake without a body"
}

# OUT_END says in a failure what went wrong.
test_the_end_of_the_output_is_kept_for_messages() {
  local -i lines
  new_sandbox
  for lines in 1 3 7; do
    in_sandbox sh -c 'i=0; while [ $i -lt $1 ]; do i=$((i + 1)); echo "line $i"; done' sh $lines
    assert_equals "$OUT_END" "$(print -r -- "$OUT" | tail -n 5)" "$lines lines"
    assert_contains "$OUT_END" "line $lines"
  done
}

run_test_functions
run_tests
