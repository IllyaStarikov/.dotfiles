#!/usr/bin/env zsh
# generate-theme.sh - Generate app configs from colors.json + templates
#
# USAGE:
#   generate-theme.sh <family> <variant> [app]
#   generate-theme.sh tokyonight storm          # Generate all configs
#   generate-theme.sh tokyonight storm tmux     # Generate only tmux
#
# This script reads colors.json and applies it to templates to generate
# app-specific configuration files.
#
# ENVIRONMENT:
#   THEME_OUT_DIR   Write the terminal configs here instead of into the theme's
#                   own directory. The Neovim colorscheme always goes to
#                   ${XDG_CACHE_HOME:-~/.cache}/nvim/colors.

set -euo pipefail

SCRIPT_DIR="${0:A:h}"
TEMPLATES_DIR="$SCRIPT_DIR/templates"
# Captured at file scope: inside a zsh function $0 is the FUNCTION name
# (FUNCTION_ARGZERO), so main()'s usage line would print "Usage: main" otherwise.
readonly SCRIPT_NAME="$(basename "$0")"

# Get theme mode from themes.json
get_theme_mode() {
  local family="$1"
  local variant="$2"
  local themes_json="$SCRIPT_DIR/../../config/themes.json"

  if command -v jq &>/dev/null && [[ -f "$themes_json" ]]; then
    jq -r ".families.\"$family\".variants.\"$variant\".mode // \"dark\"" "$themes_json" 2>/dev/null
  else
    # Fallback: guess from variant name
    if [[ "$variant" =~ (day|light|latte) ]]; then
      echo "light"
    else
      echo "dark"
    fi
  fi
}

# Generate config from template by substituting {{variables}}
generate_from_template() {
  local template_file="$1"
  local colors_json="$2"
  local theme_name="$3"
  local colorscheme_name="${4:-}"  # Optional: for neovim colorscheme name

  if [[ ! -f "$template_file" ]]; then
    echo "Error: Template not found: $template_file" >&2
    return 1
  fi

  if [[ ! -f "$colors_json" ]]; then
    echo "Error: colors.json not found: $colors_json" >&2
    return 1
  fi

  # Create temp file for sed script; it is removed below on every path
  local sed_file rc=0
  sed_file=$(mktemp) || return 1

  {
    # Build sed script
    echo "s|{{THEME_NAME}}|$theme_name|g" >> "$sed_file"
    [[ -n "$colorscheme_name" ]] && echo "s|{{COLORSCHEME_NAME}}|$colorscheme_name|g" >> "$sed_file"
    # Set directory_style based on mode (for starship template)
    local mode="${5:-dark}"
    if [[ "$mode" == "light" ]]; then
      echo "s|{{directory_style}}|blue bold|g" >> "$sed_file"
    else
      echo "s|{{directory_style}}|cyan bold|g" >> "$sed_file"
    fi

    # Read all color keys from JSON and build sed replacements
    # IMPORTANT: Use ascii_downcase to normalize hex colors - tmux has issues with uppercase hex
    jq -r 'to_entries | .[] | select(.key != "name")
      | "s|{{\(.key)}}|\(.value | ascii_downcase)|g"' "$colors_json" >> "$sed_file" \
      && sed -f "$sed_file" "$template_file"
  } || rc=$?
  rm -f "$sed_file"
  return $rc
}

