#!/usr/bin/env zsh
# validate-themes.sh - Check that every theme is complete and readable
#
# The themes are those of config/themes.json. Each one needs a mode there, all of its files,
# with nothing left to fill in, and valid colors. Text needs enough contrast in Neovim and the
# terminals, which is only checked where nvim is installed.
#
# EXIT STATUS:
#   0  every theme is valid
#   1  a theme has a problem, or the themes could not be checked

set -euo pipefail

# Path detection for theme directory location
SCRIPT_DIR="${0:A:h}"

# Source color definitions from lib
source "$SCRIPT_DIR/../lib/colors.zsh"
THEMES_JSON="${SCRIPT_DIR:h:h}/config/themes.json"

# The files of a theme: its colors, and what generate-theme.sh makes from them
THEME_FILES=(
  "colors.json"
  "alacritty.toml"
  "kitty.conf"
  "tmux.conf"
  "starship.toml"
  "wezterm.lua"
  "colors.sh"
)

# Stop when the themes cannot be checked at all
stop() {
  echo -e "${RED}[ERROR]${NC} $1" >&2
  exit 1
}

# Convert theme name (family_variant) to directory path (family/variant)
get_theme_path() {
  local theme_name="$1"
  local family="${theme_name%%_*}"
  local variant="${theme_name#*_}"
  echo "$SCRIPT_DIR/$family/$variant"
}

