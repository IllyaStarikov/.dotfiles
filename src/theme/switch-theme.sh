#!/usr/bin/env zsh
# ════════════════════════════════════════════════════════════════════════════════
# switch-theme.sh - Dynamic theme switcher for terminal applications
# ════════════════════════════════════════════════════════════════════════════════
#
# DESCRIPTION:
#   Synchronizes terminal application themes with macOS appearance settings.
#   Changes Alacritty, WezTerm, Kitty, tmux, and Starship themes atomically to
#   prevent visual inconsistencies during switching. (Neovim is NOT written
#   here: it picks the theme up via the MACOS_THEME export in
#   current-theme.sh.)
#   Based on Google Shell Style Guide: https://google.github.io/styleguide/shellguide.html
#
# USAGE:
#   switch-theme.sh [THEME|auto]
#
#   switch-theme.sh         # Auto-detect from macOS appearance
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
#   ~/.config/starship/theme.toml      - Starship prompt
#   ~/.config/theme/current-theme.sh - Shell environment
#
# EXAMPLES:
#   switch-theme.sh              # Auto-detect based on macOS
#   switch-theme.sh light        # Force light theme
#   switch-theme.sh moon         # Use moon variant
#   theme day                    # Using shell alias
# ════════════════════════════════════════════════════════════════════════════════

set -euo pipefail

# Captured at file scope: inside a zsh function $0 is the FUNCTION name
# (FUNCTION_ARGZERO), so show_usage() would print "Usage: show_usage" otherwise.
readonly SCRIPT_NAME="$(basename "$0")"

# Get the absolute directory of the script
# This needs to work in multiple contexts: direct execution, sourced, symlinked, etc.
DEBUG=${DEBUG:-0}
VERBOSE=${VERBOSE:-0}

# Print message when verbose mode is enabled
# Used for user-friendly progress output (different from DEBUG which is for development)
verbose() {
  [[ $VERBOSE -eq 1 ]] && echo "  → $1"
  return 0
}
# Shebang is #!/usr/bin/env zsh, so ${0:A:h} always works
SCRIPT_DIR="${0:A:h}"
[[ $DEBUG -eq 1 ]] && echo "DEBUG: SCRIPT_DIR=$SCRIPT_DIR" >&2

# JSON theme configuration file
THEMES_JSON="${SCRIPT_DIR}/../../config/themes.json"
THEMES_CACHE=""

# Initialize THEME variable (will be set by args, picker, or auto-detect)
THEME=""

# Load and cache theme configuration JSON
# Returns cached value if already loaded, otherwise reads from file
get_themes_json() {
  if [[ -z "$THEMES_CACHE" ]]; then
    if [[ -f "$THEMES_JSON" ]]; then
      THEMES_CACHE=$(cat "$THEMES_JSON")
    fi
  fi
  echo "$THEMES_CACHE"
}

# Check if jq is available for JSON parsing
has_jq() {
  command -v jq &>/dev/null
}

# Convert theme name (family_variant) to directory path (family/variant)
# Example: catppuccin_mocha -> catppuccin/mocha
get_theme_path() {
  local theme_name="$1"
  local family="${theme_name%%_*}"
  local variant="${theme_name#*_}"
  echo "$SCRIPT_DIR/$family/$variant"
}

# Get the bat syntax theme for a theme and its mode (light or dark).
# delta follows BAT_THEME too, so the names in themes.json have to be ones that
# both `bat --list-themes` and `delta --list-syntax-themes` print.
get_bat_theme() {
  local theme_name="$1"
  local mode="$2"
  local bat_theme=""

  if has_jq && [[ -f "$THEMES_JSON" ]]; then
    bat_theme=$(jq -r --arg family "${theme_name%%_*}" --arg variant "${theme_name#*_}" \
      '.families[$family].variants[$variant].bat_theme // empty' "$THEMES_JSON" 2>/dev/null) || true
  fi

  if [[ -z "$bat_theme" ]]; then
    [[ "$mode" == "light" ]] && bat_theme="OneHalfLight" || bat_theme="OneHalfDark"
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
  local default_light default_dark
  if has_jq && [[ -f "$THEMES_JSON" ]]; then
    default_light=$(jq -r '.defaults.light' "$THEMES_JSON" 2>/dev/null || echo "tokyonight_day")
    default_dark=$(jq -r '.defaults.dark' "$THEMES_JSON" 2>/dev/null || echo "tokyonight_storm")
  else
    default_light="tokyonight_day"
    default_dark="tokyonight_storm"
  fi

  cat <<EOF
Usage: $SCRIPT_NAME [FAMILY VARIANT|THEME|OPTION]

Theme Switcher - Synchronize terminal themes with macOS appearance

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
    --tmux THEME        Alias for --local --tmux

QUICK DEFAULTS:
    light              Use default light theme ($default_light)
    dark               Use default dark theme ($default_dark)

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
  if has_jq && [[ -f "$THEMES_JSON" ]]; then
    jq -r '
      .families | to_entries[] |
      "    \(.key): \(.value.variants | keys | join(", "))"
    ' "$THEMES_JSON" 2>/dev/null | head -20
  else
    echo "    tokyonight: day, night, moon, storm"
  fi
}

