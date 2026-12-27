#!/usr/bin/env zsh
# Smoke Tests: Basic Functionality Verification
# TEST_SIZE: small
# Quick checks to ensure basic dotfiles functionality works

# The runner sets these. The defaults are for a file that is started directly.
export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/framework.zsh"

# Test that essential commands exist
test_essential_commands() {
  log "TRACE" "Testing essential command availability"
  [[ $VERBOSE -ge 1 ]] && log "DEBUG" "Checking for required system commands"

  local -a essential_commands=(
    git
    zsh
    nvim
    curl
    grep
    sed
    awk
    find
  )

  local missing=0
  for cmd in "${essential_commands[@]}"; do
    if command -v "$cmd" >/dev/null 2>&1; then
      [[ $VERBOSE -ge 2 ]] && log "DEBUG" "✓ Found: $cmd ($(command -v "$cmd"))"
    else
      log "ERROR" "Missing essential command: $cmd"
      ((missing++))
    fi
  done

  if [[ $missing -eq 0 ]]; then
    [[ $VERBOSE -ge 1 ]] && log "SUCCESS" "All essential commands available"
    return 0
  else
    log "ERROR" "$missing essential commands missing"
    return 1
  fi
}

# Test that config files are readable
test_config_files_readable() {
  log "TRACE" "Testing configuration file readability"
  [[ $VERBOSE -ge 1 ]] && log "DEBUG" "Checking if all config files are readable"

  local -a config_files=(
    "$DOTFILES_DIR/src/neovim/init.lua"
    "$DOTFILES_DIR/src/zsh/zshrc"
    "$DOTFILES_DIR/src/git/gitconfig"
    "$DOTFILES_DIR/src/tmux.conf"
  )

  local unreadable=0
  for file in "${config_files[@]}"; do
    if [[ -r "$file" ]]; then
      local size=$(wc -c <"$file" 2>/dev/null)
      [[ $VERBOSE -ge 2 ]] && log "DEBUG" "✓ Readable: $(basename "$file") ($size bytes)"
    elif [[ -f "$file" ]]; then
      log "ERROR" "File exists but not readable: $file"
      ((unreadable++))
    else
      log "ERROR" "File does not exist: $file"
      ((unreadable++))
    fi
  done

  if [[ $unreadable -eq 0 ]]; then
    [[ $VERBOSE -ge 1 ]] && log "SUCCESS" "All config files are readable"
    return 0
  else
    return 1
  fi
}

# Test directory structure
test_directory_structure() {
  log "TRACE" "Testing dotfiles directory structure"
  [[ $VERBOSE -ge 1 ]] && log "DEBUG" "Verifying expected directories exist"

  local -a expected_dirs=(
    "$DOTFILES_DIR/src"
    "$DOTFILES_DIR/src/neovim"
    "$DOTFILES_DIR/src/zsh"
    "$DOTFILES_DIR/src/scripts"
    "$DOTFILES_DIR/src/setup"
    "$DOTFILES_DIR/src/git"
    "$DOTFILES_DIR/test"
  )

  local missing=0
  for dir in "${expected_dirs[@]}"; do
    if [[ -d "$dir" ]]; then
      local count=$(find "$dir" -maxdepth 1 -type f | wc -l)
      [[ $VERBOSE -ge 2 ]] && log "DEBUG" "✓ $(basename "$dir")/ ($count files)"
    else
      log "ERROR" "Missing directory: $dir"
      ((missing++))
    fi
  done

  if [[ $missing -eq 0 ]]; then
    [[ $VERBOSE -ge 1 ]] && log "SUCCESS" "Directory structure is intact"
    return 0
  else
    return 1
  fi
}

# Test file permissions
test_file_permissions() {
  log "TRACE" "Testing file permissions"
  [[ $VERBOSE -ge 1 ]] && log "DEBUG" "Checking for permission issues"

  local issues=0

  # Check for world-writable files (security risk)
  local world_writable=$(find "$DOTFILES_DIR" -type f -perm -002 2>/dev/null | head -5)

  if [[ -n "$world_writable" ]]; then
    log "ERROR" "World-writable files found:"
    echo "$world_writable" | while read -r file; do
      log "ERROR" "  $file"
    done
    ((issues++))
  else
    [[ $VERBOSE -ge 1 ]] && log "SUCCESS" "No world-writable files"
  fi

  # Check scripts are executable
  for script in "$DOTFILES_DIR"/src/scripts/*; do
    [[ -f "$script" ]] || continue
    [[ "$script" == *.md ]] && continue
    [[ "$script" == *.json ]] && continue

    if [[ ! -x "$script" ]]; then
      log "ERROR" "Not executable: $script"
      ((issues++))
    fi
  done

  [[ $issues -eq 0 ]] || return 1
  return 0
}

# Test for obvious syntax errors
test_no_obvious_syntax_errors() {
  log "TRACE" "Testing for obvious syntax errors"
  [[ $VERBOSE -ge 1 ]] && log "DEBUG" "Quick syntax validation"

  local errors=0

  # Check Lua files
  if command -v luac >/dev/null 2>&1; then
    local bad_lua=$(find "$DOTFILES_DIR/src/neovim" -name "*.lua" ! -exec luac -p {} \; 2>&1)
    if [[ -n "$bad_lua" ]]; then
      log "ERROR" "Lua syntax errors: $bad_lua"
      ((errors++))
    else
      [[ $VERBOSE -ge 1 ]] && log "SUCCESS" "No Lua syntax errors"
    fi
  fi

  # Check shell scripts with the interpreter their shebang names: several
  # .sh files here are zsh scripts (${0:A:h} etc.) that bash -n rejects.
  local shell_errors=0
  for script in "$DOTFILES_DIR"/src/{scripts,setup,theme}/*.sh; do
    [[ -f "$script" ]] || continue

    if head -1 "$script" | grep -q "zsh"; then
      zsh -n "$script" 2>/dev/null || ((shell_errors++))
    else
      bash -n "$script" 2>/dev/null || ((shell_errors++))
    fi
  done

  if [[ $shell_errors -gt 0 ]]; then
    log "ERROR" "Found $shell_errors shell syntax errors"
    ((errors++))
  else
    [[ $VERBOSE -ge 1 ]] && log "SUCCESS" "No shell syntax errors"
  fi

  [[ $errors -eq 0 ]] || return 1
  return 0
}

run_test_functions
run_tests