# Print the names of the colors that the templates use. The other names in them are filled
# in from themes.json.
get_color_names() {
  grep -ohE '\{\{[a-z_]+\}\}' "$SCRIPT_DIR"/templates/* | tr -d '{}' \
    | grep -vxE 'mode|directory_style' | sort -u
}

# Print what is wrong with the entry of a theme in themes.json. The programs that read it take
# a theme without a mode for a dark one, so none of them says that it is missing.
# Usage: find_entry_problems <theme name>
find_entry_problems() {
  local mode="${THEME_MODES[$1]:-null}"
  [[ "$mode" == ('"light"'|'"dark"') ]] && return
  print -r -- "themes.json: mode is ${mode/#%null/missing}"
}

# Print what is wrong with the files of a theme, one problem per line
# Usage: find_problems <theme directory> <color name>...
find_problems() {
  local dir="$1" file content placeholder
  shift

  for file in "${THEME_FILES[@]}"; do
    if [[ ! -f "$dir/$file" ]]; then
      echo "$file is missing"
      continue
    fi
    content="$(<"$dir/$file")"
    if [[ -z "$content" ]]; then
      echo "$file is empty"
    elif [[ "$content" == *'{{'* ]]; then
      placeholder="{{${content#*\{\{}"
      echo "$file contains ${placeholder%%\}\}*}}}"
    fi
  done

  for file in "$dir"/*(N:t); do
    (( ${THEME_FILES[(Ie)$file]} )) || echo "$file is not a file of a theme"
  done

  [[ -s "$dir/colors.json" ]] || return 0
  jq -r --args '. as $colors | $ARGS.positional[]
    | select($colors[.] | type != "string" or (test("^#[0-9a-fA-F]{6}$") | not))
    | "colors.json: \(.) is \($colors[.] | if . == null then "missing" else tojson end)"' \
    "$@" <"$dir/colors.json" 2>/dev/null || echo "colors.json cannot be read"
}

# Measure the contrast of the given themes and print what is too faint. The
# Neovim colorschemes are generated into a scratch directory for this, so the
# ones in use are left alone.
check_contrast() {
  local scratch rc=0 theme
  local -i started=0
  scratch=$(mktemp -d) || return 1
  for theme in "$@"; do
    XDG_CACHE_HOME="$scratch" "$SCRIPT_DIR/generate-theme.sh" \
      "${theme%%_*}" "${theme#*_}" neovim >/dev/null &
    started+=1
    (( started % 8 )) || wait
  done
  wait
  XDG_CACHE_HOME="$scratch" XDG_STATE_HOME="$scratch" XDG_DATA_HOME="$scratch" \
    nvim --headless --clean -i NONE -n -l "$SCRIPT_DIR/check-contrast.lua" \
    "$SCRIPT_DIR" "$scratch/nvim/colors" "$@" 2>&1 || rc=1
  rm -rf "$scratch"
  return $rc
}

echo "Validating theme configurations..."
echo "===================================="
echo ""

command -v jq &>/dev/null || stop "jq is required to check the themes"
[[ -f "$THEMES_JSON" ]] || stop "themes.json not found at $THEMES_JSON"

# Theme names in family_variant format
names="$(jq -r '.families | to_entries[] | .key as $family | .value.variants | keys[]
  | "\($family)_\(.)"' "$THEMES_JSON")" || stop "cannot read $THEMES_JSON"
[[ -n "$names" ]] || stop "no themes in $THEMES_JSON"
EXPECTED_THEMES=("${(f)names}")
# The mode of each theme as JSON, null where it has none
modes="$(jq -r '.families | to_entries[] | .key as $family | .value.variants | to_entries[]
  | "\($family)_\(.key)", (.value.mode? // null | tojson)' "$THEMES_JSON")" \
  || stop "cannot read $THEMES_JSON"
typeset -A THEME_MODES=("${(f)modes}")
names="$(get_color_names)" || stop "no colors in $SCRIPT_DIR/templates"
COLOR_NAMES=("${(f)names}")

echo -e "${GREEN}[OK]${NC} themes.json found at $THEMES_JSON"
echo -e "     Families: ${CYAN}${#${(u)EXPECTED_THEMES[@]%%_*}}${NC}," \
  "Total variants: ${CYAN}${#EXPECTED_THEMES}${NC}"
echo ""

# Counters for validation summary statistics
INVALID_THEMES=0
MISSING_THEMES=0
VALID_THEMES=()

echo "Checking theme directories..."
echo "-----------------------------"

for theme_name in "${EXPECTED_THEMES[@]}"; do
  theme_dir="$(get_theme_path "$theme_name")"

  if [[ ! -d "$theme_dir" ]]; then
    echo -e "${RED}[MISSING]${NC} $theme_name - directory not found"
    MISSING_THEMES=$((MISSING_THEMES + 1))
    continue
  fi

  problems="$(
    find_entry_problems "$theme_name"
    find_problems "$theme_dir" "${COLOR_NAMES[@]}"
  )"
  if [[ -z "$problems" ]]; then
    echo -e "${GREEN}[OK]${NC} $theme_name"
    VALID_THEMES+=("$theme_name")
  else
    echo -e "${RED}[INVALID]${NC} $theme_name"
    INVALID_THEMES=$((INVALID_THEMES + 1))
    print -r -- "${RED}       - ${problems//$'\n'/$'\n'       - }${NC}"
  fi
done

# Without an entry in themes.json, a theme is in no list and has no light or dark mode
echo ""
echo "Checking for orphaned theme directories..."
echo "-------------------------------------------"
ORPHANED=0
for theme_dir in "$SCRIPT_DIR"/*/*(N/); do
  if (( ! ${EXPECTED_THEMES[(Ie)${theme_dir:h:t}_${theme_dir:t}]} )); then
    echo -e "${RED}[ORPHAN]${NC} ${theme_dir:h:t}/${theme_dir:t} - not in themes.json"
    ORPHANED=$((ORPHANED + 1))
  fi
done

if [[ $ORPHANED -eq 0 ]]; then
  echo -e "${GREEN}[OK]${NC} No orphaned directories"
fi

echo ""
echo "Checking the contrast of text..."
echo "--------------------------------"
UNREADABLE=false
if ! command -v nvim &>/dev/null; then
  echo -e "${YELLOW}[WARN]${NC} Contrast not checked: nvim is not installed"
elif check_contrast "${VALID_THEMES[@]}"; then
  echo -e "${GREEN}[OK]${NC} All text is readable"
else
  echo -e "${RED}[ERROR]${NC} The themes above have text that is hard to read"
  UNREADABLE=true
fi

# Print a line of the summary, in red when it counts problems
# Usage: summary_line <label> <number of problems>
summary_line() {
  local color="$GREEN"
  [[ $2 -eq 0 ]] || color="$RED"
  echo -e "  $1 ${color}$2${NC}"
}

# Display validation summary
echo ""
echo "===================================="
echo "Summary:"
echo "  Total themes in JSON: ${#EXPECTED_THEMES}"
echo -e "  Valid themes:         ${GREEN}${#VALID_THEMES}${NC}"
summary_line "Invalid themes:      " "$INVALID_THEMES"
summary_line "Missing directories: " "$MISSING_THEMES"
summary_line "Orphaned directories:" "$ORPHANED"

# Verify active theme config files are in place
echo ""
echo "Checking theme config files..."
if [[ -f "$HOME/.config/alacritty/theme.toml" ]]; then
  echo -e "  ${GREEN}[OK]${NC} Alacritty theme.toml exists"
else
  echo -e "  ${YELLOW}[WARN]${NC} No Alacritty theme file"
fi

if [[ -f "$HOME/.config/tmux/theme.conf" ]]; then
  echo -e "  ${GREEN}[OK]${NC} Tmux theme.conf exists"
else
  echo -e "  ${YELLOW}[WARN]${NC} No Tmux theme file"
fi

# Exit with status code indicating validation results
echo ""
if (( INVALID_THEMES || MISSING_THEMES || ORPHANED )) || [[ "$UNREADABLE" == true ]]; then
  echo -e "${RED}Validation failed. Some themes need attention.${NC}"
  exit 1
fi
echo -e "${GREEN}All themes validated successfully!${NC}"
