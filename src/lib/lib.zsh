#!/usr/bin/env zsh

# lib.zsh - Master library loader with dependency management
# Provides centralized loading of ZSH library modules

# Library configuration
typeset -g LIB_DIR="${0:A:h}"
typeset -g LIB_VERBOSE=${LIB_VERBOSE:-0}
typeset -g LIB_STRICT=${LIB_STRICT:-1}
typeset -gA LIB_LOADED=()
typeset -gA LIB_DEPENDENCIES=(
  [colors]=""
  [config]=""
  [die]="colors logging"
  [installer]=""
  [logging]="colors"
  [utils]=""
)

# Load a library module
lib_load() {
  local module="$1" dep

  # Check if already loaded (use :- for set -u compatibility)
  if [[ -n "${LIB_LOADED[$module]:-}" ]]; then
    [[ $LIB_VERBOSE -eq 1 ]] && echo "Library already loaded: $module" >&2
    return 0
  fi

  # Check if library file exists
  local lib_file="${LIB_DIR}/${module}.zsh"
  if [[ ! -f "$lib_file" ]]; then
    if [[ $LIB_STRICT -eq 1 ]]; then
      print -ru2 -- "lib_load: unknown module '$module'" \
        "(available: ${(j:, :)${(@ok)LIB_DEPENDENCIES}})"
      return 1
    else
      [[ $LIB_VERBOSE -eq 1 ]] && echo "Library not found: $module (skipping)" >&2
      return 0
    fi
  fi

  # Load dependencies first
  if [[ -n "${LIB_DEPENDENCIES[$module]:-}" ]]; then
    for dep in ${=LIB_DEPENDENCIES[$module]}; do
      if ! lib_load "$dep"; then
        echo "Failed to load dependency '$dep' for module '$module'" >&2
        return 1
      fi
    done
  fi

  # Source the library
  [[ $LIB_VERBOSE -eq 1 ]] && echo "Loading library: $module" >&2
  if source "$lib_file"; then
    LIB_LOADED[$module]=1
    return 0
  else
    echo "Failed to load library: $module" >&2
    return 1
  fi
}

# Load multiple libraries
lib_load_all() {
  local module failed=0

  for module in "$@"; do
    if ! lib_load "$module"; then
      failed=1
    fi
  done

  return $failed
}

# Load core libraries
lib_load_core() {
  lib_load_all colors utils logging die
}

# Auto-load core libraries if LIB_AUTOLOAD is set
if [[ "${LIB_AUTOLOAD:-0}" -eq 1 ]]; then
  lib_load_core
fi

# Note: In zsh, functions are available in subshells by default
# No need to export them (export -f is a bash-ism that prints function defs in zsh)
