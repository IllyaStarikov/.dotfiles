#!/usr/bin/env zsh
# common.sh - Shared library for dotfiles scripts
#
# DESCRIPTION:
#   Provides cross-platform utilities for OS detection, colored output, and
#   error handling, for consistent functionality across macOS and Linux.
#
#   NOTE: This file is a compatibility wrapper around src/lib/.
#   New scripts should use: source "${0:A:h}/../lib/init.zsh"
#
# USAGE:
#   source "${SCRIPT_DIR}/common.sh"
#
#   # OS detection
#   if is_macos; then
#     brew install package
#   elif is_linux; then
#     apt install package
#   fi
#
#   # Colored output
#   print_color green "Success"
#   print_color red "Failed"

# Note: Strict mode (set -euo pipefail) should be set in individual scripts,
# not here, as this file is sourced and would affect the calling script's behavior

# ============================================================================
# Load Core Library
# ============================================================================

# Source the library (provides colors, utils, logging, die, and a default for
# DOTFILES). It is the one next to this file, not the one in $DOTFILES: a script
# in another checkout must run its own library.
source "${0:A:h}/../lib/init.zsh"

# ============================================================================
# Backwards Compatibility Wrappers
# These map old function names to library equivalents
# ============================================================================

# has_command - alias for command_exists
has_command() { command_exists "$1"; }

# print_color - wrapper around colorize for backwards compatibility
# Usage: print_color "color" "message"
print_color() {
  local color="${1:?Error: color required}"
  local message="${2:?Error: message required}"

  # Convert to uppercase for colorize compatibility
  local color_upper="${color:u}"

  # Check if output is a terminal
  if [[ ! -t 1 ]]; then
    echo "${message}"
    return
  fi

  colorize "${color_upper}" "${message}"
}
