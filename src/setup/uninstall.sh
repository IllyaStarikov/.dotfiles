#!/usr/bin/env zsh
# uninstall.sh - Remove dotfile symlinks and optionally restore backups
#
# DESCRIPTION:
#   Removes symbolic links created by symlinks.sh. Only removes symlinks
#   that point to the dotfiles repository. With --full it then deletes the
#   repository itself.
#   Based on Google Shell Style Guide: https://google.github.io/styleguide/shellguide.html
#
# USAGE:
#   ./uninstall.sh [OPTIONS]
#
#   ./uninstall.sh             # Remove symlinks only
#   ./uninstall.sh --restore   # Remove symlinks and restore from backup
#   ./uninstall.sh --purge     # Remove symlinks and generated files
#   ./uninstall.sh --full      # Remove symlinks and delete the repository
#   ./uninstall.sh --dry-run   # Preview what would be removed
#
# OPTIONS:
#   --dry-run   Show what would be done without making changes
#   --restore   After removing symlinks, restore the newest backup of each file
#   --purge     Also delete the generated files listed below
#   --full      Also delete the repository, with the private repo nested in it.
#               Stops if either has uncommitted, stashed or unpushed work, and
#               asks for confirmation
#   --yes       Do not ask for confirmation (needed when there is no terminal)
#   --force     Let --full delete work that exists nowhere else
#   --help      Show this help message
#
# SYMLINKS REMOVED:
#   Shell:     ~/.zshrc, ~/.zshenv, ~/.tmux.conf
#   Editor:    ~/.config/nvim/
#   Terminal:  ~/.config/alacritty/, ~/.config/wezterm/, ~/.config/kitty/
#   Desktop:   ~/.config/i3/config
#   Git:       ~/.gitconfig, ~/.gitignore, ~/.gitmessage
#   Tools:     ~/.ripgreprc, ~/.editorconfig
#   Language:  ~/.clang-format, ~/.latexmkrc, ~/.markdownlintrc, ~/.ruff.toml,
#              ~/.isort.cfg, ~/.config/black, ~/.config/clangd/ (on macOS
#              ~/Library/Preferences/clangd/)
#   Other:     any other link into the repository in ~, ~/.local/bin, ~/.config or a
#              directory directly below ~/.config: scripts, and links that only an
#              older version of symlinks.sh made
#
# GENERATED FILES (kept and listed; deleted with --purge):
#   Theme:     ~/.config/starship.toml, ~/.config/alacritty/theme.toml and
#              ~/.config/tmux/theme.conf if the theme switcher wrote them,
#              ~/.config/theme/current-theme.sh, ~/.dotfiles-theme-backups
#   Caches:    ~/.cache/theme, ~/.cache/zsh, ~/.cache/nvim/colors
#   Setup:     ~/.local/state/dotfiles (logs of install.sh), and from older versions
#              ~/.dotfiles-setup-*.log and ~/.dotfiles-cleanup-backups
#
# SAFETY:
#   - Only removes symlinks pointing to dotfiles repository
#   - Verifies symlink targets before removal
#   - Never deletes files or directories, except the repository with --full and
#     generated files with --purge
#   - Never overwrites an existing file when restoring; backups are kept

set -uo pipefail

# Configuration
readonly SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"
# Captured at file scope: inside a zsh function $0 is the FUNCTION name
# (FUNCTION_ARGZERO); show_help's `head "$0"` used to fail with
# "head: show_help: No such file or directory".
readonly SCRIPT_PATH="${0:A}"
readonly DOTFILES_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly BACKUP_DIR="$HOME/.dotfiles.backups"

# Load library (provides colors: $RED, $GREEN, $YELLOW, $BLUE, $NC)
source "${DOTFILES_DIR}/src/lib/init.zsh"

# Flags
DRY_RUN=false
RESTORE=false
PURGE=false
FULL=false
ASSUME_YES=false
FORCE=false

