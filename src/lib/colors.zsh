#!/usr/bin/env zsh

# colors.zsh - Terminal color and style codes, and colorize()
#
# The codes hold a real escape character ($'\033'), so they work in every kind of
# output: echo, print -r, printf '%s' and here-documents. All of them are empty when
# NO_COLOR is set to anything but an empty string (https://no-color.org).

# Basic color codes (16-color palette)
# Use typeset -gA (global, associative) so variable persists when sourced
# from inside a function (e.g., lib_load). Skip if already defined.
if (( ! ${+COLORS} )); then
typeset -gA COLORS=(
  # Foreground colors
  [BLACK]=$'\033[30m'
  [RED]=$'\033[31m'
  [GREEN]=$'\033[32m'
  [YELLOW]=$'\033[33m'
  [BLUE]=$'\033[34m'
  [MAGENTA]=$'\033[35m'
  [CYAN]=$'\033[36m'
  [WHITE]=$'\033[37m'
  [DEFAULT]=$'\033[39m'

  # Bright foreground colors
  [BRIGHT_BLACK]=$'\033[90m'
  [BRIGHT_RED]=$'\033[91m'
  [BRIGHT_GREEN]=$'\033[92m'
  [BRIGHT_YELLOW]=$'\033[93m'
  [BRIGHT_BLUE]=$'\033[94m'
  [BRIGHT_MAGENTA]=$'\033[95m'
  [BRIGHT_CYAN]=$'\033[96m'
  [BRIGHT_WHITE]=$'\033[97m'

  # Background colors
  [BG_BLACK]=$'\033[40m'
  [BG_RED]=$'\033[41m'
  [BG_GREEN]=$'\033[42m'
  [BG_YELLOW]=$'\033[43m'
  [BG_BLUE]=$'\033[44m'
  [BG_MAGENTA]=$'\033[45m'
  [BG_CYAN]=$'\033[46m'
  [BG_WHITE]=$'\033[47m'
  [BG_DEFAULT]=$'\033[49m'

  # Bright background colors
  [BG_BRIGHT_BLACK]=$'\033[100m'
  [BG_BRIGHT_RED]=$'\033[101m'
  [BG_BRIGHT_GREEN]=$'\033[102m'
  [BG_BRIGHT_YELLOW]=$'\033[103m'
  [BG_BRIGHT_BLUE]=$'\033[104m'
  [BG_BRIGHT_MAGENTA]=$'\033[105m'
  [BG_BRIGHT_CYAN]=$'\033[106m'
  [BG_BRIGHT_WHITE]=$'\033[107m'
)
fi

# Text style codes
if (( ! ${+STYLES} )); then
typeset -gA STYLES=(
  [RESET]=$'\033[0m'
  [BOLD]=$'\033[1m'
  [DIM]=$'\033[2m'
  [ITALIC]=$'\033[3m'
  [UNDERLINE]=$'\033[4m'
  [BLINK]=$'\033[5m'
  [REVERSE]=$'\033[7m'
  [HIDDEN]=$'\033[8m'
  [STRIKETHROUGH]=$'\033[9m'

  # Reset individual styles
  [NO_BOLD]=$'\033[21m'
  [NO_DIM]=$'\033[22m'
  [NO_ITALIC]=$'\033[23m'
  [NO_UNDERLINE]=$'\033[24m'
  [NO_BLINK]=$'\033[25m'
  [NO_REVERSE]=$'\033[27m'
  [NO_HIDDEN]=$'\033[28m'
  [NO_STRIKETHROUGH]=$'\033[29m'
)
fi

# Special color aliases for common use cases
if (( ! ${+COLOR_ALIASES} )); then
typeset -gA COLOR_ALIASES=(
  [SUCCESS]="${COLORS[GREEN]}"
  [ERROR]="${COLORS[RED]}"
  [WARNING]="${COLORS[YELLOW]}"
  [INFO]="${COLORS[CYAN]}"
  [DEBUG]="${COLORS[BRIGHT_BLACK]}"
  [PRIMARY]="${COLORS[BLUE]}"
  [SECONDARY]="${COLORS[MAGENTA]}"
  [MUTED]="${COLORS[BRIGHT_BLACK]}"
)
fi

if [[ -n "${NO_COLOR:-}" ]]; then
  () {
    local name
    for name in ${(k)COLORS}; do COLORS[$name]=""; done
    for name in ${(k)STYLES}; do STYLES[$name]=""; done
    for name in ${(k)COLOR_ALIASES}; do COLOR_ALIASES[$name]=""; done
  }
fi

# Apply color to text
# Usage: colorize <color> <text...>
# The color is a name from COLORS or COLOR_ALIASES, or a raw escape sequence.
colorize() {
  local color="$1"
  shift
  local text="$*" code=""

  if (( ${+COLORS[$color]} )); then
    code="${COLORS[$color]}"
  elif (( ${+COLOR_ALIASES[$color]} )); then
    code="${COLOR_ALIASES[$color]}"
  elif [[ "$color" == $'\033'* || "$color" == '\'* ]]; then
    [[ -n "${NO_COLOR:-}" ]] || code="$color"
  else
    print -ru2 -- "colorize: unknown color '$color'"
  fi

  echo -e "${code}${text}${code:+${STYLES[RESET]}}"
}

# Check if stdout is a terminal that shows colors, and the user did not turn them off
supports_colors() {
  [[ -z "${NO_COLOR:-}" && -t 1 && -n "${TERM:-}" && "$TERM" != "dumb" ]]
}

# ============================================================================
# Backwards Compatibility Variables
# Simple exported variables for scripts using ${RED}text${NC} pattern
# ============================================================================

# Export color variables for backwards compatibility
# These are always defined, and empty with NO_COLOR - scripts can check [[ -t 1 ]] if needed
export RED="${COLORS[RED]}"
export GREEN="${COLORS[GREEN]}"
export YELLOW="${COLORS[YELLOW]}"
export BLUE="${COLORS[BLUE]}"
export MAGENTA="${COLORS[MAGENTA]}"
export CYAN="${COLORS[CYAN]}"
export WHITE="${COLORS[WHITE]}"
export BOLD="${STYLES[BOLD]}"
export DIM="${STYLES[DIM]}"
export NC="${STYLES[RESET]}"
export RESET="${STYLES[RESET]}"
