#!/usr/bin/env zsh
# Unit tests for die.zsh library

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

# Run code as run_child does, with a terminal for all output. Sets OUT to what the
# terminal received, without carriage returns.
run_in_terminal() {
  local chunk
  print -r -- "$1" >"$TEST_TMP_DIR/terminal.zsh"
  OUT=""
  zmodload zsh/zpty || return 1
  zpty die_terminal env -i PATH="${(q)PATH}" HOME="${(q)TEST_TMP_DIR}" TERM=xterm-256color \
    LIB="${(q)DOTFILES_DIR}/src/lib" "${@:2}" zsh -f "${(q)TEST_TMP_DIR}/terminal.zsh"
  while zpty -r die_terminal chunk; do OUT+="$chunk"; done
  zpty -d die_terminal
  OUT="${OUT//$'\r'/}"
  OUT="${OUT%$'\n'}"
}

# The strict mode of the setup scripts, which is where die is called from.
readonly STRICT='set -euo pipefail; source $LIB/init.zsh
'

# ============================================================================
# die
# ============================================================================

# Usage: check_die <arguments as code> <exit status> <stderr>
check_die() {
  run_child "${STRICT}die $1; print survived"
  assert_equals "$RC" "$2" "status of: die $1" \
    && assert_equals "$ERR" "$3" "stderr of: die $1" \
    && assert_empty "$OUT" "stdout of: die $1"
}

test_die_accepts_a_name_a_number_or_only_a_message() {
  check_die 'CONFIG_ERROR "bad config"' 64 '[ERROR] bad config' \
    && check_die 'MISUSE "bad flag"' 2 '[ERROR] bad flag' \
    && check_die '3 boom' 3 '[ERROR] boom' \
    && check_die '"only a message"' 1 '[ERROR] only a message' \
    && check_die '"cannot read a[1] ]" twice' 1 '[ERROR] cannot read a[1] ] twice' \
    && check_die '5' 5 '' \
    && check_die '' 1 ''
}

test_die_in_an_or_list_ends_the_caller() {
  run_child "${STRICT}"'
    value=$(false || die 2 "no value"; print data) || { print "failed: $?"; exit 9; }
    print "carried on with [$value]"'
  assert_equals "$RC" 9 && assert_equals "$OUT" "failed: 2" \
    && assert_equals "$ERR" "[ERROR] no value"
}

test_die_cleans_up_before_it_exits() {
  local file="$TEST_TMP_DIR/registered file"
  : >"$file"
  run_child "${STRICT}"'
    on_exit() { print cleaned; }
    DIE_TEMP_FILES+=("$HOME/registered file")
    DIE_CLEANUP_FUNCTIONS+=(on_exit)
    die 4 stop'
  assert_equals "$RC" 4 && assert_equals "$OUT" "cleaned" || return 1
  [[ ! -e "$file" ]] || fail "the registered file is still there"
}

test_die_prints_the_call_stack_only_on_request() {
  local setting code='source $LIB/init.zsh
    load_things() { die 4 stop; }
    load_things'
  for setting in LOG_LEVEL=INFO DIE_STACK_TRACE=0 'LOG_LEVEL=DEBUG DIE_STACK_TRACE=0'; do
    run_child "$code" ${=setting}
    assert_equals "$RC" 4 && assert_equals "$ERR" "[ERROR] stop" "with $setting" || return 1
  done
  for setting in DIE_STACK_TRACE=1 LOG_LEVEL=DEBUG LOG_LEVEL=trace; do
    run_child "$code" $setting
    assert_equals "$RC" 4 && assert_contains "$ERR" "Stack trace:" "with $setting" \
      && assert_contains "$ERR" "in load_things" && assert_empty "$OUT" || return 1
  done
}

# ============================================================================
# Messages
# ============================================================================

test_messages_go_to_stderr_only() {
  run_child 'source $LIB/init.zsh; error_message "test error"; warn "test warning"'
  assert_success "$RC" && assert_empty "$OUT" \
    && assert_equals "$ERR" $'[ERROR] test error\n[WARN] test warning'
}

test_messages_are_the_same_in_a_terminal_apart_from_the_color() {
  local code='source $LIB/init.zsh; warn careful; die 3 "fatal thing"'
  run_in_terminal "$code"
  assert_equals "$OUT" $'\e[33m[WARN]\e[0m careful\n\e[31m[ERROR]\e[0m fatal thing' || return 1
  run_in_terminal "$code" NO_COLOR=1
  assert_equals "$OUT" $'[WARN] careful\n[ERROR] fatal thing' "with NO_COLOR" || return 1
  run_in_terminal "$code" DIE_COLOR=0
  assert_equals "$OUT" $'[WARN] careful\n[ERROR] fatal thing' "with DIE_COLOR=0"
}

# LOG_LEVEL is a common variable name: it must not hide why a script ended.
test_log_level_does_not_hide_the_message() {
  local code='source $LIB/init.zsh; warn careful; die 3 "fatal thing"'
  run_child "$code" LOG_LEVEL=FATAL
  assert_equals "$RC" 3 && assert_equals "$ERR" $'[WARN] careful\n[ERROR] fatal thing' || return 1
  run_in_terminal "$code" LOG_LEVEL=FATAL
  assert_contains "$OUT" "careful" && assert_contains "$OUT" "fatal thing"
}

test_messages_keep_their_backslashes() {
  run_child 'source $LIB/init.zsh; warn "C:\new\table"; die 1 "bad pattern: \d+\t(x)"'
  assert_equals "$ERR" '[WARN] C:\new\table
[ERROR] bad pattern: \d+\t(x)'
}

# ============================================================================
# Strict mode
# ============================================================================

# Most callers use `set -u`, where reading a missing key or variable is an error.
test_library_works_under_nounset() {
  run_child 'set -euo pipefail
    source $LIB/init.zsh
    lib_load_all config installer
    print -r -- "$(colorize RED a)$(colorize SUCCESS b)$(colorize nothing c)"
    supports_colors || :
    get_os; is_macos || :; is_linux || :
    cpu_cores; is_numeric 1; command_exists zsh
    LOG WARN a; LOG nothing b; TRACE c; DEBUG d; INFO e; WARN f; ERROR g; FATAL h
    get_config absent.json .a; has_config absent.json || :
    load_config_array list absent.json .a
    warn i; error_message j; print_stack_trace; run_cleanup
    print finished'
  assert_success "$RC" "$ERR" && assert_contains "$OUT" "finished" \
    && assert_not_contains "$ERR" "parameter not set"
}

# ============================================================================
# Run Tests
# ============================================================================

run_test_functions
run_tests
