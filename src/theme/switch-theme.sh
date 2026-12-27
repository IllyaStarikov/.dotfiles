#!/usr/bin/env zsh
# ════════════════════════════════════════════════════════════════════════════════
# switch-theme.sh - Dynamic theme switcher for terminal applications
# ════════════════════════════════════════════════════════════════════════════════
#
# DESCRIPTION:
#   Switches the themes of terminal applications together: Alacritty, WezTerm,
#   Kitty, tmux, and Starship, atomically to prevent visual inconsistencies
#   during switching. (Neovim is NOT written here: src/neovim/ui.lua reads
#   current-theme.sh and watches it for changes.)
#   Based on Google Shell Style Guide: https://google.github.io/styleguide/shellguide.html
#
# USAGE:
#   switch-theme.sh [THEME|OPTION]      (--help lists the options)
#
#   switch-theme.sh         # Interactive picker; without a terminal or fzf, like auto
#   switch-theme.sh auto    # Light or dark default, from the OS appearance
#   switch-theme.sh day     # TokyoNight Day (light)
#   switch-theme.sh night   # TokyoNight Night (dark)
#   switch-theme.sh moon    # TokyoNight Moon (dark)
#   switch-theme.sh storm   # TokyoNight Storm (dark)
#
# THEMES:
#   light/day   - TokyoNight Day (light theme)
#   dark/storm  - TokyoNight Storm (default dark)
#   night       - TokyoNight Night (bluish dark)
#   moon        - TokyoNight Moon (darker variant)
#
# FEATURES:
#   - Atomic switching (all apps change together)
#   - macOS appearance detection
#   - tmux session preservation
#   - Crash-proof with proper locking
#   - Configuration generation in ~/.config/
#
# FILES MODIFIED:
#   ~/.config/alacritty/theme.toml     - Alacritty colors
#   ~/.config/wezterm/theme.lua        - WezTerm colors
#   ~/.config/kitty/theme.conf         - Kitty colors
#   ~/.config/tmux/theme.conf          - tmux status bar
#   ~/.config/starship.toml            - Starship prompt
#   ~/.config/theme/current-theme.sh   - Shell environment
#
# EXAMPLES:
#   switch-theme.sh auto         # Auto-detect based on macOS
#   switch-theme.sh light        # Force light theme
#   switch-theme.sh moon         # Use moon variant
#   theme day                    # Using shell alias
# ════════════════════════════════════════════════════════════════════════════════

set -euo pipefail
zmodload zsh/datetime zsh/system
zmodload -F zsh/files b:zf_mv

# Captured at file scope: inside a zsh function $0 is the FUNCTION name
# (FUNCTION_ARGZERO), so show_usage() would print "Usage: show_usage" otherwise.
readonly SCRIPT_NAME="$(basename "$0")"

# Only 1 turns these on. Other programs read DEBUG too, so it can have any value.
DEBUG=${DEBUG:-0}
VERBOSE=${VERBOSE:-0}

# Print message when verbose mode is enabled
# Used for user-friendly progress output (different from DEBUG which is for development)
verbose() {
  [[ "$VERBOSE" == 1 ]] && echo "  → $1"
  return 0
}
# Get the absolute directory of the script
# This needs to work in multiple contexts: direct execution, sourced, symlinked, etc.
# Shebang is #!/usr/bin/env zsh, so ${0:A:h} always works
SCRIPT_DIR="${0:A:h}"
[[ "$DEBUG" == 1 ]] && echo "DEBUG: SCRIPT_DIR=$SCRIPT_DIR" >&2

# JSON theme configuration file
THEMES_JSON="${SCRIPT_DIR}/../../config/themes.json"

# Every theme, mode and shortcut comes from that file
if ! command -v jq &>/dev/null; then
  echo "Error: jq is required to read the themes (brew install jq, or apt install jq)" >&2
  exit 1
fi
if [[ ! -f "$THEMES_JSON" ]]; then
  echo "Error: Theme configuration not found: $THEMES_JSON" >&2
  exit 1
fi

# Initialize THEME variable (will be set by args, picker, or auto-detect)
THEME=""

# Where the applications read their part of the theme, and where the switcher keeps its own
# files
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/theme"
STATE_FILE="$CONFIG_HOME/theme/current-theme.sh"
LOCK_FILE="$CACHE_DIR/theme-switch.lock"
LOG_FILE="$CACHE_DIR/theme-switch.log"
MAX_LOG_SIZE=1048576 # 1MB

# Pairs of a file in the directory of a theme and the file that it is copied to
THEME_FILES=(
  alacritty.toml "$CONFIG_HOME/alacritty/theme.toml"
  wezterm.lua "$CONFIG_HOME/wezterm/theme.lua"
  kitty.conf "$CONFIG_HOME/kitty/theme.conf"
  tmux.conf "$CONFIG_HOME/tmux/theme.conf"
  starship.toml "$CONFIG_HOME/starship.toml"
)

