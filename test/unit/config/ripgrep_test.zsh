#!/usr/bin/env zsh
# Unit tests for src/ripgreprc. Every rg on the machine reads that file through
# RIPGREP_CONFIG_PATH, including the ones whose output Neovim parses.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

if ! command -v rg >/dev/null 2>&1; then
  skip "ripgrep is not installed"
  exit 77
fi

RG_FIXTURE="$TEST_TMP_DIR/ripgrep"

# Run rg with the repo's config in the fixture directory. Without a path argument rg
# would search a piped stdin instead of the directory.
rg_configured() {
  (cd "$RG_FIXTURE" && RIPGREP_CONFIG_PATH="$DOTFILES_DIR/src/ripgreprc" command rg "$@" </dev/null)
}

setup_fixture() {
  rm -rf "$RG_FIXTURE"
  mkdir -p "$RG_FIXTURE/node_modules" "$RG_FIXTURE/.hidden"
  print -l one two 'a needle here' four five >"$RG_FIXTURE/file.txt"
  print 'needle' >"$RG_FIXTURE/node_modules/dep.txt"
  print 'needle' >"$RG_FIXTURE/.hidden/dot.txt"
}

test_config_is_accepted() {
  local errors
  errors="$(rg_configured needle file.txt 2>&1 >/dev/null)"
  assert_success $? "rg should accept every flag in ripgreprc"
  assert_empty "$errors" "rg should not complain about ripgreprc"
}

# Telescope, :grep and the todos alias read one match per line. A context line
# reaches them as a row with no file name.
test_parsed_output_holds_only_matches() {
  local output
  output="$(rg_configured --color=never --no-heading --with-filename --line-number --column \
    --smart-case needle file.txt)"
  assert_equals "$output" "file.txt:3:3:a needle here"
}

# rg drops to a single thread as soon as it has to sort.
test_config_keeps_the_default_thread_count() {
  local configured default
  configured="$(rg_configured --debug --files 2>&1 >/dev/null | grep -o 'using [0-9]* thread')"
  default="$(rg_configured --no-config --debug --files 2>&1 >/dev/null \
    | grep -o 'using [0-9]* thread')"
  if [[ -z "$default" ]]; then
    skip "this rg does not report its thread count"
    return
  fi
  assert_equals "$configured" "$default"
}

test_hidden_files_are_searched_and_dependencies_are_not() {
  local LC_ALL=C # to sort by bytes: glibc's en_US.UTF-8 ignores the dot
  local -a files
  files=("${(@fo)$(rg_configured --files-with-matches needle)}")
  assert_equals "${(j: :)files}" ".hidden/dot.txt file.txt"
}

setup_fixture
run_test_functions
run_tests
