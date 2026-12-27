#!/usr/bin/env bash
#
# Install the dotfiles from a release archive. release.yml puts this script into its root.
#
# Usage: install.sh
#
# Copies the archive to ~/.dotfiles, or to $DOTFILES_DIR, and links the configuration files from
# there. What was at that place is moved to <place>.backup.<time>. If the archive was unpacked at
# that place, it stays as it is and only the links are made.

set -euo pipefail

source_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
target="${DOTFILES_DIR:-$HOME/.dotfiles}"
links=src/setup/symlinks.sh

if [[ ! -f "$source_dir/$links" ]]; then
  echo "$source_dir is not a complete release: $links is missing" >&2
  exit 1
fi

if [[ "$source_dir" -ef "$target" ]]; then
  echo "Installing in place: $target"
else
  echo "Installing to: $target"
  # Copy first and swap then: the archive may be inside the directory that is replaced, and a
  # copy that fails must not cost the old files.
  copy="$target.new.$$"
  trap 'rm -rf "$copy"' EXIT
  mkdir -p "$copy"
  cp -R "$source_dir/." "$copy/"
  if [[ -e "$target" || -L "$target" ]]; then
    backup="$target.backup.$(date +%Y%m%d_%H%M%S)"
    mv "$target" "$backup"
    echo "Moved what was there to: $backup"
  fi
  mv "$copy" "$target"
fi

if ! command -v zsh >/dev/null; then
  echo "zsh is not installed, so the links are missing. Install it and run:" >&2
  echo "  zsh $target/$links" >&2
  exit 1
fi
zsh "$target/$links"

echo
echo "Installation complete. Next steps:"
echo "  1. Restart your terminal"
echo "  2. Run 'nvim' to install its plugins"
echo "  3. Run 'theme' to choose a theme"