# Convert theme name (family_variant) to directory path (family/variant)
# Example: catppuccin_mocha -> catppuccin/mocha
get_theme_path() {
  local theme_name="$1"
  local family="${theme_name%%_*}"
  local variant="${theme_name#*_}"
  print -r -- "$SCRIPT_DIR/$family/$variant"
}

# Print the theme that the last switch has saved, if there is one. The file is not
# sourced, because a damaged one would end the script that has to replace it.
saved_theme() {
  local line theme=""
  if [[ -r "$STATE_FILE" ]]; then
    for line in "${(@f)$(<"$STATE_FILE")}"; do
      [[ "$line" == (export\ |)MACOS_THEME=* ]] && theme="${${line#*=}//[\"\']/}"
    done
  fi
  print -r -- "$theme"
}

# Return 1 when bat or delta is installed but has no syntax theme of the given name.
has_syntax_theme() {
  local program list
  local -a names
  for program in "bat --list-themes --color=never" "delta --list-syntax-themes"; do
    command -v "${program%% *}" &>/dev/null || continue
    list=$(${=program} 2>/dev/null </dev/null) || continue
    # delta puts the mode and a tab before a name, bat 0.25 puts " (default dark)" after one
    names=("${(@f)list}")
    names=("${(@)${(@)names#*$'\t'}% \(default*\)}")
    (( ${names[(Ie)$1]} )) || return 1
  done
}

# Get the bat syntax theme for a theme and its mode (light or dark).
# delta follows BAT_THEME too, so the names in themes.json have to be ones that
# both `bat --list-themes` and `delta --list-syntax-themes` print. Older versions
# lack some, and would warn on each run. They get the theme for the mode, which
# every version has.
get_bat_theme() {
  local theme_name="$1"
  local mode="$2"
  local bat_theme=""

  bat_theme=$(jq -r --arg family "${theme_name%%_*}" --arg variant "${theme_name#*_}" \
    '.families[$family].variants[$variant].bat_theme // empty' "$THEMES_JSON" 2>/dev/null) || true

  local fallback="OneHalfDark"
  [[ "$mode" != "light" ]] || fallback="OneHalfLight"
  if [[ -z "$bat_theme" ]] \
    || { [[ "$bat_theme" != "$fallback" ]] && ! has_syntax_theme "$bat_theme" }; then
    bat_theme="$fallback"
  fi
  echo "$bat_theme"
}

# Get fzf color scheme based on variant
get_fzf_color() {
  local variant="$1"
  [[ "$variant" == "light" ]] && echo "light" || echo "dark"
}

