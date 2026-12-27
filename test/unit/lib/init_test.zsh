#!/usr/bin/env zsh
# Unit tests for init.zsh and lib.zsh (library loader)

# Get the test directory path
TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

# Set up test environment
export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

# Test framework
source "${TEST_DIR}/lib/test_helpers.zsh"

# Run code in a clean zsh, in a script file as the callers do: `zsh -c` can report
# success for an error that ends a script. Sets RC, OUT and ERR.
run_child() {
  print -r -- "$1" >"$TEST_TMP_DIR/child.zsh"
  RC=0
  env -i PATH="$PATH" HOME="$TEST_TMP_DIR" LIB="$DOTFILES_DIR/src/lib" "${@:2}" \
    zsh -f "$TEST_TMP_DIR/child.zsh" </dev/null \
    >"$TEST_TMP_DIR/child.out" 2>"$TEST_TMP_DIR/child.err" || RC=$?
  OUT="$(<"$TEST_TMP_DIR/child.out")"
  ERR="$(<"$TEST_TMP_DIR/child.err")"
}

# ============================================================================
# init.zsh
# ============================================================================

test_init_loads_the_core_modules_and_sets_dotfiles() {
  run_child 'source $LIB/init.zsh || exit 9
    print -r -- ${(ok)LIB_LOADED}
    print -r -- "$DOTFILES"
    whence -w colorize command_exists LOG die'
  assert_success "$RC" "$ERR" && assert_empty "$ERR" && assert_equals "$OUT" \
    "colors die logging utils
${DOTFILES_DIR:A}
colorize: function
command_exists: function
LOG: function
die: function"
}

test_init_keeps_an_existing_dotfiles() {
  run_child 'source $LIB/init.zsh || exit 9; print -r -- "$DOTFILES"' DOTFILES="$TEST_TMP_DIR"
  assert_success "$RC" "$ERR" && assert_equals "$OUT" "$TEST_TMP_DIR"
}

test_init_rejects_a_missing_dotfiles() {
  run_child 'source $LIB/init.zsh || exit 9' DOTFILES="$TEST_TMP_DIR/absent"
  assert_equals "$RC" 9 && assert_contains "$ERR" "DOTFILES directory not found"
}

# Interactive shells export DOTFILES for ~/.dotfiles. A copy or a worktree must still
# run its own library with its own config.
test_a_copy_uses_its_own_library_and_config() {
  local copy="$TEST_TMP_DIR/copy"
  mkdir -p "$copy/src" "$copy/config"
  cp -R "$DOTFILES_DIR/src/lib" "$copy/src/"
  print -r -- '{}' >"$copy/config/urls.json"

  run_child 'source $COPY/src/lib/init.zsh || exit 9
    lib_load_all config installer
    print -rl -- "$LIB_DIR" "$CONFIG_DIR" "$INSTALLER_URLS_JSON"' \
    COPY="$copy" DOTFILES="$DOTFILES_DIR"
  assert_success "$RC" "$ERR" && assert_equals "$OUT" \
    "${copy:A}/src/lib
${copy:A}/config
${copy:A}/config/urls.json"
}

test_init_works_when_dotfiles_is_another_directory() {
  mkdir -p "$TEST_TMP_DIR/empty"
  run_child 'source $LIB/init.zsh && whence -w command_exists' DOTFILES="$TEST_TMP_DIR/empty"
  assert_success "$RC" "$ERR" && assert_equals "$OUT" "command_exists: function"
}

# ============================================================================
# lib_load
# ============================================================================

test_lib_load_pulls_in_dependencies() {
  # colors and logging, which die needs for its messages
  run_child 'source $LIB/lib.zsh; lib_load die; print -r -- ${(ok)LIB_LOADED}'
  assert_success "$RC" "$ERR" && assert_equals "$OUT" "colors die logging"
}

test_lib_load_loads_a_module_once() {
  run_child 'source $LIB/lib.zsh
    lib_load colors
    colorize() { print mine; }
    lib_load colors
    colorize'
  assert_success "$RC" "$ERR" && assert_equals "$OUT" "mine"
}

test_lib_load_of_an_unknown_module_fails() {
  run_child 'source $LIB/lib.zsh; lib_load confg'
  assert_equals "$RC" 1 && assert_equals "$ERR" "lib_load: unknown module 'confg'\
 (available: colors, config, die, installer, logging, utils)" || return 1
  run_child 'source $LIB/lib.zsh; lib_load confg' LIB_STRICT=0
  assert_success "$RC" "with LIB_STRICT=0" && assert_empty "$ERR"
}

