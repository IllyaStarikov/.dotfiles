#!/usr/bin/env zsh
# init.zsh - Unified entry point for the ZSH library
#
# DESCRIPTION:
#   Single-line sourcing for all dotfiles scripts. Auto-detects DOTFILES
#   directory and loads core modules (colors, utils, logging, die).
#
# USAGE:
#   source "${0:A:h:h}/lib/init.zsh"    # From src/scripts/ or src/setup/
#   source "$DOTFILES/src/lib/init.zsh" # If DOTFILES is set
#
#   The modules, and the config/ files they read, come from the checkout that
#   holds this file. $DOTFILES does not redirect them: interactive shells export
#   it for ~/.dotfiles, and a script in another checkout must run its own library.
#
# LOADED MODULES:
#   - colors   : Terminal colors, styles, and colorize()
#   - utils    : Command checks and OS detection
#   - logging  : Structured logging with levels
#   - die      : Error handling and exit functions

# Default DOTFILES to this checkout: the file is at src/lib/init.zsh, so the root
# is three levels up.
export DOTFILES="${DOTFILES:-${0:A:h:h:h}}"

# Verify DOTFILES exists
if [[ ! -d "$DOTFILES" ]]; then
  echo "ERROR: DOTFILES directory not found: $DOTFILES" >&2
  return 1
fi

# Source the library loader
source "${0:A:h}/lib.zsh" || {
  echo "ERROR: Failed to load lib.zsh" >&2
  return 1
}

# Load core modules
lib_load_core