# Get the highlight style for zsh-autosuggestions: the text color blended into
# the background. The plugin's own default is palette color 8, which is close to
# invisible in many themes. Light themes need more of the text color.
get_suggestion_style() {
  local colors_file="$(get_theme_path "$1")/colors.sh"
  local mode="$2"
  if [[ ! -f "$colors_file" ]]; then
    echo "fg=8"
    return
  fi

  local FOREGROUND BACKGROUND
  source "$colors_file"
  local -i percent=65 i fg bg
  [[ "$mode" == "light" ]] && percent=80
  local color="" channel
  for i in 2 4 6; do
    fg=$((16#${FOREGROUND[i,i+1]}))
    bg=$((16#${BACKGROUND[i,i+1]}))
    printf -v channel '%02x' $(((fg * percent + bg * (100 - percent) + 50) / 100))
    color+="$channel"
  done
  echo "fg=#$color"
}

# Display usage information and available options
# Provides comprehensive help for theme selection
# Dynamically generates theme list from JSON configuration
show_usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [FAMILY VARIANT|THEME|OPTION]

Theme Switcher - Switch the themes of all terminal applications together

OPTIONS:
    (no args)           Interactive picker with live color preview
    -p, --pick          Force interactive picker
    auto, --auto        Auto-detect from macOS appearance (skip picker)
    -v, --verbose       Print each file written; goes before other options
    -h, --help, help    Show this help message
    -l, --list [FAMILY] List all themes, or variants in a family
    --local THEME       Change terminal + tmux for THIS session (no global config)
    --local --tmux THEME    Just tmux for this session
    --local --terminal THEME  Just terminal colors for this pane
    --local --shell THEME   Just shell exports
    -t, --terminal THEME  Alias for --local --terminal
    -s, --shell THEME   Alias for --local --shell
    --tmux THEME        Just tmux, but for all of its sessions (not saved)

QUICK DEFAULTS:
    light              Use default light theme ($LIGHT_THEME)
    dark               Use default dark theme ($DARK_THEME)

SYNTAX:
    Two-word:          $SCRIPT_NAME github dark
    Full name:         $SCRIPT_NAME github_dark
    Shortcut:          $SCRIPT_NAME storm

THEME FAMILIES:
$(generate_family_list)

SHORTCUTS:
$(generate_alias_list)

EXAMPLES:
    $SCRIPT_NAME dark              # Use default dark theme
    $SCRIPT_NAME catppuccin mocha  # Two-word syntax
    $SCRIPT_NAME github_dark       # Full name syntax
    $SCRIPT_NAME --list github     # List GitHub variants
    $SCRIPT_NAME --terminal storm  # Per-terminal theming

ENVIRONMENT VARIABLES:
    THEME_LIGHT         Default light theme used by 'theme light' and --auto
    THEME_DARK          Default dark theme used by 'theme dark' and --auto
    THEME_TTY           Send terminal colors here instead of the current
                        terminal (tests use /dev/null)
    DEBUG=1             Print extra diagnostic output
    VERBOSE=1           Print each file written during the switch

EOF
}

# Generate formatted list of theme families from JSON
generate_family_list() {
  jq -r '
    .families | to_entries[] |
    "    \(.key): \(.value.variants | keys | join(", "))"
  ' "$THEMES_JSON" 2>/dev/null | head -20
}

# Generate formatted list of aliases from JSON
generate_alias_list() {
  jq -r '
    .aliases | to_entries[] |
    select(.value != "defaults.light" and .value != "defaults.dark") |
    "    \(.key) -> \(.value)"
  ' "$THEMES_JSON" 2>/dev/null | head -15
}

# Enumerate all available theme variants
# Supports optional family filter: list_themes [family]
# Reads from JSON configuration for accurate listing
list_themes() {
  local filter="${1:-}"

  if [[ -n "$filter" ]]; then
    # List variants in a specific family
    local family_exists
    family_exists=$(jq -r --arg family "$filter" '.families[$family] // empty' "$THEMES_JSON")
    if [[ -z "$family_exists" ]]; then
      print -r -- "Error: Unknown family '$filter'" >&2
      echo "Use '$SCRIPT_NAME --list' to see all families" >&2
      return 1
    fi

    jq -r --arg family "$filter" '
      .families[$family] |
      "\(.name // $family) variants:",
      "",
      (.variants | to_entries[] | "  \($family)_\(.key) (\(.value.mode))")
    ' "$THEMES_JSON"
  else
    # List all families and variants
    echo "Available themes:"
    echo ""

    jq -r '
      .families | to_entries | sort_by(.key)[] |
      "  \(.value.name) (\(.key)):",
      (.value.variants | to_entries | sort_by(.key)[] | "    - \(.key) [\(.value.mode)]"),
      ""
    ' "$THEMES_JSON"

    echo "Shortcuts:"
    jq -r '.aliases | to_entries[] | "  \(.key) -> \(.value)"' "$THEMES_JSON"
  fi
  echo ""
  echo "Usage: $SCRIPT_NAME FAMILY VARIANT  or  $SCRIPT_NAME THEME_NAME"
}

# Interactive theme picker with live color preview
# Uses fzf for selection and OSC sequences for live terminal color preview
# Prints the selected theme. Returns 130 when the user cancels, 1 on an error.
interactive_picker() {
  if ! command -v fzf &>/dev/null; then
    echo "Error: fzf is required for interactive picker" >&2
    echo "Install with: brew install fzf" >&2
    return 1
  fi

  # Generate theme list with tab-separated columns: full_name, family, variant, mode
  local theme_list
  theme_list=$(jq -r '
    .families | to_entries | sort_by(.key)[] |
    .key as $family | .value.name as $name |
    .value.variants | to_entries | sort_by(.key)[] |
    "\($family)_\(.key)\t\($name)\t\(.key)\t\(.value.mode)"
  ' "$THEMES_JSON")

  # Preview script that shows color palette
  local preview_cmd
  preview_cmd='
    theme=$(echo {} | cut -f1)
    family=$(echo {} | cut -f2)
    variant=$(echo {} | cut -f3)
    mode=$(echo {} | cut -f4)

    # Parse theme name into family/variant path
    family_key=$(echo $theme | cut -d"_" -f1)
    variant_key=$(echo $theme | cut -d"_" -f2-)
    theme_path="'"$SCRIPT_DIR"'/${family_key}/${variant_key}"
    colors_file="$theme_path/colors.sh"

    echo -e "\033[1m$family - $variant\033[0m ($mode)"
    echo ""

    if [[ -f "$colors_file" ]]; then
      source "$colors_file" 2>/dev/null

      # Show color palette with Unicode blocks
      if [[ -n "${BACKGROUND:-}" ]] && [[ -n "${FOREGROUND:-}" ]]; then
        echo -e "Background: \033[48;2;$(printf "%d;%d;%d" 0x${BACKGROUND:1:2} 0x${BACKGROUND:3:2} 0x${BACKGROUND:5:2})m    \033[0m $BACKGROUND"
        echo -e "Foreground: \033[38;2;$(printf "%d;%d;%d" 0x${FOREGROUND:1:2} 0x${FOREGROUND:3:2} 0x${FOREGROUND:5:2})m████\033[0m $FOREGROUND"
        echo ""
        echo "Normal colors:"
        for i in 0 1 2 3 4 5 6 7; do
          eval "c=\${COLOR_$i:-}"
          if [[ -n "$c" ]]; then
            printf "\033[48;2;$(printf "%d;%d;%d" 0x${c:1:2} 0x${c:3:2} 0x${c:5:2})m  \033[0m"
          fi
        done
        echo ""
        echo "Bright colors:"
        for i in 8 9 10 11 12 13 14 15; do
          eval "c=\${COLOR_$i:-}"
          if [[ -n "$c" ]]; then
            printf "\033[48;2;$(printf "%d;%d;%d" 0x${c:1:2} 0x${c:3:2} 0x${c:5:2})m  \033[0m"
          fi
        done
        echo ""
      else
        echo "(Could not load colors)"
      fi
    else
      echo "(colors.sh not found)"
    fi
  '

  # The theme to go back to on cancel. One that was removed since it was saved is none.
  local current_theme="$(saved_theme)"
  [[ -f "$(get_theme_path "$current_theme")/colors.sh" ]] || current_theme=""

  # Live preview: apply colors to terminal AND tmux as user browses
  local execute_cmd
  execute_cmd='
    theme=$(echo {} | cut -f1)
    family_key=$(echo $theme | cut -d"_" -f1)
    variant_key=$(echo $theme | cut -d"_" -f2-)
    theme_dir="'"$SCRIPT_DIR"'/${family_key}/${variant_key}"
    colors_file="$theme_dir/colors.sh"
    tmux_file="$theme_dir/tmux.conf"

    if [[ -f "$colors_file" ]]; then
      source "$colors_file" 2>/dev/null || exit 0

      # Apply colors via OSC sequences (with error handling)
      [[ -z "${FOREGROUND:-}" ]] && exit 0
      [[ -z "${BACKGROUND:-}" ]] && exit 0

      hex_to_rgb() {
        local hex="${1#\#}"
        echo "rgb:${hex:0:2}/${hex:2:2}/${hex:4:2}"
      }

      # Set foreground, background, cursor.
      # Must write to /dev/tty: fzf runs execute-silent children with a piped
      # stdout, so bare printf OSC sequences never reach the terminal.
      printf "\033]10;$(hex_to_rgb "$FOREGROUND")\007" > /dev/tty
      printf "\033]11;$(hex_to_rgb "$BACKGROUND")\007" > /dev/tty
      printf "\033]12;$(hex_to_rgb "$FOREGROUND")\007" > /dev/tty

      # Set palette colors
      for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        eval "c=\${COLOR_$i:-}"
        if [[ -n "$c" ]]; then
          printf "\033]4;$i;$(hex_to_rgb "$c")\007" > /dev/tty
        fi
      done
    fi
  '
  # Also apply tmux theme for live preview using source-file (more reliable). It is for the
  # whole server, and only the tmux.conf of another theme undoes it.
  [[ -z "$current_theme" ]] || execute_cmd+='
    if [[ -n "${TMUX:-}" ]] && [[ -f "$tmux_file" ]]; then
      tmux source-file "$tmux_file" 2>/dev/null || true
      tmux refresh-client -S 2>/dev/null || true
    fi
  '

  # Run fzf with preview and live color application
  local selected tty_target="${THEME_TTY:-/dev/tty}"
  local -i fzf_status=0
  selected=$(echo "$theme_list" | fzf \
    --ansi \
    --height=80% \
    --layout=reverse \
    --border=rounded \
    --prompt="Theme: " \
    --header=$'  FAMILY\tVARIANT\tMODE\n  ↑↓ navigate • enter select • esc cancel' \
    --preview="$preview_cmd" \
    --preview-window=right:40%:wrap \
    --bind="focus:execute-silent($execute_cmd)" \
    --delimiter=$'\t' \
    --with-nth=2,3,4 \
    --tabstop=22 \
  ) || fzf_status=$?

  clear_pane_colors "$tty_target"

  # Without a selection, restore original colors and tmux
  if [[ -z "$selected" ]]; then
    if [[ -n "$current_theme" ]]; then
      local tmux_file="$(get_theme_path "$current_theme")/tmux.conf"

      # Inside tmux the preview only colored this pane, not the terminal, and
      # clear_pane_colors has already undone that.
      [[ -n "${TMUX:-}" ]] || send_colors "$current_theme" "$tty_target" || true

      # Restore tmux theme using source-file (more reliable)
      if [[ -n "${TMUX:-}" ]] && [[ -f "$tmux_file" ]]; then
        tmux source-file "$tmux_file" 2>/dev/null || true
        tmux refresh-client -S 2>/dev/null || true
      fi
    else
      # The terminal had the colors of its own configuration
      reset_colors "$tty_target"
    fi
    # Escape and Ctrl-C end fzf with 130, Enter with no match with 1.
    if (( fzf_status > 1 && fzf_status != 130 )); then
      echo "Error: fzf failed with status $fzf_status" >&2
      return 1
    fi
    echo "Cancelled${current_theme:+ - restored previous theme}" >&2
    return 130
  fi

  # Extract and return the selected theme name (first field)
  local theme_name
  theme_name=$(echo "$selected" | cut -f1)
  echo "$theme_name"
}

# Set THEME with the picker. Ends the script when nothing was picked, which is
# no error if the user cancelled.
pick_theme() {
  local -i picker_status=0
  THEME=$(interactive_picker) || picker_status=$?
  case $picker_status in
    0) ;;
    130) exit 0 ;;
    *) exit 1 ;;
  esac
}

# Print the default theme for the appearance of the desktop. macOS has the key
# AppleInterfaceStyle only in dark mode. GNOME has color-scheme, which is
# 'prefer-dark' in dark mode. Without either, as on a server, there is nothing
# to go by, and dark suits most terminals.
detect_os_theme() {
  local appearance
  if [[ "$(uname)" == Darwin ]]; then
    appearance=$(defaults read -g AppleInterfaceStyle 2>/dev/null) || appearance=light
  else
    appearance=$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null) \
      || appearance=dark
  fi

  if [[ "${appearance:l}" == *dark* ]]; then
    echo "$DARK_THEME"
  else
    echo "$LIGHT_THEME"
  fi
}

