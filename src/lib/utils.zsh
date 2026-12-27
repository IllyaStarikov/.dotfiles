#!/usr/bin/env zsh

# utils.zsh - General utility functions for ZSH scripts

# System utilities
# ================

# Check if command exists
command_exists() {
  command -v "$1" >/dev/null 2>&1
}

# Check if running on macOS. zsh sets $OSTYPE itself, so the OS checks start no process.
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
