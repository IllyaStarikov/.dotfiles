#!/bin/sh
# bootstrap.sh - Install what install.sh needs to start, then run it
#
# DESCRIPTION:
#   install.sh is a zsh script that reads its package lists with jq. A fresh Linux system
#   has neither. This script needs only a POSIX shell and passes all its arguments on.
#
# USAGE:
#   ./bootstrap.sh [install.sh options]
#
#   ./bootstrap.sh          # Full installation
#   ./bootstrap.sh --core   # Core packages only

set -eu

as_root() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  else
    sudo "$@"
  fi
}

missing=""
for tool in zsh git curl jq; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done

if [ -n "$missing" ]; then
  echo "Installing:$missing"
  # $missing is a list of words, so it must stay unquoted.
  # shellcheck disable=SC2086
  if command -v apt-get >/dev/null 2>&1; then
    as_root apt-get update
    as_root apt-get install -y $missing
  elif command -v dnf >/dev/null 2>&1; then
    as_root dnf install -y $missing
  elif command -v pacman >/dev/null 2>&1; then
    as_root pacman -Syu --noconfirm --needed $missing
  else
    echo "Install these first, then run this script again:$missing" >&2
    exit 1
  fi
fi

exec zsh "$(dirname "$0")/install.sh" "$@"