# Generate formatted list of aliases from JSON
generate_alias_list() {
  if has_jq && [[ -f "$THEMES_JSON" ]]; then
    jq -r '
      .aliases | to_entries[] |
      select(.value != "defaults.light" and .value != "defaults.dark") |
      "    \(.key) -> \(.value)"
    ' "$THEMES_JSON" 2>/dev/null | head -15
  else
    echo "    day -> tokyonight_day"
    echo "    night -> tokyonight_night"
    echo "    moon -> tokyonight_moon"
    echo "    storm -> tokyonight_storm"
  fi
}

# Enumerate all available theme variants
# Supports optional family filter: list_themes [family]
# Reads from JSON configuration for accurate listing
list_themes() {
  local filter="${1:-}"

  if has_jq && [[ -f "$THEMES_JSON" ]]; then
    if [[ -n "$filter" ]]; then
      # List variants in a specific family
      local family_exists
      family_exists=$(jq -r ".families.\"$filter\" // empty" "$THEMES_JSON")
      if [[ -z "$family_exists" ]]; then
        echo "Error: Unknown family '$filter'" >&2
        echo "Use '$SCRIPT_NAME --list' to see all families" >&2
        return 1
      fi

      local family_name
      family_name=$(jq -r ".families.\"$filter\".name // \"$filter\"" "$THEMES_JSON")
      echo "$family_name variants:"
      echo ""
      jq -r "
        .families.\"$filter\".variants | to_entries[] |
        \"  ${filter}_\(.key) (\(.value.mode))\"
      " "$THEMES_JSON"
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
  else
    # Fallback: scan theme directories
    echo "Available themes:"
    echo ""

    local theme_dirs
    setopt localoptions nullglob
    theme_dirs=(${SCRIPT_DIR}/*_*(N-/))
    for theme_path in $theme_dirs; do
      local theme_name=$(basename "$theme_path")
      local variant="dark"
      [[ "$theme_name" =~ (day|light|latte) ]] && variant="light"
      echo "  $theme_name ($variant)"
    done
  fi
  echo ""
  echo "Usage: $SCRIPT_NAME FAMILY VARIANT  or  $SCRIPT_NAME THEME_NAME"
}

# Interactive theme picker with live color preview
# Uses fzf for selection and OSC sequences for live terminal color preview
interactive_picker() {
  if ! command -v fzf &>/dev/null; then
    echo "Error: fzf is required for interactive picker" >&2
    echo "Install with: brew install fzf" >&2
    return 1
  fi

  if ! has_jq || [[ ! -f "$THEMES_JSON" ]]; then
    echo "Error: themes.json required for interactive picker" >&2
    return 1
  fi

  # Setup cache directory for restore script
  local cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/theme"
  local config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/theme"
  mkdir -p "$cache_dir"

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

    # Also apply tmux theme for live preview using source-file (more reliable)
    if [[ -n "${TMUX:-}" ]] && [[ -f "$tmux_file" ]]; then
      tmux source-file "$tmux_file" 2>/dev/null || true
      tmux refresh-client -S 2>/dev/null || true
    fi
  '

  # Store current theme for restore on cancel
  local current_theme=""
  if [[ -f "$config_dir/current-theme.sh" ]]; then
    # The saved file writes `export MACOS_THEME="..."`, so the grep must
    # accept the export prefix or cancel-restore silently never fires.
    current_theme=$(grep -E "^(export )?MACOS_THEME=" "$config_dir/current-theme.sh" 2>/dev/null | cut -d= -f2 | tr -d '"'"'")
  fi

  # Run fzf with preview and live color application
  local selected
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
  )

  clear_pane_colors /dev/tty

  # If cancelled (empty selection), restore original colors and tmux
  if [[ -z "$selected" ]]; then
    if [[ -n "$current_theme" ]]; then
      local family_key="${current_theme%%_*}"
      local variant_key="${current_theme#*_}"
      local theme_dir="$SCRIPT_DIR/$family_key/$variant_key"
      local colors_file="$theme_dir/colors.sh"
      local tmux_file="$theme_dir/tmux.conf"

      # Inside tmux the preview only colored this pane, not the terminal, and
      # clear_pane_colors has already undone that.
      if [[ -z "${TMUX:-}" && -f "$colors_file" ]]; then
        source "$colors_file"

        # Helper to convert hex to OSC rgb format
        _hex_to_rgb() {
          local hex="${1#\#}"
          echo "rgb:${hex:0:2}/${hex:2:2}/${hex:4:2}"
        }

        # Restore terminal colors - must write to /dev/tty to reach terminal
        {
          printf "\033]10;$(_hex_to_rgb "$FOREGROUND")\007"
          printf "\033]11;$(_hex_to_rgb "$BACKGROUND")\007"
          printf "\033]12;$(_hex_to_rgb "${CURSOR:-$FOREGROUND}")\007"
          for i in {0..15}; do
            eval "c=\${COLOR_$i:-}"
            if [[ -n "$c" ]]; then
              printf "\033]4;$i;$(_hex_to_rgb "$c")\007"
            fi
          done
        } > /dev/tty 2>/dev/null || true
      fi

      # Restore tmux theme using source-file (more reliable)
      if [[ -n "${TMUX:-}" ]] && [[ -f "$tmux_file" ]]; then
        tmux source-file "$tmux_file" 2>/dev/null || true
        tmux refresh-client -S 2>/dev/null || true
      fi
    fi
    echo "Cancelled - restored previous theme"
    return 1
  fi

  # Extract and return the selected theme name (first field)
  local theme_name
  theme_name=$(echo "$selected" | cut -f1)
  echo "$theme_name"
}

# Print shell export commands for local theming
# Used with: source <(switch-theme.sh --shell THEME)
print_shell_exports() {
  # Note: STARSHIP_CONFIG is intentionally *not* exported. Pointing it at the
  # dotfiles source path means Starship breaks if the repo moves; the rendered
  # copy at ~/.config/starship.toml (written by update_app_themes) is what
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
  local tty_target="$1"
  [[ -n "${TMUX:-}" ]] || return 0
  # Reset the palette, foreground, background and cursor
  { printf '\033]104\007\033]110\007\033]111\007\033]112\007' > "$tty_target"; } \
    2>/dev/null || true
}

# Send OSC escape sequences to change THIS terminal's colors
# Only affects the current terminal instance, not all terminals
# Handles tmux passthrough automatically when inside tmux
set_terminal_colors() {
  local colors_file="$(get_theme_path "$THEME")/colors.sh"

  if [[ ! -f "$colors_file" ]]; then
    echo "Error: Colors file not found: $colors_file" >&2
    return 1
  fi

  # Determine output target: prefer stdout if it's a TTY, else try /dev/tty
  local tty_target=""
  if [[ -n "${THEME_TTY:-}" ]]; then
    tty_target="$THEME_TTY"
  elif [[ -t 1 ]]; then
    tty_target="/dev/stdout"
  elif { echo -n "" > /dev/tty; } 2>/dev/null; then
    tty_target="/dev/tty"
  else
    echo "Error: No TTY available for OSC sequences" >&2
    return 1
  fi

  # Source the colors
  source "$colors_file"

  # Helper: convert #RRGGBB to rgb:RR/GG/BB format for OSC sequences
  _hex_to_osc_rgb() {
    local hex="${1#\#}"
    local r="${hex:0:2}" g="${hex:2:2}" b="${hex:4:2}"
    echo "rgb:$r/$g/$b"
  }

  # Helper: send OSC sequence with tmux passthrough if needed
  # Uses doubled escapes for tmux passthrough as per WezTerm/terminal docs
  _osc() {
    local code="$1" value="$2"
    if [[ -n "${TMUX:-}" ]]; then
      # tmux passthrough: \033P tmux; \033\033]code;value\007 \033\\
      # All inner escapes must be doubled for tmux to pass through correctly
      printf '\033Ptmux;\033\033]%s;%s\007\033\\' "$code" "$value" > "$tty_target"
    else
      printf '\033]%s;%s\007' "$code" "$value" > "$tty_target"
    fi
  }

  clear_pane_colors "$tty_target"

  # OSC 10: Set foreground color
  _osc "10" "$(_hex_to_osc_rgb "$FOREGROUND")"

  # OSC 11: Set background color
  _osc "11" "$(_hex_to_osc_rgb "$BACKGROUND")"

  # OSC 12: Set cursor color (use foreground if not specified)
  _osc "12" "$(_hex_to_osc_rgb "${CURSOR:-$FOREGROUND}")"

  # OSC 4: Set palette colors 0-15
  local i color
  for i in {0..15}; do
    eval "color=\$COLOR_$i"
    if [[ -n "$color" ]]; then
      _osc "4;$i" "$(_hex_to_osc_rgb "$color")"
    fi
  done
}

# Process --verbose flag before main argument handling
if [[ "${1:-}" == "-v" || "${1:-}" == "--verbose" ]]; then
  VERBOSE=1
  shift
fi

# Default themes (from JSON config or environment, with fallbacks)
if has_jq && [[ -f "$THEMES_JSON" ]]; then
  _json_light=$(jq -r '.defaults.light // "tokyonight_day"' "$THEMES_JSON" 2>/dev/null)
  _json_dark=$(jq -r '.defaults.dark // "tokyonight_storm"' "$THEMES_JSON" 2>/dev/null)
  LIGHT_THEME="${THEME_LIGHT:-$_json_light}"
  DARK_THEME="${THEME_DARK:-$_json_dark}"
else
  LIGHT_THEME="${THEME_LIGHT:-tokyonight_day}"
  DARK_THEME="${THEME_DARK:-tokyonight_storm}"
fi

# Check for help, list, pick, or auto options
case "${1:-}" in
  -h | --help | help)
    show_usage
    exit 0
    ;;
  -l | --list)
    # Support: --list or --list <family>
    list_themes "${2:-}"
    exit 0
    ;;
  -p | --pick)
    # Force interactive picker
    THEME=$(interactive_picker) || exit 0
    shift
    ;;
  auto | --auto)
    # Auto-detect from the OS appearance setting. macOS uses
    # AppleInterfaceStyle (literal "Dark" → dark mode); GNOME exposes
    # `color-scheme` via gsettings ("prefer-dark" → dark mode).
    if [[ "$(uname)" == Darwin ]]; then
      if defaults read -g AppleInterfaceStyle 2>/dev/null | grep -q "Dark"; then
        THEME="$DARK_THEME"
      else
        THEME="$LIGHT_THEME"
      fi
    elif command -v gsettings >/dev/null 2>&1; then
      if gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null | grep -q "dark"; then
        THEME="$DARK_THEME"
      else
        THEME="$LIGHT_THEME"
      fi
    else
      # No OS appearance signal available; pick the dark default to match
      # most terminal users' implicit preference.
      THEME="$DARK_THEME"
    fi
    echo "Auto-detected theme: $THEME"
    shift
    ;;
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
    THEME=$(interactive_picker) || exit 0
  else
    # Non-interactive: auto-detect from OS appearance (macOS + GNOME).
    if [[ "$(uname)" == Darwin ]]; then
      if defaults read -g AppleInterfaceStyle 2>/dev/null | grep -q "Dark"; then
        THEME="$DARK_THEME"
      else
        THEME="$LIGHT_THEME"
      fi
    elif command -v gsettings >/dev/null 2>&1 \
         && gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null | grep -q "dark"; then
      THEME="$DARK_THEME"
    else
      THEME="$LIGHT_THEME"
    fi
    echo "Auto-detected theme: $THEME"
  fi
fi

# Configuration directories
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/theme"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/theme"
ALACRITTY_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/alacritty"
TMUX_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/tmux"
STARSHIP_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
WEZTERM_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/wezterm"
KITTY_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/kitty"

# Lock and log configuration
LOCK_FILE="$CACHE_DIR/theme-switch.lock"
LOCK_ACQUIRED=0
LOG_FILE="$CACHE_DIR/theme-switch.log"
MAX_LOG_SIZE=1048576 # 1MB

# Create required directories with appropriate permissions
# Cache directory needs restricted access for lock files and logs
mkdir -p "$CONFIG_DIR" "$CACHE_DIR" "$ALACRITTY_DIR" "$TMUX_DIR" "$WEZTERM_DIR" "$KITTY_DIR"
chmod 700 "$CACHE_DIR"

# Log messages with timestamps for debugging theme switches
# Provides audit trail for troubleshooting theme issues
log() {
  local level="${2:-INFO}"
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $1" >>"$LOG_FILE"

  # Prevent log files from growing indefinitely
  # Rotates when exceeding size limit to maintain performance
  if [[ -f "$LOG_FILE" ]]; then
    local log_size
    if [[ "$(uname)" == "Darwin" ]]; then
      log_size=$(stat -f%z "$LOG_FILE" 2>/dev/null || echo 0)
    else
      log_size=$(stat -c%s "$LOG_FILE" 2>/dev/null || echo 0)
    fi

    if [[ $log_size -gt $MAX_LOG_SIZE ]]; then
      mv "$LOG_FILE" "$LOG_FILE.old"
      touch "$LOG_FILE"
      chmod 600 "$LOG_FILE"
    fi
  fi
}

# Acquire exclusive lock to prevent concurrent theme switches. The lock
# creation is atomic (`set -o noclobber` makes `>` fail if the file
# exists), eliminating the test-then-write TOCTOU window that the
# original `[[ -f ]] ... echo > LOCK` had.
acquire_lock() {
  local timeout=100  # 10 seconds in 0.1 second increments
  local elapsed=0

  while [[ $elapsed -lt $timeout ]]; do
    if ( set -o noclobber; echo $$ >"$LOCK_FILE" ) 2>/dev/null; then
      LOCK_ACQUIRED=1
      return 0
    fi
    # Lock exists — check if the holder is still alive; reap stale locks.
    local lock_pid
    lock_pid=$(cat "$LOCK_FILE" 2>/dev/null || echo "")
    if [[ -n "$lock_pid" ]] && ! kill -0 "$lock_pid" 2>/dev/null; then
      rm -f "$LOCK_FILE"
      continue
    fi
    sleep 0.1
    elapsed=$((elapsed + 1))
  done

  echo "Error: Another theme switch is in progress. If stuck, remove: $LOCK_FILE" >&2
  exit 1
}

# Function to release lock
release_lock() {
  if [[ $LOCK_ACQUIRED -eq 1 ]]; then
    rm -f "$LOCK_FILE"
    LOCK_ACQUIRED=0
  fi
}

# Cleanup on exit
trap release_lock EXIT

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
    [[ $DEBUG -eq 1 ]] && echo "DEBUG: Two-arg syntax -> $THEME" >&2
  fi

  # Try JSON-based resolution if jq is available
  if has_jq && [[ -f "$THEMES_JSON" ]]; then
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
      [[ $DEBUG -eq 1 ]] && echo "DEBUG: Resolved alias -> $THEME" >&2
    fi

    # Get mode (light/dark) from JSON
    local family="${THEME%%_*}"
    local variant="${THEME#*_}"
    VARIANT=$(jq -r ".families.\"$family\".variants.\"$variant\".mode // empty" "$THEMES_JSON" 2>/dev/null)

    # Fallback to pattern matching if not in JSON
    if [[ -z "$VARIANT" ]]; then
      if [[ "$THEME" =~ (day|light|latte)($|_) ]]; then
        VARIANT="light"
      else
        VARIANT="dark"
      fi
    fi
  else
    # Fallback: hardcoded mappings for when jq is not available
    case "$THEME" in
      light)
        THEME="$LIGHT_THEME"
        VARIANT="light"
        ;;
      dark)
        THEME="$DARK_THEME"
        VARIANT="dark"
        ;;
      moon)
        THEME="tokyonight_moon"
        VARIANT="dark"
        ;;
      night)
        THEME="tokyonight_night"
        VARIANT="dark"
        ;;
      storm)
        THEME="tokyonight_storm"
        VARIANT="dark"
        ;;
      day)
        THEME="tokyonight_day"
        VARIANT="light"
        ;;
      latte)
        THEME="catppuccin_latte"
        VARIANT="light"
        ;;
      mocha)
        THEME="catppuccin_mocha"
        VARIANT="dark"
        ;;
      *)
        # Auto-detect variant from theme name patterns
        if [[ "$THEME" =~ (day|light|latte)($|_) ]]; then
          VARIANT="light"
        else
          VARIANT="dark"
        fi
        ;;
    esac
  fi
}

# Avoid unnecessary operations if theme already active
# Still allows reapplication to fix potential inconsistencies
check_current_theme() {
  if [[ -f "$CONFIG_DIR/current-theme.sh" ]]; then
    source "$CONFIG_DIR/current-theme.sh"
    if [[ "${MACOS_THEME:-}" == "$THEME" ]]; then
      echo "Already using theme: $THEME (reapplying to ensure consistency)"
      # Continue processing to fix any potential configuration drift
    fi
  fi
}

# Save theme state atomically to prevent corruption
# Other processes can safely read current theme during switches
save_theme_state() {
  local theme_file_tmp="$CONFIG_DIR/current-theme.sh.tmp.$$"
  local bat_theme=$(get_bat_theme "$THEME" "$VARIANT")
  local fzf_color=$(get_fzf_color "$VARIANT")
  local suggestion_style=$(get_suggestion_style "$THEME" "$VARIANT")
  # STARSHIP_CONFIG deliberately not written; see print_shell_exports().
  cat >"$theme_file_tmp" <<EOF
# Current theme configuration
export MACOS_THEME="$THEME"
export MACOS_VARIANT="$VARIANT"
export BAT_THEME="$bat_theme"
export FZF_COLOR="$fzf_color"
export ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="$suggestion_style"
EOF
  mv -f "$theme_file_tmp" "$CONFIG_DIR/current-theme.sh"
  chmod 644 "$CONFIG_DIR/current-theme.sh"
}

# Update Alacritty configuration with atomic file replacement
# Prevents terminal corruption during theme application
update_alacritty_theme() {
  local theme_source="$1"
  local theme_dest="$2"

  if [[ ! -f "$theme_source" ]]; then
    log "Theme file not found: $theme_source" "WARN"
    return 1
  fi

  local temp_file="${theme_dest}.tmp.$$"
  cp "$theme_source" "$temp_file"

  # Atomic move ensures configuration consistency
  # Prevents partial writes that could break terminal rendering
  mv -f "$temp_file" "$theme_dest"
  chmod 644 "$theme_dest"
  # Touch file to trigger Alacritty's live-reload watcher
  # (mv changes inode which some file watchers don't detect)
  touch "$theme_dest"

  # Clean up any leftover temp files (zsh-safe glob)
  setopt localoptions nullglob
  rm -f "${theme_dest}".tmp.* 2>/dev/null || true

  log "Updated Alacritty theme"
  return 0
}

# Update WezTerm theme globally using a hybrid approach:
# 1. Update current-theme file (new windows read this at creation time)
# 2. OSC sequences to current pane (fixes focused window - bypasses bug #5451)
# 3. User-var triggers OSC injection to ALL panes via Lua handler
# See: https://github.com/wezterm/wezterm/issues/5451
update_wezterm_theme() {
  local colors_file="$(get_theme_path "$THEME")/colors.sh"

  # Helper: convert #RRGGBB to rgb:RR/GG/BB format for OSC sequences
  _hex_to_osc_rgb() {
    local hex="${1#\#}"
    local r="${hex:0:2}" g="${hex:2:2}" b="${hex:4:2}"
    echo "rgb:$r/$g/$b"
  }

  # Helper: send escape sequence (handles tmux passthrough)
  # Uses printf '%b' to interpret \033 as actual ESC bytes
  _send_seq() {
    local seq="$1"
    local target="$2"
    if [[ -n "${TMUX:-}" ]]; then
      # tmux passthrough: double all escape characters
      # First interpret \033 sequences, then double them for tmux
      local doubled
      doubled=$(printf '%b' "$seq" | sed 's/\x1b/\x1b\x1b/g')
      printf '\033Ptmux;%s\033\\' "$doubled" > "$target"
    else
      printf '%b' "$seq" > "$target"
    fi
  }

  # STEP 1: Update theme.lua file (wezterm.lua imports this for colors)
  local theme_dir="$(get_theme_path "$THEME")"
  local wezterm_theme_src="$theme_dir/wezterm.lua"
  local wezterm_config_dir="$WEZTERM_DIR"
  local wezterm_theme_dest="$wezterm_config_dir/theme.lua"
  local wezterm_main_config="$wezterm_config_dir/wezterm.lua"

  mkdir -p "$wezterm_config_dir"

  if [[ -f "$wezterm_theme_src" ]]; then
    cp "$wezterm_theme_src" "$wezterm_theme_dest"
    # Touch main config to trigger WezTerm's auto-reload (same fix as Alacritty)
    [[ -f "$wezterm_main_config" ]] && touch "$wezterm_main_config"
    log "Updated WezTerm theme.lua"
  fi

  # Also update current-theme file for reference
  echo "$THEME" > "$wezterm_config_dir/current-theme"

  # Determine TTY target
  local tty_target=""
  if [[ -n "${THEME_TTY:-}" ]]; then
    tty_target="$THEME_TTY"
  elif [[ -t 1 ]]; then
    tty_target="/dev/stdout"
  elif { echo -n "" > /dev/tty; } 2>/dev/null; then
    tty_target="/dev/tty"
  fi

  # STEP 2: Send OSC color sequences to CURRENT pane (fixes focused window)
  if [[ -f "$colors_file" ]] && [[ -n "$tty_target" ]]; then
    source "$colors_file"

    local osc_sequence=""
    [[ -n "${FOREGROUND:-}" ]] && osc_sequence+="\033]10;$(_hex_to_osc_rgb "$FOREGROUND")\007"
    [[ -n "${BACKGROUND:-}" ]] && osc_sequence+="\033]11;$(_hex_to_osc_rgb "$BACKGROUND")\007"
    osc_sequence+="\033]12;$(_hex_to_osc_rgb "${CURSOR:-$FOREGROUND}")\007"

    local i color
    for i in {0..15}; do
      eval "color=\${COLOR_$i:-}"
      [[ -n "$color" ]] && osc_sequence+="\033]4;$i;$(_hex_to_osc_rgb "$color")\007"
    done

    clear_pane_colors "$tty_target"
    _send_seq "$osc_sequence" "$tty_target"
    log "Applied OSC colors to current pane"
  fi

  # (No user-var step: wezterm.lua has no user-var-changed handler; config
  # reload already happens because STEP 1 touches wezterm.lua and theme.lua
  # is on wezterm's config-reload watch list.)

  return 0
}

# Utility for safe configuration file updates
# Ensures atomicity and proper permissions for all theme files
atomic_update() {
  local source="$1"
  local dest="$2"
  local mode="${3:-644}"

  if [[ ! -f "$source" ]]; then
    log "Source file not found: $source" "WARN"
    return 1
  fi

  local temp_file="${dest}.tmp.$$"

  # Copy to temp file
  cp "$source" "$temp_file" || {
    rm -f "$temp_file"
    return 1
  }

  # Set permissions on temp file
  chmod "$mode" "$temp_file"

  # Atomic replacement
  mv -f "$temp_file" "$dest" || {
    rm -f "$temp_file"
    return 1
  }

  # Only clean up THIS process's own temp file. A broader glob like
  # `${dest}.tmp.*` would race with a concurrent switcher's pending temp
  # (we already lock, but the temp lives outside the lock window).
  rm -f "${dest}.tmp.$$" 2>/dev/null || true

  return 0
}

# Update other application themes
update_app_themes() {
  local theme_dir="$(get_theme_path "$THEME")"

  [[ $DEBUG -eq 1 ]] && echo "DEBUG: Looking for theme files in: $theme_dir" >&2

  # Each app's atomic_update writes to a distinct destination file and uses
  # tmp+rename, so they're parallel-safe. Backgrounding them turns ~5×30ms
  # serial I/O into a single ~30ms wait on the slowest one.
  local pids=()
  local results_dir; results_dir="$(mktemp -d -t theme-update.XXXXXX)"

  _update_one() {
    local name="$1" src="$2" dest="$3"
    if [[ -f "$src" ]]; then
      if atomic_update "$src" "$dest"; then
        log "Updated $name theme"
        echo "ok" >|"$results_dir/$name"
      else
        log "Failed to update $name theme" "ERROR"
        echo "fail" >|"$results_dir/$name"
      fi
    else
      echo "skip" >|"$results_dir/$name"
    fi
  }

  if [[ -f "$theme_dir/alacritty.toml" ]]; then
    ( update_alacritty_theme "$theme_dir/alacritty.toml" "$ALACRITTY_DIR/theme.toml" \
        && echo ok >|"$results_dir/Alacritty" \
        || echo fail >|"$results_dir/Alacritty" ) &
    pids+=($!)
  fi

  ( update_wezterm_theme \
      && echo ok >|"$results_dir/WezTerm" \
      || echo fail >|"$results_dir/WezTerm" ) &
  pids+=($!)

  _update_one Kitty    "$theme_dir/kitty.conf"    "$KITTY_DIR/theme.conf"    & pids+=($!)
  _update_one tmux     "$theme_dir/tmux.conf"     "$TMUX_DIR/theme.conf"     & pids+=($!)
  _update_one Starship "$theme_dir/starship.toml" "$STARSHIP_DIR/starship.toml" & pids+=($!)

  wait "${pids[@]}" 2>/dev/null

  # Reload Kitty once, after the write committed. kitty appends "-<pid>" to
  # the listen_on socket path, so the real socket is /tmp/kitty-<pid> — glob
  # over all of them (plain /tmp/kitty never exists and never connected).
  if [[ -f "$results_dir/Kitty" && "$(<"$results_dir/Kitty")" == ok ]] && pgrep -x "kitty" >/dev/null; then
    local kitty_sock
    for kitty_sock in /tmp/kitty-*(N=); do
      kitty @ --to "unix:$kitty_sock" load-config 2>/dev/null || true
    done
  fi

  local failed=0
  for f in "$results_dir"/*(N); do
    [[ "$(<"$f")" == fail ]] && failed=1
  done
  rm -rf "$results_dir"
  return $failed
}

# Reload tmux configuration for ALL sessions
reload_tmux() {
  if ! command -v tmux &>/dev/null; then
    return 0
  fi

  # Check if tmux server is running
  if ! tmux info &>/dev/null; then
    log "No tmux server running"
    [[ $DEBUG -eq 1 ]] && echo "DEBUG: No tmux server found" >&2
    return 0
  fi

  [[ $DEBUG -eq 1 ]] && echo "DEBUG: Reloading tmux configuration" >&2

  # Source theme.conf directly (tmux.conf already sources it, but if-shell is async)
  if [[ -f "$TMUX_DIR/theme.conf" ]]; then
    tmux source-file "$TMUX_DIR/theme.conf" 2>/dev/null || true
    log "Sourced theme.conf"
  fi

  # Refresh all clients. `-S` redraws only the status line; without it
  # tmux repaints window/pane borders too, which is what theme changes
  # actually need (border + pane background colors come from theme.conf).
  tmux refresh-client 2>/dev/null || true
  log "Refreshed tmux clients"
}

# Backup current configuration
backup_config() {
  local backup_dir="$CACHE_DIR/backup.$$"
  mkdir -p "$backup_dir"

  # Backup current files (preserving structure for easy restore)
  [[ -f "$CONFIG_DIR/current-theme.sh" ]] && cp "$CONFIG_DIR/current-theme.sh" "$backup_dir/"
  [[ -f "$ALACRITTY_DIR/theme.toml" ]] && cp "$ALACRITTY_DIR/theme.toml" "$backup_dir/"
  [[ -f "$WEZTERM_DIR/theme.lua" ]] && cp "$WEZTERM_DIR/theme.lua" "$backup_dir/"
  [[ -f "$WEZTERM_DIR/current-theme" ]] && cp "$WEZTERM_DIR/current-theme" "$backup_dir/"
  [[ -f "$KITTY_DIR/theme.conf" ]] && cp "$KITTY_DIR/theme.conf" "$backup_dir/kitty-theme.conf"
  [[ -f "$TMUX_DIR/theme.conf" ]] && cp "$TMUX_DIR/theme.conf" "$backup_dir/"
  [[ -f "$STARSHIP_DIR/starship.toml" ]] && cp "$STARSHIP_DIR/starship.toml" "$backup_dir/"

  echo "$backup_dir"
}

# Restore configuration on failure
restore_config() {
  local backup_dir="$1"

  if [[ -d "$backup_dir" ]]; then
    # Restore all backed up files to their original locations
    [[ -f "$backup_dir/current-theme.sh" ]] && cp "$backup_dir/current-theme.sh" "$CONFIG_DIR/"
    [[ -f "$backup_dir/theme.toml" ]] && cp "$backup_dir/theme.toml" "$ALACRITTY_DIR/"
    [[ -f "$backup_dir/theme.lua" ]] && cp "$backup_dir/theme.lua" "$WEZTERM_DIR/"
    [[ -f "$backup_dir/current-theme" ]] && cp "$backup_dir/current-theme" "$WEZTERM_DIR/"
    [[ -f "$backup_dir/kitty-theme.conf" ]] && cp "$backup_dir/kitty-theme.conf" "$KITTY_DIR/theme.conf"
    [[ -f "$backup_dir/theme.conf" ]] && cp "$backup_dir/theme.conf" "$TMUX_DIR/"
    [[ -f "$backup_dir/starship.toml" ]] && cp "$backup_dir/starship.toml" "$STARSHIP_DIR/"

    # Archive the backup after restore (keeping for debugging)
    local archive_dir="$HOME/.dotfiles-theme-backups/$(date +%Y%m%d_%H%M%S)"
    mkdir -p "$archive_dir"
    mv "$backup_dir" "$archive_dir/restored-backup" 2>/dev/null || true
    log "Restored previous configuration (backup archived to $archive_dir)"
  fi
}

# Suggest similar theme names when user input doesn't match exactly
# Uses substring matching on theme names and aliases
suggest_themes() {
  local input="$1"
  local suggestions=()

  if has_jq && [[ -f "$THEMES_JSON" ]]; then
    # Get all valid theme names (family_variant format)
    local all_themes
    all_themes=$(jq -r '
      .families | to_entries[] |
      .key as $family |
      .value.variants | keys[] |
      "\($family)_\(.)"
    ' "$THEMES_JSON" 2>/dev/null)

    # Get all alias keys
    local all_aliases
    all_aliases=$(jq -r '.aliases | keys[]' "$THEMES_JSON" 2>/dev/null)

    # Substring match on theme names (case-insensitive)
    local match
    while IFS= read -r match; do
      [[ -n "$match" ]] && suggestions+=("$match")
    done < <(echo "$all_themes" | grep -i "$input" 2>/dev/null || true)

    # Substring match on aliases (case-insensitive)
    while IFS= read -r match; do
      if [[ -n "$match" ]]; then
        local target
        target=$(jq -r ".aliases.\"$match\" // empty" "$THEMES_JSON" 2>/dev/null)
        [[ -n "$target" ]] && suggestions+=("$match -> $target")
      fi
    done < <(echo "$all_aliases" | grep -i "$input" 2>/dev/null || true)
  else
    # Fallback: scan directories for substring matches
    setopt localoptions nullglob
    for family_dir in "$SCRIPT_DIR"/*/; do
      local family=$(basename "$family_dir")
      [[ "$family" == "templates" ]] && continue
      for variant_dir in "$family_dir"/*/; do
        local variant=$(basename "$variant_dir")
        local full_name="${family}_${variant}"
        if [[ "${full_name:l}" == *"${input:l}"* ]]; then
          suggestions+=("$full_name")
        fi
      done
    done
  fi

  # Print suggestions (max 5)
  if (( ${#suggestions[@]} > 0 )); then
    echo "Did you mean:" >&2
    local count=0
    for s in "${suggestions[@]}"; do
      echo "  $s" >&2
      count=$((count + 1))
      if (( count >= 5 )); then break; fi
    done
  fi
}

# Validate theme exists
validate_theme() {
  local theme_dir="$(get_theme_path "$THEME")"

  [[ $DEBUG -eq 1 ]] && echo "DEBUG: Validating theme '$THEME'" >&2
  [[ $DEBUG -eq 1 ]] && echo "DEBUG: Checking directory: $theme_dir" >&2

  if [[ ! -d "$theme_dir" ]]; then
    echo "Error: Theme '$THEME' not found" >&2
    suggest_themes "$THEME"
    echo "Use '$SCRIPT_NAME --list' to see available themes" >&2
    exit 1
  fi
}

# Main execution
main() {
  determine_theme
  validate_theme
  log "Switching to theme: $THEME ($VARIANT)"

  acquire_lock
  check_current_theme

  # Create backup before making changes
  local backup_dir=$(backup_config)

  # Attempt theme switch
  if save_theme_state && update_app_themes; then
    reload_tmux
    release_lock

    # Clean up backup on success (no need to keep it)
    rm -rf "$backup_dir" 2>/dev/null || true

    log "Theme switch completed successfully"
    echo "✅ Theme switched to $THEME ($VARIANT mode)"

  else
    # Restore on failure
    restore_config "$backup_dir"
    release_lock

    log "Theme switch failed, configuration restored" "ERROR"
    echo "❌ Theme switch failed, previous configuration restored" >&2
    exit 1
  fi
}

# Handle --shell flag for shell-local theming
# Must be after function definitions but before main()
if [[ "${1:-}" == "-s" || "${1:-}" == "--shell" ]]; then
  shift
  THEME="${1:-}"
  if [[ -z "$THEME" ]]; then
    echo "Error: --shell requires a theme name" >&2
    echo "Usage: source <($SCRIPT_NAME --shell THEME)" >&2
    exit 1
  fi
  determine_theme
  validate_theme
  print_shell_exports
  exit 0
fi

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

  THEME="${1:-}"
  # Check for two-argument syntax: --local <family> <variant>
  if [[ -n "${1:-}" ]] && [[ "${1:-}" != -* ]] && \
     [[ -n "${2:-}" ]] && [[ "${2:-}" != -* ]]; then
    THEME_ARG2="${2}"
  fi
  if [[ -z "$THEME" ]]; then
    echo "Error: --local requires a theme name" >&2
    echo "Usage: $SCRIPT_NAME --local [--tmux|--terminal|--shell] THEME" >&2
    exit 1
  fi
  determine_theme
  validate_theme

  # Helper: apply tmux theme to current session only (not global)
  _apply_tmux_session_theme() {
    local theme_file="$(get_theme_path "$THEME")/tmux.conf"
    if [[ ! -f "$theme_file" ]]; then
      return 1
    fi
    # Strip -g flag to make settings session-local, remove comments/empty lines
    local tmp_file
    tmp_file=$(mktemp)
    {
      sed -e 's/^set -g /set /g' -e 's/^setw -g /setw /g' \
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

# Handle --tmux flag (reload tmux theme only, session-wide)
if [[ "${1:-}" == "--tmux" ]]; then
  shift
  THEME="${1:-}"
  if [[ -z "$THEME" ]]; then
    echo "Error: --tmux requires a theme name" >&2
    echo "Usage: $SCRIPT_NAME --tmux THEME" >&2
    exit 1
  fi
  determine_theme
  validate_theme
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

# Handle --terminal flag for per-terminal theming via OSC sequences
# Same as --local, kept for compatibility
if [[ "${1:-}" == "-t" || "${1:-}" == "--terminal" ]]; then
  shift
  THEME="${1:-}"
  if [[ -z "$THEME" ]]; then
    echo "Error: --terminal requires a theme name" >&2
    echo "Usage: $SCRIPT_NAME --terminal THEME" >&2
    exit 1
  fi
  determine_theme
  validate_theme
  set_terminal_colors
  exit 0
fi

main
