#!/usr/bin/env zsh
# regenerate-all.sh - Regenerate all theme configs from templates
#
# USAGE:
#   regenerate-all.sh          # Regenerate all themes
#   regenerate-all.sh --check  # List themes whose committed files differ from
#                              # what the generator writes; changes nothing
#
# EXIT STATUS:
#   0  everything was regenerated, or --check found no differences
#   1  a theme failed to generate, or --check found differences
#   2  unknown argument

set -eo pipefail

SCRIPT_DIR="${0:A:h}"
GENERATE_SCRIPT="$SCRIPT_DIR/generate-theme.sh"

# Check if generate script exists
if [[ ! -x "$GENERATE_SCRIPT" ]]; then
  echo "Error: generate-theme.sh not found or not executable" >&2
  exit 1
fi

# The files generate-theme.sh writes into each theme directory
readonly GENERATED_FILES=(
  tmux.conf
  alacritty.toml
  kitty.conf
  wezterm.lua
  colors.sh
  starship.toml
)

# Regenerate one theme in place. Failures print the generator's own message.
regenerate_theme() {
  local theme="$1" output

  echo -n "Regenerating $theme... "
  if output=$("$GENERATE_SCRIPT" "${theme:h}" "${theme:t}" 2>&1 >/dev/null); then
    echo "OK"
  else
    echo "FAILED"
    [[ -n "$output" ]] && print -r -- "$output" >&2
    return 1
  fi
}

# Generate one theme into a scratch directory and compare it with the files in
# the repository. The generator also writes Neovim's colorscheme to the cache
# directory, so that is redirected as well. Prints nothing when they agree.
check_theme() {
  local theme="$1" scratch="$2" output file

  if ! output=$(THEME_OUT_DIR="$scratch/$theme" XDG_CACHE_HOME="$scratch/cache" \
    "$GENERATE_SCRIPT" "${theme:h}" "${theme:t}" 2>&1 >/dev/null); then
    print -r -- "$theme: generation failed${output:+: $output}"
    return
  fi

  for file in "${GENERATED_FILES[@]}"; do
    if ! cmp -s "$scratch/$theme/$file" "$SCRIPT_DIR/$theme/$file"; then
      print -r -- "$theme"
      return
    fi
  done
}

# Check every theme, a few at a time, and print the ones that differ.
check_all() {
  local scratch theme report rc=0
  local -i started=0
  scratch=$(mktemp -d)

  {
    for theme in "$@"; do
      check_theme "$theme" "$scratch" >"$scratch/${theme/\//_}.report" 2>&1 &
      started+=1
      (( started % 8 )) || wait
    done
    wait

    for report in "$scratch"/*.report(NL+0); do
      cat "$report"
      rc=1
    done
  } always {
    rm -rf "$scratch"
  }
  return $rc
}

regenerate_all() {
  local theme
  local -i count=0 errors=0

  for theme in "$@"; do
    if regenerate_theme "$theme"; then
      count+=1
    else
      errors+=1
    fi
  done

  echo ""
  echo "Regenerated $count themes ($errors errors)"
  (( errors == 0 ))
}

main() {
  if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--check" ) ]]; then
    echo "Usage: regenerate-all.sh [--check]" >&2
    return 2
  fi

  local -a themes
  themes=("$SCRIPT_DIR"/*/*/colors.json(N:h))
  themes=("${themes[@]#$SCRIPT_DIR/}")

  if [[ $# -eq 1 ]]; then
    check_all "${themes[@]}"
  else
    regenerate_all "${themes[@]}"
  fi
}

main "$@"
