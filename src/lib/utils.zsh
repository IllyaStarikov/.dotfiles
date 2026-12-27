#!/usr/bin/env zsh

# utils.zsh - General utility functions for ZSH scripts

# System utilities
# ================

# Check if command exists
command_exists() {
  command -v "$1" >/dev/null 2>&1
}

# Get current OS. zsh sets $OSTYPE itself, so none of these checks starts a process.
get_os() {
  case "$OSTYPE" in
    darwin*) echo "macos" ;;
    linux*) echo "linux" ;;
    msys*|cygwin*) echo "windows" ;;
    *) echo "unknown" ;;
  esac
}

# Check if running on macOS
is_macos() {
  [[ "$OSTYPE" == darwin* ]]
}

# Check if running on Linux
is_linux() {
  [[ "$OSTYPE" == linux* ]]
}

# Get number of CPU cores
cpu_cores() {
  if is_macos; then
    sysctl -n hw.ncpu
  elif is_linux; then
    nproc
  else
    echo 1
  fi
}

# Validation utilities
# ====================

# Check if string is numeric
is_numeric() {
  [[ "$1" =~ ^[0-9]+$ ]]
}