test_every_module_file_is_registered() {
  run_child 'source $LIB/lib.zsh; print -rl -- ${(ok)LIB_DEPENDENCIES}'
  local -a files=("$DOTFILES_DIR"/src/lib/*.zsh(:t:r))
  files=(${files:#(init|lib)})
  assert_equals "$OUT" "${(F)files}"
}

test_init_fails_when_a_core_module_is_missing() {
  local copy="$TEST_TMP_DIR/incomplete"
  mkdir -p "$copy/src"
  cp -R "$DOTFILES_DIR/src/lib" "$copy/src/"
  rm "$copy/src/lib/utils.zsh"
  run_child 'source $COPY/src/lib/init.zsh || exit 9' COPY="$copy"
  assert_equals "$RC" 9 && assert_contains "$ERR" "unknown module 'utils'"
}

test_lib_load_all_reports_a_failure_and_loads_the_rest() {
  run_child 'set -e
    source $LIB/lib.zsh
    lib_load_all nope utils || print "status $?"
    whence -w command_exists'
  assert_equals "$OUT" $'status 1\ncommand_exists: function'
}

test_the_library_leaves_the_variables_of_the_caller_alone() {
  # warn_create_global reports a function that sets a variable it did not declare.
  run_child 'setopt warn_create_global
    module=mine dep=mine failed=mine name=mine
    source $LIB/init.zsh
    lib_load_all config installer
    colorize RED x; LOG INFO x; warn x
    print -r -- "$module $dep $failed $name"' NO_COLOR=1
  assert_success "$RC" && assert_equals "$OUT" $'x\nmine mine mine mine' \
    && assert_equals "$ERR" $'[INFO] x\n[WARN] x'
}

test_the_library_defines_only_its_own_variables() {
  # Everything else that shows up is a variable that some code forgot to declare local.
  local -a allowed=(
    'BLUE|BOLD|CYAN|DIM|GREEN|MAGENTA|NC|RED|RESET|WHITE|YELLOW'
    'COLORS|COLOR_ALIASES|STYLES|CONFIG_DIR|DOTFILES|EXIT_CODES|INSTALLER_URLS_JSON'
    'DIE_COLOR|DIE_STACK_TRACE'
    'LIB_DEPENDENCIES|LIB_DIR|LIB_LOADED|LIB_STRICT|LIB_VERBOSE'
    'LOG_COLORS|LOG_COLOR_*|LOG_LEVEL|LOG_LEVELS'
  )
  run_child 'zmodload zsh/parameter
    typeset -A before
    before=("${(@kv)parameters}")
    source $LIB/init.zsh
    lib_load_all config installer
    for name in ${(ok)parameters}; do
      (( ${+before[$name]} )) || [[ $name == (before|name|${~ALLOWED}) ]] || print -r -- $name
    done' ALLOWED="${(j:|:)allowed}"
  assert_success "$RC" "$ERR" && assert_empty "$OUT" "undocumented global variables"
}

test_autoload_loads_the_core_modules() {
  run_child 'source $LIB/lib.zsh; print -r -- loaded: ${(ok)LIB_LOADED}'
  assert_equals "$OUT" "loaded:" "without LIB_AUTOLOAD" || return 1
  run_child 'source $LIB/lib.zsh; print -r -- loaded: ${(ok)LIB_LOADED}' LIB_AUTOLOAD=1
  assert_equals "$OUT" "loaded: colors die logging utils" "with LIB_AUTOLOAD=1"
}

# ============================================================================
# README.md
# ============================================================================

# Print the commands that the zsh examples in src/lib/README.md run, one per line.
readme_commands() {
  local line in_block=0
  while IFS= read -r line; do
    case "$line" in
      '```zsh') in_block=1; continue ;;
      '```') in_block=0; continue ;;
    esac
    (( in_block )) || continue
    # x=$(command ...) runs the command; other assignments run nothing.
    [[ "$line" =~ '^[a-z_]+=\$\((.*)\)' ]] && line="$match[1]"
    [[ -z "$line" || "$line" == \#* || "$line" =~ '^[A-Za-z_]+\+?=' ]] && continue
    print -r -- "$line"
  done <"$DOTFILES_DIR/src/lib/README.md"
}

test_readme_examples_use_functions_that_exist() {
  local commands="$(readme_commands)"
  assert_contains "$commands" "get_config " && assert_contains "$commands" "colorize " \
    || return 1
  run_child 'source $LIB/init.zsh
    lib_load_all config installer
    while IFS= read -r line; do
      whence -- "${line%% *}" >/dev/null || print -r -- "not defined: $line"
      # An example with the wrong argument order names an unknown color.
      [[ $line == colorize\ * ]] && eval "$line" >/dev/null
    done <<<"$COMMANDS"' COMMANDS="$commands"
  assert_empty "$OUT$ERR"
}

# Print the first zsh example under a "## " heading of src/lib/README.md.
readme_example() {
  local line section="" in_block=0
  while IFS= read -r line; do
    case "$line" in
      '## '*) section="${line#\#\# }" ;;
      '```zsh') [[ "$section" == "$1" ]] && in_block=1 ;;
      '```') (( in_block )) && return ;;
      *) (( in_block )) && print -r -- "$line" ;;
    esac
  done <"$DOTFILES_DIR/src/lib/README.md"
}

# A new script starts as a copy of the Quick Start. In a second checkout it must load the
# library next to it, not the one in $DOTFILES, also when it runs through a symlink.
test_readme_quick_start_loads_the_library_of_its_own_checkout() {
  local copy="$TEST_TMP_DIR/quick_start" example="$(readme_example "Quick Start")" dir
  assert_contains "$example" "lib/init.zsh" || return 1
  mkdir -p "$copy"/src/{scripts,setup} "$copy/bin"
  cp -R "$DOTFILES_DIR/src/lib" "$copy/src/"
  for dir in scripts setup; do
    print -r -- "$example"$'\nprint -r -- "$LIB_DIR $line_length"' >"$copy/src/$dir/example"
    ln -s "$copy/src/$dir/example" "$copy/bin/$dir"
    run_child 'zsh -f $EXAMPLE' EXAMPLE="$copy/bin/$dir" DOTFILES="$DOTFILES_DIR"
    assert_success "$RC" "src/$dir: $ERR" && assert_contains "$ERR" "Hello, world" "src/$dir" \
      && assert_equals "$OUT" "${copy:A}/src/lib 100" "src/$dir" || return 1
  done
}

# ============================================================================
# Run Tests
# ============================================================================

run_test_functions
run_tests