# Print shell export commands for local theming
# Used with: source <(switch-theme.sh --shell THEME)
print_shell_exports() {
  # Note: STARSHIP_CONFIG is intentionally *not* exported. Pointing it at the
  # dotfiles source path means Starship breaks if the repo moves; the rendered
  # copy at ~/.config/starship.toml (written by install_files) is what
  # Starship picks up via its default lookup.
  local bat_theme=$(get_bat_theme "$THEME" "$VARIANT")
  local fzf_color=$(get_fzf_color "$VARIANT")
  local suggestion_style=$(get_suggestion_style "$THEME" "$VARIANT")
  cat <<EOF
export MACOS_THEME="$THEME"
export MACOS_VARIANT="$VARIANT"
export BAT_THEME="$bat_theme"
export FZF_COLOR="$fzf_color"
export ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="$suggestion_style"
EOF
}

# Drop the colors this tmux pane has set for itself.
# Plain OSC sequences inside tmux (the picker's preview, other programs) are
# kept by tmux as overrides of that pane. A theme switch changes the terminal
# around tmux, so it would not show in a pane that still has them.
clear_pane_colors() {
  [[ -n "${TMUX:-}" ]] || return 0
  reset_colors "$1"
}

# Give a terminal, or a tmux pane, its configured colors back: the palette, the foreground,
# the background and the cursor.
# Usage: reset_colors <terminal>
reset_colors() {
  { printf '\033]104\007\033]110\007\033]111\007\033]112\007' > "$1"; } 2>/dev/null || true
}

