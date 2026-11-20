#!/usr/bin/env zsh

# Unit tests for symlinks.sh symlink creation script

# Tests handle errors explicitly

# Set up test environment
export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"

# Source test framework
source "$TEST_DIR/lib/test_helpers.zsh"

# Test suite for symlinks.sh
describe "symlinks.sh symlink script"

run_symlinks() {
  DOTFILES_SKIP_THEME_CACHE=1 zsh "$DOTFILES_DIR/src/setup/symlinks.sh" "$@"
}

# Test: Script exists and is executable
it "should exist and be executable" && {
  local script_path="$DOTFILES_DIR/src/setup/symlinks.sh"

  assert_file_exists "$script_path"
  assert_file_executable "$script_path"
}

# Test: Dry run mode
it "should support dry run mode" && {
  local test_home="$TEST_TMP_DIR/test_dry_run"
  mkdir -p "$test_home"

  export HOME="$test_home"

  output=$(run_symlinks --dry-run 2>&1 || true)

  if [[ "$output" == *"DRY RUN"* && ! -L "$test_home/.zshrc" ]]; then
    pass "Dry run previewed changes without creating symlinks"
  else
    fail "Dry run should not create symlinks"
  fi
}

# Test: Symlink creation
it "should create symlinks to dotfiles" && {
  local test_home="$TEST_TMP_DIR/test_symlinks"
  mkdir -p "$test_home"

  export HOME="$test_home"

  # Run symlink creation
  run_symlinks 2>&1 || true

  # Check key symlinks
  local created=0
  [[ -L "$test_home/.zshrc" ]] && ((created++))
  [[ -L "$test_home/.gitconfig" ]] && ((created++))
  [[ -L "$test_home/.tmux.conf" ]] && ((created++))

  if [[ $created -gt 0 ]]; then
    pass "Created $created symlinks"
  else
    fail "No symlinks created"
  fi
}

# Test: Backup existing files
it "should backup existing files before symlinking" && {
  local test_home="$TEST_TMP_DIR/test_backup"
  mkdir -p "$test_home"

  export HOME="$test_home"
  local backup_root="$test_home/.dotfiles.backups"

  # Create existing file
  echo "original content" >"$test_home/.zshrc"
  original_hash=$(shasum "$test_home/.zshrc" | cut -d' ' -f1)

  # Run symlink creation
  run_symlinks 2>&1 || true

  # Check if backup was created
  if [[ -d "$backup_root" ]]; then
    # Find backup file
    backup_file=$(find "$backup_root" -name ".zshrc" -type f 2>/dev/null | head -1)
    if [[ -n "$backup_file" ]] && [[ -f "$backup_file" ]]; then
      backup_hash=$(shasum "$backup_file" | cut -d' ' -f1)
      if [[ "$original_hash" == "$backup_hash" ]]; then
        pass "Original file backed up correctly"
      else
        fail "Backup file content doesn't match original"
      fi
    else
      fail "Backup file not found"
    fi
  else
    fail "Backup directory not created"
  fi
}

# Test: Handle broken symlinks
it "should replace broken symlinks" && {
  local test_home="$TEST_TMP_DIR/test_broken"
  mkdir -p "$test_home"

  export HOME="$test_home"

  # Create broken symlink
  ln -s "/nonexistent/path" "$test_home/.zshrc"

  # Run symlink creation
  run_symlinks 2>&1 || true

  # Check if symlink was replaced
  if [[ -L "$test_home/.zshrc" ]]; then
    target=$(readlink "$test_home/.zshrc")
    if [[ "$target" == *"dotfiles"* ]]; then
      pass "Broken symlink replaced"
    else
      fail "Symlink not pointing to dotfiles"
    fi
  else
    fail "Symlink not created"
  fi
}

