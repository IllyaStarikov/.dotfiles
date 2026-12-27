#!/usr/bin/env zsh
# Integration Tests: All Scripts Functionality
# TEST_SIZE: medium
# Tests that all scripts in src/scripts/ can run. What each one does is tested
# in test/unit/scripts/.

source "${TEST_DIR}/lib/framework.zsh"

# The scripts read and write below HOME. A private one also keeps the user's
# ~/.zshenv from changing PATH.
export HOME="$TEST_TMP_DIR/home"
export ZDOTDIR="$HOME"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_STATE_HOME="$HOME/.local/state"
mkdir -p "$HOME"

# Test each script in src/scripts/
test_all_scripts_executable() {
  log "TRACE" "Testing all scripts are executable"
  [[ $VERBOSE -ge 1 ]] && log "DEBUG" "Checking scripts in: $DOTFILES_DIR/src/scripts/"

  local non_executable=()
  local total_scripts=0

  for script in "$DOTFILES_DIR"/src/scripts/*; do
    [[ -f "$script" ]] || continue

    # Skip non-script files
    local basename=$(basename "$script")
    [[ "$basename" == *.md ]] && continue
    [[ "$basename" == *.txt ]] && continue
    [[ "$basename" == *.json ]] && continue
    [[ "$basename" == .formatrc ]] && continue
    [[ "$basename" == README* ]] && continue

    ((total_scripts++))

    if [[ ! -x "$script" ]]; then
      non_executable+=("$basename")
      log "ERROR" "Not executable: $basename"
    else
      [[ $VERBOSE -ge 2 ]] && log "DEBUG" "✓ Executable: $basename"
    fi
  done

  [[ $VERBOSE -ge 1 ]] && log "INFO" "Checked $total_scripts scripts, ${#non_executable[@]} not executable"

  [[ ${#non_executable[@]} -eq 0 ]] || return 1
  return 0
}

# Test that fixy --dry-run reports on a file and leaves it alone
test_fixy_dry_run() {
  local file="$TEST_TMP_DIR/sample.sh" before output rc
  printf '%s\n' '#!/bin/bash' 'echo "one"   ' '      echo "two"' >"$file"
  before="$(cksum <"$file")"

  output="$("$DOTFILES_DIR/src/scripts/fixy" --dry-run "$file" 2>&1 </dev/null)"
  rc=$?

  assert_equals "$rc" 0 "fixy --dry-run: $output"
  assert_contains "$output" "sample.sh" "fixy --dry-run should name the file"
  assert_equals "$(cksum <"$file")" "$before" "fixy --dry-run should not change the file"
}

# Test help output. The scripts are listed by name, because running every script
# that mentions --help would also run some that do not support it.
test_help_output() {
  local script output rc
  for script in src/scripts/{bugreport,censor-env,disp,extract,fallback,fixy,nvim-debug} \
    src/scripts/{scratchpad,theme} src/setup/update.sh; do
    output="$("$DOTFILES_DIR/$script" --help 2>&1 </dev/null)"
    rc=$?
    assert_equals "$rc" 0 "$script --help: $output"
    assert_contains "${output:l}" "usage" "$script --help"
  done
}

# Test all scripts for syntax errors
test_all_scripts_syntax() {
  log "TRACE" "Testing syntax of all shell scripts"
  [[ $VERBOSE -ge 1 ]] && log "DEBUG" "Running syntax checks on all scripts"

  local errors=0
  local checked=0

  for script in "$DOTFILES_DIR"/src/scripts/*; do
    [[ -f "$script" ]] || continue

    local basename=$(basename "$script")

    # Skip non-shell files
    [[ "$basename" == *.md ]] && continue
    [[ "$basename" == *.txt ]] && continue
    [[ "$basename" == *.json ]] && continue
    [[ "$basename" == .formatrc ]] && continue

    ((checked++))

    # Determine shell type from shebang
    local first_line=$(head -1 "$script" 2>/dev/null)

    if [[ "$first_line" == "#!/usr/bin/env zsh"* ]] || [[ "$first_line" == "#!/bin/zsh"* ]]; then
      if ! zsh -n "$script" 2>/dev/null; then
        log "ERROR" "Zsh syntax error in: $basename"
        [[ $VERBOSE -ge 1 ]] && zsh -n "$script" 2>&1 | head -3 | while read -r line; do
          log "DEBUG" "  $line"
        done
        ((errors++))
      else
        [[ $VERBOSE -ge 2 ]] && log "DEBUG" "✓ Valid Zsh: $basename"
      fi
    elif [[ "$first_line" == "#!/usr/bin/env bash"* ]] || [[ "$first_line" == "#!/bin/bash"* ]]; then
      if ! bash -n "$script" 2>/dev/null; then
        log "ERROR" "Bash syntax error in: $basename"
        ((errors++))
      else
        [[ $VERBOSE -ge 2 ]] && log "DEBUG" "✓ Valid Bash: $basename"
      fi
    elif [[ "$first_line" == "#!/bin/sh"* ]]; then
      if ! sh -n "$script" 2>/dev/null; then
        log "ERROR" "Shell syntax error in: $basename"
        ((errors++))
      else
        [[ $VERBOSE -ge 2 ]] && log "DEBUG" "✓ Valid Shell: $basename"
      fi
    fi
  done

  [[ $VERBOSE -ge 1 ]] && log "INFO" "Syntax checked $checked scripts, $errors errors"

  [[ $errors -eq 0 ]] || return 1
  return 0
}

run_test_functions
run_tests
