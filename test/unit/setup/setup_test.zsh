#!/usr/bin/env zsh
# Unit tests for install.sh setup script

# Tests handle errors explicitly

# Set up test environment
export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"

# Source test framework
source "$TEST_DIR/lib/test_helpers.zsh"

# This file executes install.sh, which works on $HOME.
export HOME="$TEST_TMP_DIR/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
mkdir -p "$HOME"

describe "install.sh setup script"

# Test: Script exists and is executable
it "should exist and be executable" && {
  assert_file_exists "$DOTFILES_DIR/src/setup/install.sh"
  assert_file_executable "$DOTFILES_DIR/src/setup/install.sh"
}

# Test: Valid shell syntax
it "should have valid shell syntax" && {
  if zsh -n "$DOTFILES_DIR/src/setup/install.sh" 2>/dev/null; then
    pass
  else
    fail "Syntax error in install.sh"
  fi
}

# Test: Help message
it "should display help message" && {
  output=$("$DOTFILES_DIR/src/setup/install.sh" --help 2>&1 || true)
  assert_contains "$output" "Usage"
  assert_contains "$output" "core"
  assert_contains "$output" "symlinks"
}

# Test: Required tools validation
it "should validate required tools" && {
  assert_command_exists "git"
}

# Test: Configuration file paths
it "should use correct configuration paths" && {
  local script_content=$(cat "$DOTFILES_DIR/src/setup/install.sh" 2>/dev/null || echo "")
  assert_contains "$script_content" "DOTFILES_DIR"
  assert_contains "$script_content" ".zshrc"
  assert_contains "$script_content" ".config"
}

# Test: Platform detection
it "should detect operating system" && {
  local script_content=$(cat "$DOTFILES_DIR/src/setup/install.sh")
  assert_contains "$script_content" "darwin"
  assert_contains "$script_content" "linux"
}

# Test: Network lookups must not abort the script. install.sh runs under
# `set -euo pipefail`, so `VAR=$(curl ... | ...)` exits the whole script when
# curl fails (e.g. the GitHub API rate-limiting a shared CI runner) and the
# "could not fetch, skipping" fallback right below it never runs. This made the
# scheduled Docker e2e job fail intermittently on "Installing lazygit...".
it "should guard curl pipeline assignments against set -e aborts" && {
  local install_sh="$DOTFILES_DIR/src/setup/install.sh" unguarded
  # Guarded = `||` on the same line, or on the next line after a `\` continuation.
  unguarded=$(awk '
    /^[[:space:]]*(local )?[A-Za-z_]+=\$\(curl[^)]*\|/ {
      line = $0; n = NR
      if (line ~ /\|\|/) next
      if (line ~ /\\$/ && (getline nxt) > 0 && nxt ~ /^[[:space:]]*\|\|/) next
      print n ": " line
    }' "$install_sh" 2>/dev/null)
  if [[ ! -f "$install_sh" ]]; then
    fail "install.sh not found at $install_sh"
  elif [[ -z "$unguarded" ]]; then
    pass
  else
    fail "Unguarded curl pipeline (add '|| VAR=\"\"'): $unguarded"
  fi
}

# Run tests
run_tests
