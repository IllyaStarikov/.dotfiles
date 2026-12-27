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
THEMES_JSON="$SCRIPT_DIR/../../config/themes.json"
# Captured at file scope: inside a zsh function $0 is the FUNCTION name
# (FUNCTION_ARGZERO), so main()'s usage line would print "Usage: main" otherwise.
readonly SCRIPT_NAME="$(basename "$0")"

# Get theme mode from themes.json
get_theme_mode() {
  jq -r --arg family "$1" --arg variant "$2" \
    '.families[$family].variants[$variant].mode // "dark"' "$THEMES_JSON"
}

# Print the sed script that fills in a template: the colors of a theme, and the
# few values that are not colors.
# Usage: build_substitutions <colors.json> <colorscheme name> <mode>
build_substitutions() {
  local directory_style="cyan bold"
  [[ "$3" == "light" ]] && directory_style="blue bold"

  # Hex colors become lowercase, because tmux has issues with uppercase ones
  jq -r --arg colorscheme "$2" --arg mode "$3" --arg directory_style "$directory_style" '
    (del(.name) | map_values(ascii_downcase))
    + {
      THEME_NAME: (.name // "Unknown"),
      COLORSCHEME_NAME: $colorscheme,
      mode: $mode,
      directory_style: $directory_style
    }
    | to_entries[] | "s|{{\(.key)}}|\(.value)|g"' "$1"
}

# Print a template with its {{variables}} replaced. Prints nothing and returns 1 when the
# result is empty or still has {{variables}} in it.
# Usage: generate_from_template <template> <substitutions>
generate_from_template() {
  local rendered
  if [[ ! -f "$1" ]]; then
    echo "Error: Template not found: $1" >&2
    return 1
  fi
  rendered="$(sed "$2" "$1")" || return 1
  if [[ -z "$rendered" ]]; then
    echo "Error: nothing was generated from $1" >&2
    return 1
  fi
  if [[ "$rendered" == *'{{'* ]]; then
    echo "Error: no value for these placeholders in $1:" >&2
    print -r -- "$rendered" | grep -o '{{[^}]*}}' | sort -u >&2
    return 1
  fi
  print -r -- "$rendered"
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
  if generate_from_template "$@" > "$tmp" && mv -f "$tmp" "$dest"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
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

  if ! command -v jq &>/dev/null; then
    echo "Error: jq is required to generate themes (brew install jq, or apt install jq)" >&2
    exit 1
  fi

  local theme_dir="$SCRIPT_DIR/$family/$variant"
  local colors_json="$theme_dir/colors.json"

  if [[ ! -f "$colors_json" ]]; then
    echo "Error: colors.json not found at $colors_json" >&2
    exit 1
  fi

  local mode colorscheme_name="${family}_${variant}" substitutions
  mode=$(get_theme_mode "$family" "$variant") || {
    echo "Error: cannot read $THEMES_JSON" >&2
    exit 1
  }
  substitutions=$(build_substitutions "$colors_json" "$colorscheme_name" "$mode") || {
    echo "Error: cannot read $colors_json" >&2
    exit 1
  }

  # Neovim colors directory (generated, not committed — lives in cache)
  local nvim_colors_dir="${XDG_CACHE_HOME:-$HOME/.cache}/nvim/colors"

  # Generate configs based on app parameter
  case "$app" in
    all)
      local out_dir="${THEME_OUT_DIR:-$theme_dir}"
      mkdir -p "$out_dir"

      local config
      for config in tmux.conf alacritty.toml kitty.conf wezterm.lua colors.sh starship.toml; do
        render_to "$out_dir/$config" "$TEMPLATES_DIR/$config" "$substitutions"
      done

      # Generate Neovim colorscheme
      if [[ -f "$TEMPLATES_DIR/neovim.lua" ]]; then
        mkdir -p "$nvim_colors_dir"
        render_to "$nvim_colors_dir/${colorscheme_name}.lua" \
          "$TEMPLATES_DIR/neovim.lua" "$substitutions"
      fi

      echo "Generated all configs for $family $variant in $out_dir"
      ;;
    tmux)
      generate_from_template "$TEMPLATES_DIR/tmux.conf" "$substitutions"
      ;;
    alacritty)
      generate_from_template "$TEMPLATES_DIR/alacritty.toml" "$substitutions"
      ;;
    kitty)
      generate_from_template "$TEMPLATES_DIR/kitty.conf" "$substitutions"
      ;;
    wezterm)
      generate_from_template "$TEMPLATES_DIR/wezterm.lua" "$substitutions"
      ;;
    starship)
      generate_from_template "$TEMPLATES_DIR/starship.toml" "$substitutions"
      ;;
    colors)
      generate_from_template "$TEMPLATES_DIR/colors.sh" "$substitutions"
      ;;
    neovim)
      mkdir -p "$nvim_colors_dir"
      render_to "$nvim_colors_dir/${colorscheme_name}.lua" \
        "$TEMPLATES_DIR/neovim.lua" "$substitutions"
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