# Render a template into a file: render_to <dest> <generate_from_template args>
# The file is replaced in one step, and only by a complete render. Neovim reads
# its colorscheme at any moment and trusts a cached file that is newer than its
# sources, so a truncated one would stay in use.
render_to() {
  local dest="$1"
  shift
  local tmp="$dest.tmp.$$"

  # No always block here: under errexit a failing return leaves the script
  # without running it.
  if generate_from_template "$@" > "$tmp" && check_render "$tmp" "$1" \
    && mv -f "$tmp" "$dest"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# Reject output that is empty or still has {{variables}} in it.
check_render() {
  local file="$1" template="$2"

  if [[ ! -s "$file" ]]; then
    echo "Error: nothing was generated from $template" >&2
    return 1
  fi
  if grep -q '{{' "$file"; then
    echo "Error: no value for these placeholders in $template:" >&2
    grep -o '{{[^}]*}}' "$file" | sort -u >&2
    return 1
  fi
}

# Main function
main() {
  local family="${1:-}"
  local variant="${2:-}"
  local app="${3:-all}"  # Optional: specific app to generate

  if [[ -z "$family" || -z "$variant" ]]; then
    echo "Usage: $SCRIPT_NAME <family> <variant> [app]" >&2
    echo "Example: $SCRIPT_NAME tokyonight storm" >&2
    exit 1
  fi

  local theme_dir="$SCRIPT_DIR/$family/$variant"
  local colors_json="$theme_dir/colors.json"

  if [[ ! -f "$colors_json" ]]; then
    echo "Error: colors.json not found at $colors_json" >&2
    exit 1
  fi

  local theme_name
  theme_name=$(jq -r '.name // "Unknown"' "$colors_json")

  local mode
  mode=$(get_theme_mode "$family" "$variant")

  # Neovim colors directory (generated, not committed — lives in cache)
  local nvim_colors_dir="${XDG_CACHE_HOME:-$HOME/.cache}/nvim/colors"
  local colorscheme_name="${family}_${variant}"

  # Generate configs based on app parameter
  case "$app" in
    all)
      local out_dir="${THEME_OUT_DIR:-$theme_dir}"
      mkdir -p "$out_dir"

      local config
      for config in tmux.conf alacritty.toml kitty.conf wezterm.lua colors.sh; do
        render_to "$out_dir/$config" "$TEMPLATES_DIR/$config" "$colors_json" "$theme_name"
      done

      # Starship template uses {{directory_style}} variable set by mode
      render_to "$out_dir/starship.toml" \
        "$TEMPLATES_DIR/starship.toml" "$colors_json" "$theme_name" "" "$mode"

      # Generate Neovim colorscheme
      if [[ -f "$TEMPLATES_DIR/neovim.lua" ]]; then
        mkdir -p "$nvim_colors_dir"
        render_to "$nvim_colors_dir/${colorscheme_name}.lua" \
          "$TEMPLATES_DIR/neovim.lua" "$colors_json" "$theme_name" "$colorscheme_name"
      fi

      echo "Generated all configs for $theme_name in $out_dir"
      ;;
    tmux)
      generate_from_template "$TEMPLATES_DIR/tmux.conf" "$colors_json" "$theme_name"
      ;;
    alacritty)
      generate_from_template "$TEMPLATES_DIR/alacritty.toml" "$colors_json" "$theme_name"
      ;;
    kitty)
      generate_from_template "$TEMPLATES_DIR/kitty.conf" "$colors_json" "$theme_name"
      ;;
    wezterm)
      generate_from_template "$TEMPLATES_DIR/wezterm.lua" "$colors_json" "$theme_name"
      ;;
    starship)
      generate_from_template "$TEMPLATES_DIR/starship.toml" "$colors_json" "$theme_name" "" "$mode"
      ;;
    colors)
      generate_from_template "$TEMPLATES_DIR/colors.sh" "$colors_json" "$theme_name"
      ;;
    neovim)
      mkdir -p "$nvim_colors_dir"
      render_to "$nvim_colors_dir/${colorscheme_name}.lua" \
        "$TEMPLATES_DIR/neovim.lua" "$colors_json" "$theme_name" "$colorscheme_name"
      echo "Generated $nvim_colors_dir/${colorscheme_name}.lua"
      ;;
    *)
      echo "Unknown app: $app" >&2
      echo "Valid apps: all, tmux, alacritty, kitty, wezterm, starship, colors, neovim" >&2
      exit 1
      ;;
  esac
}

main "$@"
