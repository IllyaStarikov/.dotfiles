#!/usr/bin/env zsh

# config.zsh - Configuration file reading library
# Provides helper functions for reading JSON config files from config/ directory

# The config/ directory of the checkout that holds this file
typeset -g CONFIG_DIR="${0:A:h:h:h}/config"

# Warn about a config file that jq cannot parse. Callers fall back to their
# defaults, so without this a typo in the file would go unnoticed.
_config_warn_if_invalid() {
  jq empty "$1" &>/dev/null || echo "Warning: ignoring invalid JSON in $1" >&2
}

# Read a value from a config JSON file
# Usage: get_config "packages.json" ".brew.core[]"
# Args:
#   $1 - config file name (relative to config/ directory)
#   $2 - jq query string
#   $3 - default value if query fails or file missing (optional)
# Returns: the value from config, or default if it is missing or null
get_config() {
  local config_file="${CONFIG_DIR}/$1"
  local query="$2"
  local default="${3:-}"
  local result=""

  if [[ -f "$config_file" ]] && command -v jq &>/dev/null; then
    # Only null counts as missing: jq's own `//` would also replace false.
    # The || branch keeps a failing jq from ending a `set -e` caller.
    result=$(jq -r "($query) | if . == null then empty else . end" "$config_file" 2>/dev/null) || {
      result=""
      _config_warn_if_invalid "$config_file"
    }
  fi

  print -r -- "${result:-$default}"
}

# Read an array from config, one value per line
# Usage: get_config_array "packages.json" ".npm"
# Args:
#   $1 - config file name (relative to config/ directory)
#   $2 - jq query string (should point to an array)
# Prints nothing when the file or the key is missing.
get_config_array() {
  local config_file="${CONFIG_DIR}/$1"
  local query="$2"

  if [[ -f "$config_file" ]] && command -v jq &>/dev/null; then
    jq -r "${query}[]?" "$config_file" 2>/dev/null || _config_warn_if_invalid "$config_file"
  fi
}

# Read config into a zsh array variable
# Usage: load_config_array packages "packages.json" ".brew.core"
# Args:
#   $1 - variable name to store array in
#   $2 - config file name (relative to config/ directory)
#   $3 - jq query string (should point to an array)
# The array ends up empty when the file or the key is missing.
load_config_array() {
  # No local variables: one with the name of the caller's array would shadow it.
  # Unquoted, the split drops empty lines, so no output gives an empty array.
  set -A "$1" ${(f)"$(get_config_array "$2" "$3")"}
}

# Check if a config file exists
# Usage: if has_config "packages.json"; then ...
# Args:
#   $1 - config file name (relative to config/ directory)
# Returns: 0 if exists, 1 if not
has_config() {
  local config_file="${CONFIG_DIR}/$1"
  [[ -f "$config_file" ]]
}
