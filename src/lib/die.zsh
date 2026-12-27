#!/usr/bin/env zsh

# die.zsh - Error handling and graceful exit library
# Provides clean error reporting and exit mechanisms.

# Exit codes — guard so re-sourcing doesn't abort with "read-only variable".
if (( ! ${+EXIT_CODES} )); then
  typeset -grA EXIT_CODES=(
    [SUCCESS]=0
    [GENERAL_ERROR]=1
    [MISUSE]=2
    [CANNOT_EXECUTE]=126
    [NOT_FOUND]=127
    [INVALID_ARGUMENT]=128
    [SIGINT]=130
    [SIGTERM]=143

    # Custom exit codes (64-113 are available for user-defined codes)
    [CONFIG_ERROR]=64
    [NETWORK_ERROR]=65
    [PERMISSION_ERROR]=66
    [DEPENDENCY_ERROR]=67
    [VALIDATION_ERROR]=68
    [TIMEOUT_ERROR]=69
    [RESOURCE_ERROR]=70
    [STATE_ERROR]=71
    [IO_ERROR]=72
    [FORMAT_ERROR]=73
  )
fi

# Global error handler state
typeset -g DIE_CLEANUP_FUNCTIONS=()
typeset -g DIE_TEMP_FILES=()
# 1 prints a stack trace, 0 does not; unset, LOG_LEVEL decides
typeset -g DIE_STACK_TRACE=${DIE_STACK_TRACE:-}
typeset -g DIE_COLOR=${DIE_COLOR:-1}

# Main die function - exit with error message
# Usage: die [exit code] [message...]
# The exit code is a number or a name from EXIT_CODES. Without one it is 1 and
# every argument is part of the message.
die() {
  local exit_code="${1:-1}"
  (( $# )) && shift
  local message="$*"

  # If exit_code is a name, look it up
  if [[ -n "${EXIT_CODES[$exit_code]:-}" ]]; then
    exit_code="${EXIT_CODES[$exit_code]}"
  fi

  # Ensure exit_code is numeric
  if ! [[ "$exit_code" =~ ^[0-9]+$ ]]; then
    message="$exit_code${message:+ $message}"
    exit_code=1
  fi

  # Print error message
  if [[ -n "$message" ]]; then
    error_message "$message"
  fi

  # Print a stack trace on request: most callers report a mistake of the user
  local trace="$DIE_STACK_TRACE"
  [[ -z "$trace" && "${${LOG_LEVEL:-}:u}" == (DEBUG|TRACE) ]] && trace=1
  if [[ "$trace" == 1 ]]; then
    print_stack_trace >&2
  fi

  # Run cleanup functions
  run_cleanup

  # Exit with code
  exit "$exit_code"
}

# Print "[label] message" to stderr, in color when it is a terminal. LOG_LEVEL does not
# apply: a script must not end without saying why.
# Usage: _die_message <label> <color> <message...>
_die_message() {
  local label="$1" color="" reset=""
  if [[ "$DIE_COLOR" -eq 1 && -t 2 ]]; then
    color="${COLORS[$2]}"
    reset="${STYLES[RESET]}"
  fi
  shift 2
  print -ru2 -- "${color}[${label}]${reset} $*"
}

# Print an error message without exiting
error_message() { _die_message ERROR RED "$@"; }

# Print a warning without exiting
warn() { _die_message WARN YELLOW "$@"; }

# Remove the files in DIE_TEMP_FILES and call the functions in DIE_CLEANUP_FUNCTIONS.
# A script adds to these arrays; die runs this before it exits.
run_cleanup() {
  local file func

  # Clean up temporary files
  for file in "${DIE_TEMP_FILES[@]}"; do
    if [[ -e "$file" ]]; then
      rm -rf "$file" 2>/dev/null || true
    fi
  done

  # Run cleanup functions
  for func in "${DIE_CLEANUP_FUNCTIONS[@]}"; do
    if declare -f "$func" >/dev/null 2>&1; then
      "$func" 2>/dev/null || true
    fi
  done
}

# Print stack trace.
# Uses zsh's funcfiletrace/funcstack arrays (available in any zsh
# function). bash's `caller N` builtin is not available in zsh.
print_stack_trace() {
  echo "Stack trace:" >&2
  local i
  for ((i = 1; i <= ${#funcstack[@]}; i++)); do
    # funcstack[i] is the function name, funcfiletrace[i] is "file:line"
    # for the call site of that frame.
    local frame_name="${funcstack[$i]:-<top>}"
    local frame_loc="${funcfiletrace[$i]:-<unknown>}"
    echo "  ${frame_loc} in ${frame_name}" >&2
  done
}

# NOTE: no function "exports" here. `typeset -gx name` does NOT export a zsh
# function - it declares an exported (empty) scalar PARAMETER of that name,
# polluting child environments with vars like `die=`. Zsh functions
# defined in a sourced file are already available to the sourcing shell; see
# the same convention note in lib.zsh and logging.zsh.