# Set REPLY to the terminal to color: stdout if that is one, or else the terminal that
# controls this process. Returns 1 when there is none.
find_terminal() {
  if [[ -n "${THEME_TTY:-}" ]]; then
    REPLY="$THEME_TTY"
  elif [[ -t 1 ]]; then
    REPLY=/dev/stdout
  elif { echo -n "" > /dev/tty; } 2>/dev/null; then
    REPLY=/dev/tty
  else
    return 1
  fi
}

# Write the colors of a theme to a terminal, as OSC sequences.
# Usage: send_colors <theme> <terminal>
send_colors() {
  local colors_file="$(get_theme_path "$1")/colors.sh"
  if [[ ! -f "$colors_file" ]]; then
    echo "Error: Colors file not found: $colors_file" >&2
    return 1
  fi

  local FOREGROUND="" BACKGROUND="" CURSOR="" COLOR_{0..15}
  source "$colors_file"

  # OSC 10 is the foreground, 11 the background, 12 the cursor and 4 the palette
  local -a colors=(10 "$FOREGROUND" 11 "$BACKGROUND" 12 "${CURSOR:-$FOREGROUND}")
  local i name code color sequences="" escape=$'\e' end=$'\a'
  for i in {0..15}; do
    name="COLOR_$i"
    colors+=("4;$i" "${(P)name}")
  done
  for code color in "${colors[@]}"; do
    [[ -n "$color" ]] || continue
    sequences+="$escape]$code;rgb:${color[2,3]}/${color[4,5]}/${color[6,7]}$end"
  done

  # tmux passes a sequence on to the terminal around it when it is wrapped like
  # this, with every escape character doubled.
  if [[ -n "${TMUX:-}" ]]; then
    sequences="${escape}Ptmux;${sequences//$escape/$escape$escape}$escape\\"
  fi
  { print -rn -- "$sequences" > "$2"; } 2>/dev/null
}

# Change the colors of the terminal that this runs in, and of no other
set_terminal_colors() {
  if ! find_terminal; then
    echo "Error: No TTY available for OSC sequences" >&2
    return 1
  fi
  clear_pane_colors "$REPLY"
  send_colors "$THEME" "$REPLY"
}

# Process --verbose flag before main argument handling
if [[ "${1:-}" == "-v" || "${1:-}" == "--verbose" ]]; then
  VERBOSE=1
  shift