# Test: Directory creation
it "should create necessary directories" && {
  local test_home="$TEST_TMP_DIR/test_dirs"
  mkdir -p "$test_home"

  export HOME="$test_home"

  # Run symlink creation
  run_symlinks 2>&1 || true

  # Check if config directories were created
  local dirs_created=0
  [[ -d "$test_home/.config" ]] && ((dirs_created++))
  [[ -d "$test_home/.config/nvim" ]] && ((dirs_created++))
  [[ -d "$test_home/.config/alacritty" ]] && ((dirs_created++))

  if [[ $dirs_created -gt 0 ]]; then
    pass "Created $dirs_created directories"
  else
    fail "No directories created"
  fi
}

# Test: Symlink validation
it "should validate symlink targets exist" && {
  local test_home="$TEST_TMP_DIR/test_validate"
  mkdir -p "$test_home"

  export HOME="$test_home"

  # Run symlink creation
  run_symlinks 2>&1 || true

  # Check that symlinks point to existing files
  local valid_links=0
  local invalid_links=0

  for link in "$test_home"/.* "$test_home"/.config/*; do
    if [[ -L "$link" ]]; then
      target=$(readlink "$link")
      if [[ -e "$target" ]]; then
        ((valid_links++))
      else
        ((invalid_links++))
      fi
    fi
  done

  if [[ $invalid_links -eq 0 ]] && [[ $valid_links -gt 0 ]]; then
    pass "All $valid_links symlinks are valid"
  else
    fail "$invalid_links invalid symlinks found"
  fi
}

# Test: Help message
it "should display help message" && {
  output=$(run_symlinks --help 2>&1 || true)

  if [[ "$output" == *"Usage"* || "$output" == *"usage"* || "$output" == *"symlink"* ]]; then
    pass "Help output includes usage information"
  else
    fail "Help output should include usage information"
  fi
}

# Test: Force mode
it "should support force mode to overwrite without backup" && {
  local test_home="$TEST_TMP_DIR/test_force"
  mkdir -p "$test_home"

  export HOME="$test_home"

  # Create existing file
  echo "will be overwritten" >"$test_home/.zshrc"

  # Run with force flag
  output=$(run_symlinks --force 2>&1 || true)

  # Check symlink was created
  if [[ -L "$test_home/.zshrc" ]]; then
    pass "Force mode overwrote existing file"
  else
    fail "Symlink not created in force mode"
  fi
}

# Test: Prune stale script symlinks in ~/.local/bin without touching third-party links
it "should prune broken dotfiles script symlinks in ~/.local/bin" && {
  local test_home="$TEST_TMP_DIR/test_stale_scripts"
  mkdir -p "$test_home/.local/bin" "$test_home/external"
  echo "keep" >"$test_home/external/tool"

  export HOME="$test_home"

  # Broken symlink into $DOTFILES_DIR/src/scripts/ (simulates retired displaysleep)
  ln -s "$DOTFILES_DIR/src/scripts/retired-nonexistent-script" \
    "$test_home/.local/bin/retired-nonexistent-script"
  # External symlink (must NOT be removed even if broken)
  ln -s "/nonexistent/external-tool" "$test_home/.local/bin/external-broken"
  ln -s "$test_home/external/tool" "$test_home/.local/bin/external-valid"

  # Dry-run must leave the stale symlink untouched
  run_symlinks --dry-run >/dev/null 2>&1 || true
  if [[ ! -L "$test_home/.local/bin/retired-nonexistent-script" ]]; then
    fail "Dry run should not delete stale script symlink"
  else
    # Real run should prune stale dotfiles script link, link disp, and keep external links
    run_symlinks >/dev/null 2>&1 || true
    if [[ ! -L "$test_home/.local/bin/retired-nonexistent-script" ]] \
      && [[ -L "$test_home/.local/bin/disp" ]] \
      && [[ -L "$test_home/.local/bin/external-broken" ]] \
      && [[ -L "$test_home/.local/bin/external-valid" ]]; then
      pass "Stale dotfiles script symlink pruned and external links preserved"
    else
      fail "Stale script cleanup or external link preservation failed"
    fi
  fi
}

# Run tests
run_tests
exit $?
