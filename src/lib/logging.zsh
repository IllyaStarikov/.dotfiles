#!/usr/bin/env zsh

# logging.zsh - Clean, simple logging library for ZSH scripts
# Usage: LOG <LEVEL> <MESSAGE>
# Example: LOG INFO "Starting application"
#          LOG ERROR "Failed to connect"

# Default log level if not set
typeset -g LOG_LEVEL=${LOG_LEVEL:-INFO}

# Color codes and tables — guarded so re-sourcing doesn't abort with
# "read-only variable" (matches colors.zsh's idiom).
if (( ! ${+LOG_COLOR_RESET} )); then
  typeset -gr LOG_COLOR_RESET=$'\033[0m'
  typeset -gr LOG_COLOR_BOLD=$'\033[1m'
  typeset -gr LOG_COLOR_RED=$'\033[31m'
  typeset -gr LOG_COLOR_GREEN=$'\033[32m'
  typeset -gr LOG_COLOR_YELLOW=$'\033[33m'
  typeset -gr LOG_COLOR_BLUE=$'\033[34m'
  typeset -gr LOG_COLOR_MAGENTA=$'\033[35m'
  typeset -gr LOG_COLOR_CYAN=$'\033[36m'
  typeset -gr LOG_COLOR_GRAY=$'\033[90m'
fi

if (( ! ${+LOG_LEVELS} )); then
  typeset -grA LOG_LEVELS=(
    [TRACE]=0
    [DEBUG]=1
    [INFO]=2
    [WARN]=3
    [ERROR]=4
    [FATAL]=5
  )
fi

if (( ! ${+LOG_COLORS} )); then
  typeset -grA LOG_COLORS=(
    [TRACE]="${LOG_COLOR_GRAY}"
    [DEBUG]="${LOG_COLOR_GRAY}"
    [INFO]="${LOG_COLOR_CYAN}"
    [WARN]="${LOG_COLOR_YELLOW}"
    [ERROR]="${LOG_COLOR_RED}"
    [FATAL]="${LOG_COLOR_BOLD}${LOG_COLOR_RED}"
  )
fi

# Main logging function
LOG() {
  local level="${1:u}"  # Convert to uppercase
  shift
  local message="$*"

  # Get current and message log level values. An unknown name counts as INFO.
  local current_level_value="${LOG_LEVELS[${LOG_LEVEL:u}]:-2}"
  local message_level_value="${LOG_LEVELS[$level]:-2}"

  # Only log if message level >= current log level
  if [[ $message_level_value -ge $current_level_value ]]; then
    local color="" reset="" timestamp=""
    if [[ -z "${NO_COLOR:-}" ]]; then
      color="${LOG_COLORS[$level]:-}"
      reset="$LOG_COLOR_RESET"
    fi

    # Add timestamp if LOG_TIMESTAMP is set
    if [[ -n "${LOG_TIMESTAMP:-}" ]]; then
      timestamp="[$(date '+%Y-%m-%d %H:%M:%S')] "
    fi

    # Output format: [LEVEL] message
    print -ru2 -- "${color}${timestamp}[${level}]${reset} ${message}"
  fi
}

# Convenience functions for common log levels
TRACE() { LOG TRACE "$@"; }
DEBUG() { LOG DEBUG "$@"; }
INFO()  { LOG INFO "$@"; }
WARN()  { LOG WARN "$@"; }
ERROR() { LOG ERROR "$@"; }
FATAL() { LOG FATAL "$@"; }

# Functions are automatically available when sourced in ZSH
# No need to export them