fi

# Default themes (from the environment or JSON config)
LIGHT_THEME="${THEME_LIGHT:-$(jq -r '.defaults.light // "tokyonight_day"' "$THEMES_JSON")}"
DARK_THEME="${THEME_DARK:-$(jq -r '.defaults.dark // "tokyonight_storm"' "$THEMES_JSON")}"

# -s and -t are short for two of the --local forms
case "${1:-}" in
  -s | --shell) set -- --local --shell "${@[2,-1]}" ;;
  -t | --terminal) set -- --local --terminal "${@[2,-1]}" ;;
esac

# End the script if there is an option among arguments that can only be the name of a
# theme. Ignoring it would switch the theme for someone who asked for something else.
reject_options() {
  local argument
  for argument in "$@"; do
    [[ "$argument" == -* ]] || continue
    print -r -- "Error: Unknown or misplaced option: $argument" >&2
    echo "Use '$SCRIPT_NAME --help' to see the options" >&2
    exit 2
  done
}

# Check for help, list, pick, or auto options
case "${1:-}" in
  -h | --help | help)
    show_usage
    exit 0
    ;;
  -l | --list)
    # Support: --list or --list <family>
    reject_options "${@[2,-1]}"
    list_themes "${2:-}"
    exit 0
    ;;
  -p | --pick)
    # Force interactive picker
    reject_options "${@[2,-1]}"
    pick_theme
    shift
    ;;
  auto | --auto)
    reject_options "${@[2,-1]}"
    THEME=$(detect_os_theme)
    echo "Auto-detected theme: $THEME"
    shift
    ;;
  --local | --tmux) ;; # At the end of this file
  *) reject_options "$@" ;;
esac

# Configuration - support two-argument syntax: theme <family> <variant>
# First argument will be set later after flag handling
# This variable tracks potential second argument for two-word syntax
THEME_ARG2=""

# Check if this looks like two-argument syntax (both args non-flags)
# e.g., "theme github dark" but NOT "theme --local storm"
if [[ -n "${1:-}" ]] && [[ "${1:-}" != -* ]] && \
   [[ -n "${2:-}" ]] && [[ "${2:-}" != -* ]]; then
  # Both arguments are non-flags, likely two-argument theme syntax
  THEME_ARG2="${2}"
fi

# Set theme from first argument (unless already set by --pick or --auto)
[[ -z "${THEME:-}" ]] && THEME="${1:-}"

# Interactive picker or auto-detect when no theme specified
if [[ -z "$THEME" ]]; then
  # If running interactively with a TTY, use interactive picker
  if [[ -t 0 ]] && [[ -t 1 ]] && command -v fzf &>/dev/null; then
    pick_theme
  else
    # Non-interactive: auto-detect from OS appearance (macOS + GNOME).
    THEME=$(detect_os_theme)
    echo "Auto-detected theme: $THEME"
  fi
fi

# Add a line to the log
log() {
  local now
  strftime -s now '%Y-%m-%d %H:%M:%S' "$EPOCHSECONDS"
  print -r -- "[$now] [${2:-INFO}] $1" >>"$LOG_FILE"
}

