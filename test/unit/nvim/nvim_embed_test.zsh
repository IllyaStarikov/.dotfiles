#!/usr/bin/env zsh
# When nvim_embed_setup of test/lib/nvim_embed.zsh lets a test file run, skips it or fails it.
#
# Nothing here needs Neovim or its plugins. The file is not in unit/framework because it belongs to
# the CI job that installs the plugins and must not skip the tests that need them.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

readonly PROBE="$TEST_TMP_DIR/needs_plugins.zsh"
cat >"$PROBE" <<'ZSH'
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"
[[ "$PROGRAMS" == none ]] && path=()
nvim_embed_setup one.nvim two.nvim || exit 77
print -r -- "plugins in $NVIM_TEST_DATA, home in $HOME"
ZSH

mkdir -p "$TEST_TMP_DIR"/{bin,incomplete/nvim/lazy/one.nvim,complete/nvim/lazy/{one,two}.nvim}
stand_in "$TEST_TMP_DIR/bin/nvim" <<<'exit 1'
path=("$TEST_TMP_DIR/bin" $path)

# Run a test file that needs two plugins. Sets OUT and RC.
# Usage: probe <REQUIRE_NVIM_PLUGINS> <name of the data directory> [none, for an empty PATH]
probe() {
  OUT="$(REQUIRE_NVIM_PLUGINS="$1" XDG_DATA_HOME="$TEST_TMP_DIR/$2" PROGRAMS="${3:-}" \
    zsh "$PROBE" 2>&1 </dev/null)"
  RC=$?
}

test_a_file_without_its_plugins_is_skipped() {
  local required
  for required in "" 0; do
    probe "$required" incomplete
    assert_equals "$RC" 77 "Status with REQUIRE_NVIM_PLUGINS=$required"
    assert_contains "$OUT" "SKIPPED"
    assert_contains "$OUT" "two.nvim is not installed"
  done
}

test_a_file_without_its_plugins_fails_where_they_are_required() {
  probe 1 incomplete
  assert_equals "$RC" 1 "Status"
  assert_contains "$OUT" "two.nvim is not installed"
  assert_contains "$OUT" "REQUIRE_NVIM_PLUGINS"
  assert_not_contains "$OUT" "SKIPPED"
}

test_a_file_without_neovim_is_skipped_or_fails() {
  probe 0 complete none
  assert_equals "$RC" 77 "Status"
  assert_contains "$OUT" "nvim is not installed"
  probe 1 complete none
  assert_equals "$RC" 1 "Status with REQUIRE_NVIM_PLUGINS=1"
  assert_contains "$OUT" "nvim is not installed"
}

test_a_file_with_its_plugins_gets_a_home_of_its_own() {
  probe 1 complete
  assert_equals "$RC" 0 "Status"
  assert_equals "$OUT" \
    "plugins in $TEST_TMP_DIR/complete/nvim, home in $TEST_TMP_DIR/nvim-embed-home"
}

run_test_functions
run_tests