# Counters
declare -i removed=0
declare -i skipped=0
declare -i restored=0
declare -i deleted=0
declare -i failed=0

# Every path that remove_link has looked at
typeset -a checked_links=()

# Generated files that exist, filled by find_generated_files
typeset -a generated=()

# Utility functions
info() { echo -e "${GREEN}[✓]${NC} $1"; }
warn() { echo -e "${YELLOW}[⚠]${NC} $1"; }
error() { echo -e "${RED}[✗]${NC} $1" >&2; }
dry() { echo -e "${BLUE}[DRY]${NC} $1"; }

# Show help message
show_help() {
  awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$SCRIPT_PATH"
  exit 0
}

# Remove a symlink if it points to dotfiles
# Args:
#   $1 - Path to potential symlink
# Returns: 0 on success, 1 if skipped
remove_link() {
  local target="$1"
  checked_links+=("$target")

  # Skip if doesn't exist
  if [[ ! -e "$target" && ! -L "$target" ]]; then
    return 1
  fi

  # Skip if not a symlink
  if [[ ! -L "$target" ]]; then
    warn "Not a symlink (skipping): $target"
    ((skipped += 1))
    return 1
  fi

  # Get symlink target
  local link_target
  link_target="$(readlink "$target")"

  # Only remove if it points to our dotfiles
  if [[ "$link_target" != "$DOTFILES_DIR"/* ]]; then
    warn "Not a dotfiles symlink (skipping): $target -> $link_target"
    ((skipped += 1))
    return 1
  fi

  # Remove the symlink
  if $DRY_RUN; then
    dry "Would remove: $target -> $link_target"
    ((removed += 1))
  elif rm -f "$target"; then
    info "Removed: $target"
    ((removed += 1))
  else
    error "Failed to remove: $target"
    ((failed += 1))
    return 1
  fi
}

# Remove the links into the repository that were not named one by one. Looks where
# symlinks.sh makes links. The / qualifier leaves out links to directories, so the
# search does not go on inside the repository.
remove_remaining_links() {
  local dir link
  for dir in "$HOME" "$HOME/.local/bin" "$HOME/.config" "$HOME/.config"/*(ND/); do
    for link in "$dir"/*(ND@); do
      ((${checked_links[(Ie)$link]})) && continue
      [[ "$(readlink "$link")" == "$DOTFILES_DIR"/* ]] && remove_link "$link"
    done
  done
}

# Fill `generated` with what the setup, the theme switcher and the shell wrote.
find_generated_files() {
  local config="${XDG_CONFIG_HOME:-$HOME/.config}"
  local cache="${XDG_CACHE_HOME:-$HOME/.cache}"
  local state="${XDG_STATE_HOME:-$HOME/.local/state}"
  local file
  local -a found=()

  # The theme switcher marks these; a file without the mark is the user's own.
  for file in "$config"/{starship.toml,alacritty/theme.toml,tmux/theme.conf}; do
    grep -qs "Generated from template" "$file" && found+=("$file")
  done
  found+=(
    "$config/theme/current-theme.sh"
    "$cache"/{theme,zsh,nvim/colors}
    "$state/dotfiles" # the logs of install.sh
    "$HOME/.dotfiles-theme-backups"
    "$HOME/.dotfiles-cleanup-backups" # made by older versions of update.sh
    "$HOME"/.dotfiles-setup-*.log(N) # made by older versions of install.sh
  )

  generated=()
  for file in "$found[@]"; do
    # A path that leads into the repository is not a separate file, and one that holds the
    # repository is not only generated.
    [[ -e "$file" && "${file:A}" != "${DOTFILES_DIR:A}"/* \
      && "${DOTFILES_DIR:A}/" != "${file:A}"/* ]] && generated+=("$file")
  done
}

delete_generated_files() {
  local file
  echo "Deleting generated files..."
  for file in "$generated[@]"; do
    if $DRY_RUN; then
      dry "Would delete: $file"
      ((deleted += 1))
    elif rm -rf "$file"; then
      info "Deleted: $file"
      ((deleted += 1))
    else
      error "Failed to delete: $file"
      ((failed += 1))
    fi
  done
}

# Name the generated files, with one line for the logs that older versions of install.sh
# piled up.
print_generated_files() {
  local -a logs=("${(@M)generated:#$HOME/.dotfiles-setup-*.log}")
  local -a lines=("$generated[@]")
  if ((${#logs[@]} > 1)); then
    lines=("${(@)generated:#$HOME/.dotfiles-setup-*.log}"
      "$HOME/.dotfiles-setup-*.log (${#logs[@]} files)")
  fi
  echo "   Left in place (generated files, use --purge to delete them):"
  printf '     %s\n' "$lines[@]"
}

# Find where an entry of a flat backup came from. Backups without a .manifest
# hold every entry under its base name.
# Args:
#   $1 - Base name of the entry
# Returns: 0 with the original path in REPLY, 1 if the entry has no known origin
flat_backup_target() {
  case "$1" in
    nvim | wezterm | kitty | tmuxinator | starship.toml) REPLY="$HOME/.config/$1" ;;
    alacritty.toml) REPLY="$HOME/.config/alacritty/alacritty.toml" ;;
    # On macOS too: the versions that made these backups linked it here everywhere.
    config.yaml) REPLY="$HOME/.config/clangd/config.yaml" ;;
    config) REPLY="$HOME/.config/i3/config" ;;
    .* | pyproject.toml) REPLY="$HOME/$1" ;;
    *)
      [[ -e "$DOTFILES_DIR/src/scripts/$1" ]] || return 1
      REPLY="$HOME/.local/bin/$1"
      ;;
  esac
}

# Tell whether a real run would have removed a path before it restores backups.
# Args:
#   $1 - Path
is_removed_by_real_run() {
  [[ "$(readlink "$1")" == "$DOTFILES_DIR"/* ]] && return 0
  $PURGE && ((${generated[(Ie)$1]}))
}

# Copy one backup entry to its original path, unless a newer backup already
# supplied that path. Uses the `seen` table of restore_backup.
# Args:
#   $1 - Backup entry
#   $2 - Original path
restore_entry() {
  local entry="$1"
  local target="$2"

  [[ -e "$entry" || -L "$entry" ]] || return 0
  [[ -z "${seen[$target]:-}" ]] || return 0
  # A link into this repository is not an original; an older backup may have it.
  [[ -L "$entry" && "$(readlink "$entry")" == "$DOTFILES_DIR"/* ]] && return 0
  seen[$target]=1

  if [[ -e "$target" || -L "$target" ]]; then
    if ! $DRY_RUN || ! is_removed_by_real_run "$target"; then
      warn "Already exists, not restored: $target (backup: $entry)"
      ((skipped += 1))
      return 0
    fi
  fi

  if $DRY_RUN; then
    dry "Would restore: $target (from $entry)"
    ((restored += 1))
  elif mkdir -p "${target:h}" && cp -RPp "$entry" "$target"; then
    info "Restored: $target"
    ((restored += 1))
  else
    error "Failed to restore: $target (backup: $entry)"
    ((failed += 1))
  fi
}

# Restore the newest backup of each file. symlinks.sh backs up only what that
# run displaced, so the originals are spread over several backup directories.
restore_backup() {
  local -a backups=("$BACKUP_DIR"/*(N/On))
  if ((${#backups[@]} == 0)); then
    warn "No backups found in $BACKUP_DIR"
    return 0
  fi

  echo ""
  info "Restoring from backups in $BACKUP_DIR"

  local -A seen=()
  local backup entry rel
  for backup in "${backups[@]}"; do
    if [[ -f "$backup/.manifest" ]]; then
      # One path per line: relative to HOME, or absolute if it was elsewhere.
      while IFS= read -r rel; do
        if [[ "$rel" == /* ]]; then
          restore_entry "$backup$rel" "$rel"
        else
          restore_entry "$backup/$rel" "$HOME/$rel"
        fi
      done <"$backup/.manifest"
      continue
    fi
    for entry in "$backup"/*(DN); do
      # Notes about an old Neovim link, not a config that can be put back.
      [[ "${entry:t}" == nvim-symlink(s|-target)-* ]] && continue
      if flat_backup_target "${entry:t}"; then
        restore_entry "$entry" "$REPLY"
      else
        warn "Unknown original location, not restored: $entry"
        ((skipped += 1))
      fi
    done
  done
}

# Print a heading and the first lines of a list, or nothing for an empty list.
# Args:
#   $1 - Heading
#   $2 - Newline-separated list
print_excerpt() {
  local -a lines=("${(@f)2}")
  [[ -n "$2" ]] || return 0
  echo "  $1 (${#lines[@]}):"
  printf '    %s\n' "${(@)lines[1,10]}"
  if ((${#lines[@]} > 10)); then
    echo "    ..."
  fi
}

# Print the work in a git checkout that exists nowhere else. Prints a reason if
# git cannot tell, so that empty output always means nothing would be lost.
# Args:
#   $1 - Directory of the checkout
unsaved_work() {
  local repo="$1"
  local changes stashes commits

  if [[ ! -e "$repo/.git" ]]; then
    echo "  not a git checkout, so local changes cannot be detected"
  elif changes="$(git -C "$repo" status --porcelain --untracked-files=normal \
    --ignore-submodules=none 2>/dev/null)" \
    && stashes="$(git -C "$repo" stash list 2>/dev/null)" \
    && commits="$(git -C "$repo" rev-list --oneline HEAD --branches \
      --not --remotes 2>/dev/null)"; then
    print_excerpt "Uncommitted changes" "$changes"
    print_excerpt "Stashes" "$stashes"
    print_excerpt "Commits that are on no remote" "$commits"
  else
    echo "  git could not read this checkout, so local changes cannot be detected"
  fi
}

# Decide whether --full may delete the repository. Runs before anything is
# removed, so that a refusal leaves the machine as it was.
# Returns: 0 to go ahead, 1 to stop
confirm_full_removal() {
  local repo work answer=""
  local unsaved=false

  for repo in "$DOTFILES_DIR" "$DOTFILES_DIR/.dotfiles.private"; do
    [[ -d "$repo" ]] || continue
    work="$(unsaved_work "$repo")"
    [[ -n "$work" ]] || continue
    unsaved=true
    warn "Deleting $repo would lose:"
    print -r -- "$work"
  done

  if $unsaved && ! $FORCE; then
    if $DRY_RUN; then
      warn "--full would stop here. Save this work first, or add --force to lose it."
    else
      error "Nothing was removed. Save this work first, or add --force to lose it."
      return 1
    fi
  fi

  if $DRY_RUN || $ASSUME_YES; then
    return 0
  fi
  if [[ ! -t 0 ]]; then
    error "Nothing was removed. --full asks for confirmation; without a terminal, add --yes."
    return 1
  fi
  printf 'This deletes %s. Type %s to confirm: ' "$DOTFILES_DIR" "${DOTFILES_DIR:t}"
  read -r answer
  if [[ "$answer" != "${DOTFILES_DIR:t}" ]]; then
    error "Not confirmed. Nothing was removed."
    return 1
  fi
}

# Main execution
main() {
  # Parse arguments
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run) DRY_RUN=true ;;
      --restore) RESTORE=true ;;
      --purge) PURGE=true ;;
      --full) FULL=true ;;
      --yes) ASSUME_YES=true ;;
      --force) FORCE=true ;;
      --help | -h) show_help ;;
      *)
        error "Unknown option: $1"
        echo "Use --help for usage information"
        exit 1
        ;;
    esac
    shift
  done

  echo "════════════════════════════════════════════════════════════════════"
  echo "       🗑️  Uninstalling Dotfiles"
  if $DRY_RUN; then
    echo "       (DRY RUN - no changes will be made)"
  fi
  echo "════════════════════════════════════════════════════════════════════"
  echo ""

  info "Dotfiles directory: $DOTFILES_DIR"
  echo ""

  if $FULL; then
    confirm_full_removal || exit 1
    echo ""
  fi

  # Remove shell config symlinks
  echo "Removing shell configurations..."
  remove_link "$HOME/.zshrc"
  remove_link "$HOME/.zshenv"
  remove_link "$HOME/.tmux.conf"
  echo ""

  # Remove git config symlinks
  echo "Removing git configurations..."
  remove_link "$HOME/.gitconfig"
  remove_link "$HOME/.gitignore"
  remove_link "$HOME/.gitmessage"
  echo ""

  # Remove editor/terminal config symlinks
  echo "Removing editor and terminal configurations..."
  remove_link "$HOME/.config/nvim"
  remove_link "$HOME/.config/alacritty/alacritty.toml"
  remove_link "$HOME/.config/wezterm"
  remove_link "$HOME/.config/kitty"
  remove_link "$HOME/.config/i3/config"
  echo ""

  # Remove tool config symlinks
  echo "Removing tool configurations..."
  remove_link "$HOME/.ripgreprc"
  remove_link "$HOME/.editorconfig"
  remove_link "$HOME/.latexmkrc"
  remove_link "$HOME/.clang-format"
  remove_link "$HOME/.config/clangd/config.yaml"
  remove_link "$HOME/Library/Preferences/clangd/config.yaml"
  remove_link "$HOME/.markdownlintrc"
  remove_link "$HOME/.ruff.toml"
  remove_link "$HOME/.isort.cfg"
  remove_link "${XDG_CONFIG_HOME:-$HOME/.config}/black"
  echo ""

  echo "Removing scripts and other links into the repository..."
  remove_remaining_links
  echo ""

  # Before the backups are restored: a generated file can be in the way of one.
  find_generated_files
  if $PURGE; then
    delete_generated_files
    echo ""
  fi

  # Restore from backup if requested
  if $RESTORE; then
    restore_backup
  fi

  # Remove dotfiles directory if --full, unless something above still needs it
  if $FULL; then
    echo ""
    if $DRY_RUN; then
      dry "Would remove directory: $DOTFILES_DIR"
    elif ((failed > 0)); then
      error "Not removing $DOTFILES_DIR because of the failures above"
    else
      warn "Removing dotfiles directory: $DOTFILES_DIR"
      if rm -rf "$DOTFILES_DIR"; then
        info "Removed: $DOTFILES_DIR"
      else
        error "Failed to remove: $DOTFILES_DIR"
        ((failed += 1))
      fi
    fi
  fi

  # Summary
  echo ""
  echo "════════════════════════════════════════════════════════════════════"
  echo "✨ Uninstall Summary:"
  echo "   Removed: $removed symlinks"
  echo "   Skipped: $skipped"
  if $RESTORE; then
    echo "   Restored: $restored"
  fi
  if $PURGE; then
    echo "   Deleted: $deleted generated"
  fi
  echo "   Failed: $failed"
  if $DRY_RUN; then
    echo ""
    echo "   This was a dry run. Use without --dry-run to apply changes."
  fi
  if [[ -d "$BACKUP_DIR" ]] && ! $RESTORE; then
    echo ""
    echo "   Backups available at: $BACKUP_DIR"
    echo "   Use --restore to put the newest backup of each file back"
  fi
  if ! $PURGE && ((${#generated[@]} > 0)); then
    echo ""
    print_generated_files
  fi
  echo "════════════════════════════════════════════════════════════════════"

  ((failed == 0))
}

main "$@"