# Keep the log from growing forever
rotate_log() {
  local -a large=("$LOG_FILE"(N.L+$MAX_LOG_SIZE))
  (( ${#large} == 0 )) || mv -f "$LOG_FILE" "$LOG_FILE.old"
}

# Let only one switch at a time change the files. The system releases the lock when this
# process ends, however that happens, so the file says nothing and stays where it is.
acquire_lock() {
  local -i tries=0
  : >>"$LOCK_FILE"
  # zsh 5.8 knows no interval for retries below a second
  until zsystem flock -t 0 "$LOCK_FILE" 2>/dev/null; do
    if (( ++tries > 100 )); then
      echo "Error: Another theme switch is in progress and does not end" >&2
      exit 1
    fi
    sleep 0.1
  done
}

# Print what an alias in themes.json stands for, or nothing
get_alias_target() {
  jq -r --arg name "$1" '.aliases[$name] // empty' "$THEMES_JSON" 2>/dev/null
}

# Map user input to canonical theme names
# Supports: two-argument syntax (github dark), full names (github_dark), aliases (storm)
# Reads from JSON configuration for alias resolution and mode detection
determine_theme() {
  local arg1="${THEME:-}"
  local arg2="${THEME_ARG2:-}"

  # Two-argument syntax: theme <family> <variant>
  if [[ -n "$arg2" ]]; then
    THEME="${arg1}_${arg2}"
    [[ "$DEBUG" == 1 ]] && echo "DEBUG: Two-arg syntax -> $THEME" >&2
  fi

  # Check aliases first
  local alias_target
  alias_target=$(get_alias_target "$THEME")

  # LIGHT_THEME and DARK_THEME already honor THEME_LIGHT and THEME_DARK, and
  # those may name an alias themselves.
  case "$alias_target" in
    defaults.light) THEME="$LIGHT_THEME" ;;
    defaults.dark) THEME="$DARK_THEME" ;;
  esac
  [[ "$alias_target" == defaults.* ]] && alias_target=$(get_alias_target "$THEME")

  if [[ -n "$alias_target" ]]; then
    THEME="$alias_target"
    [[ "$DEBUG" == 1 ]] && echo "DEBUG: Resolved alias -> $THEME" >&2
  fi

  # Get mode (light/dark) from JSON. It stays empty for a theme that is not there, and one
  # without a mode is dark, as it is for generate-theme.sh and Neovim.
  VARIANT=$(jq -r --arg family "${THEME%%_*}" --arg variant "${THEME#*_}" \
    '.families[$family].variants[$variant] // empty | .mode // "dark"' "$THEMES_JSON" \
    2>/dev/null)
}

# Take the theme of an option from its arguments: one name, or a family and a
# variant. Sets THEME and VARIANT, or ends the script.
# Usage: read_theme_argument <option> [arguments...]
read_theme_argument() {
  local option="$1"
  shift
  if [[ -z "${1:-}" ]]; then
    echo "Error: $option requires a theme name" >&2
    echo "Usage: $SCRIPT_NAME $option THEME" >&2
    exit 1
  fi
  reject_options "$@"
  THEME="$1"
  THEME_ARG2="${2:-}"
  determine_theme
  validate_theme
}

# Write every file of the theme next to the one that it will replace, and add that one to
# PREPARED. Returns 1 when one cannot be written; those in use are as they were.
prepare_files() {
  local theme_dir="$(get_theme_path "$THEME")" name dest
  for name dest in "${THEME_FILES[@]}"; do
    PREPARED+=("$dest")
    cp "$theme_dir/$name" "$dest.tmp" || {
      log "Cannot copy $theme_dir/$name to $dest.tmp" "ERROR"
      return 1
    }
  done

  # The last one, because Neovim and zsh take it as the sign that a switch is done
  PREPARED+=("$STATE_FILE")
  { echo "# Current theme configuration" && print_shell_exports; } >|"$STATE_FILE.tmp" \
    || return 1
  chmod 644 "${PREPARED[@]/%/.tmp}"
}

# Put the prepared files in place. No program sees half a file, because each is renamed,
# and with a builtin instead of mv the applications change within a millisecond.
install_files() {
  local dest
  for dest in "${PREPARED[@]}"; do
    zf_mv -f "$dest.tmp" "$dest" || return 1
    verbose "$dest"
  done
}

# Tell the terminals about their new files. tmux has a function of its own.
reload_terminals() {
  # Alacritty and WezTerm watch these files. A watcher can miss that a file was replaced,
  # but not that it was written to.
  local -a watched=("$CONFIG_HOME"/alacritty/theme.toml(N) "$CONFIG_HOME"/wezterm/wezterm.lua(N))
  (( ${#watched} == 0 )) || touch "${watched[@]}" || true

  # WezTerm keeps the old colors in the focused window when it loads its file again
  # (https://github.com/wezterm/wezterm/issues/5451), so this one gets them directly.
  if set_terminal_colors 2>/dev/null; then
    log "Applied OSC colors to current pane"
  fi

  # kitty appends "-<pid>" to the listen_on socket path, so there is one for each
  # instance: /tmp/kitty-<pid>. Plain /tmp/kitty does not exist.
  if pgrep -x "kitty" >/dev/null; then
    local kitty_sock
    for kitty_sock in /tmp/kitty-*(N=); do
      kitty @ --to "unix:$kitty_sock" load-config 2>/dev/null || true
    done
  fi
}

# Reload tmux configuration for ALL sessions
reload_tmux() {
  if ! command -v tmux &>/dev/null; then
    return 0
  fi

  # Check if tmux server is running
  if ! tmux info &>/dev/null; then
    log "No tmux server running"
    [[ "$DEBUG" == 1 ]] && echo "DEBUG: No tmux server found" >&2
    return 0
  fi

  [[ "$DEBUG" == 1 ]] && echo "DEBUG: Reloading tmux configuration" >&2

  # Source theme.conf directly (tmux.conf already sources it, but if-shell is async)
  if [[ -f "$CONFIG_HOME/tmux/theme.conf" ]]; then
    tmux source-file "$CONFIG_HOME/tmux/theme.conf" 2>/dev/null || true
    log "Sourced theme.conf"
  fi

  # Refresh all clients. `-S` redraws only the status line; without it
  # tmux repaints window/pane borders too, which is what theme changes
  # actually need (border + pane background colors come from theme.conf).
  tmux refresh-client 2>/dev/null || true
  log "Refreshed tmux clients"
}

# Print up to five themes and shortcuts whose name contains what the user typed
suggest_themes() {
  local suggestions
  suggestions=$(jq -r --arg input "$1" '
    ($input | ascii_downcase) as $input |
    [
      (.families | to_entries[] | .key as $family | .value.variants | keys[] |
        "\($family)_\(.)" | select(contains($input))),
      (.aliases | keys[] as $alias | select($alias | contains($input)) |
        "\($alias) -> \(.[$alias])")
    ] |
    .[:5][] | "  \(.)"' "$THEMES_JSON" 2>/dev/null) || true

  if [[ -n "$suggestions" ]]; then
    print -r -- "Did you mean:"$'\n'"$suggestions" >&2
  fi
}

# End the script if the theme does not exist. A directory alone does not make one: that of
# a family is there for "tokyonight_", too.
validate_theme() {
  local theme_dir="$(get_theme_path "$THEME")"

  [[ "$DEBUG" == 1 ]] && echo "DEBUG: Validating theme '$THEME'" >&2
  [[ "$DEBUG" == 1 ]] && echo "DEBUG: Checking directory: $theme_dir" >&2

  if [[ -z "$VARIANT" || ! -d "$theme_dir" ]]; then
    print -r -- "Error: Theme '$THEME' not found" >&2
    suggest_themes "$THEME"
    echo "Use '$SCRIPT_NAME --list' to see available themes" >&2
    exit 1
  fi
}

# Main execution
main() {
  local -a PREPARED
  determine_theme
  validate_theme

  mkdir -p "$CACHE_DIR" "$CONFIG_HOME"/{theme,alacritty,wezterm,kitty,tmux}
  chmod 700 "$CACHE_DIR"
  acquire_lock
  rotate_log
  log "Switching to theme: $THEME ($VARIANT)"
  if [[ "$(saved_theme)" == "$THEME" ]]; then
    echo "Already using theme: $THEME (reapplying to ensure consistency)"
  fi

  if ! prepare_files; then
    rm -f "${PREPARED[@]/%/.tmp}"
    log "Theme switch failed, nothing was changed" "ERROR"
    echo "❌ Theme switch failed, nothing was changed" >&2
    exit 1
  fi
  if ! install_files; then
    rm -f "${PREPARED[@]/%/.tmp}"
    log "Theme switch failed halfway" "ERROR"
    echo "❌ Theme switch failed halfway: some applications have the new theme already" >&2
    exit 1
  fi
  log "Updated the files of all applications"
  reload_terminals
  reload_tmux

  log "Theme switch completed successfully"
  echo "✅ Theme switched to $THEME ($VARIANT mode)"
}

# Handle --local flag for per-session theming (no global config changes)
# Changes terminal colors + tmux for THIS session only
if [[ "${1:-}" == "--local" ]]; then
  shift

  # Check for sub-flags: --local --tmux, --local --terminal, --local --shell
  _local_component=""
  if [[ "${1:-}" == "--tmux" || "${1:-}" == "--terminal" || "${1:-}" == "--shell" ]]; then
    _local_component="${1#--}"
    shift
  fi

  read_theme_argument "--local${_local_component:+ --$_local_component}" "$@"

  # Helper: apply tmux theme to current session only (not global)
  _apply_tmux_session_theme() {
    local theme_file="$(get_theme_path "$THEME")/tmux.conf"
    if [[ ! -f "$theme_file" ]]; then
      echo "Error: tmux.conf not found for theme $THEME" >&2
      return 1
    fi
    # Without -g the settings are for this session only. The path in @dotfiles, set with -goq,
    # is not part of the look: a value for this session would hide the one of tmux.conf.
    local tmp_file
    tmp_file=$(mktemp)
    {
      sed -e 's/^set -g /set /' -e 's/^setw -g /setw /' -e 's/^setw -gq /setw -q /' \
          -e '/^#/d' -e '/^$/d' "$theme_file" > "$tmp_file"
      tmux source-file "$tmp_file" 2>/dev/null || true
      tmux refresh-client -S 2>/dev/null || true
    } always {
      rm -f "$tmp_file"
    }
  }

  case "$_local_component" in
    tmux)
      # Just tmux for this session
      _apply_tmux_session_theme
      ;;
    terminal)
      # Just terminal colors
      set_terminal_colors
      ;;
    shell)
      # Just shell exports
      print_shell_exports
      ;;
    *)
      # Everything: terminal + tmux (session-local)
      set_terminal_colors
      if [[ -n "${TMUX:-}" ]]; then
        _apply_tmux_session_theme
      fi
      ;;
  esac
  exit 0
fi

# Handle --tmux flag (reload tmux theme only, for all sessions of the server)
if [[ "${1:-}" == "--tmux" ]]; then
  read_theme_argument "$@"
  if [[ -f "$(get_theme_path "$THEME")/tmux.conf" ]]; then
    tmux source-file "$(get_theme_path "$THEME")/tmux.conf" || {
      echo "Error: Failed to reload tmux theme" >&2
      exit 1
    }
    tmux refresh-client -S 2>/dev/null || true
    echo "Reloaded tmux theme: $THEME"
  else
    echo "Error: tmux.conf not found for theme $THEME" >&2
    exit 1
  fi
  exit 0
fi

main
