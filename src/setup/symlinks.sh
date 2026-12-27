#!/usr/bin/env zsh
# symlinks.sh - Create and manage dotfile symbolic links
#
# DESCRIPTION:
#   Creates symbolic links from dotfiles repository to proper system locations.
#   Backs up existing files before replacing. Safe to run multiple times.
#   Based on Google Shell Style Guide: https://google.github.io/styleguide/shellguide.html
#
# USAGE:
#   ./symlinks.sh [OPTIONS]
#
#   ./symlinks.sh           # Create all symlinks
#   ./symlinks.sh --dry-run # Preview changes without applying
#
# OPTIONS:
#   --dry-run  - Show what would be done without making changes
#   --verbose  - Show detailed output for each operation
#   --force    - Accepted for compatibility. Changes nothing: the script never
#                asks, and always backs up what it replaces
#
# SYMLINKS CREATED:
#   Shell:     ~/.zshrc, ~/.zshenv
#   Editor:    ~/.config/nvim/
#   Terminal:  ~/.config/alacritty/, ~/.config/wezterm/, ~/.config/kitty/, ~/.tmux.conf
#   Git:       ~/.gitconfig, ~/.gitignore, ~/.gitmessage
#   Tools:     ~/.ripgreprc, ~/.editorconfig (starship.toml is owned by the theme switcher)
#   Language:  ~/.clang-format, ~/.latexmkrc, ~/.markdownlintrc, ~/.ruff.toml,
#              ~/.isort.cfg, ~/.config/black, ~/.config/clangd/ (on macOS
#              ~/Library/Preferences/clangd/)
#   Scripts:   ~/.local/bin/* (every command in src/scripts)
#
# SYMLINKS REMOVED:
#   Links into this repository, next to the ones above, that lead nowhere or that
#   only an earlier version made.
#
# BACKUP:
#   Existing files backed up to: ~/.dotfiles.backups/YYYYMMDD_HHMMSS/,
#   at the path they had below the home directory. uninstall.sh --restore puts
#   them back.
#
# EXAMPLES:
#   ./symlinks.sh                  # Create or repair the links
#   ./symlinks.sh --dry-run        # Preview mode
#
# SAFETY:
#   - Backs up existing files before replacing
#   - Checks if symlinks already point to correct location
#   - Reports all actions taken; exits 1 if any link could not be made
#   - Warns if git cannot sign commits here, which would make every commit fail

set -uo pipefail # Don't exit on error, continue creating other symlinks

# Configuration
readonly SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"
readonly DOTFILES_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
BACKUP_DIR="$HOME/.dotfiles.backups/$(date +%Y%m%d_%H%M%S)"
# Two runs in the same second must not overwrite each other's backups.
while [[ -e "$BACKUP_DIR" ]]; do BACKUP_DIR+="_"; done
readonly BACKUP_DIR

# Load library (provides colors: $RED, $GREEN, $YELLOW, $NC)
source "${DOTFILES_DIR}/src/lib/init.zsh"

# Flags
DRY_RUN=false

# Parse arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=true ;;
    --force) ;; # nothing to do, see the header
    --verbose) set -x ;;
    --help | -h)
      awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      echo "Use --help for usage information" >&2
      exit 1
      ;;
  esac
  shift
done

# Counters
declare -i created=0
declare -i skipped=0
declare -i backed_up=0
declare -i removed=0
declare -i failed=0

# The path of every link this script makes, filled by create_link
typeset -a link_paths=()

# Utility functions for colored output
# Provide consistent user feedback across all operations
info() { echo -e "${GREEN}[✓]${NC} $1"; }
warn() { echo -e "${YELLOW}[⚠]${NC} $1"; }
error() { echo -e "${RED}[✗]${NC} $1" >&2; }

# Create symlink with atomic backup to prevent data loss. A link that is already
# correct is left alone: removing it first would leave the machine without that
# config if the script were interrupted.
# Args:
#   $1 - Source file path (must exist)
#   $2 - Target symlink path
#   $3 - Human-readable name for logging
# Returns: 0 on success, 1 on failure
create_link() {
  local source="$1"
  local target="$2"
  local name="$3"
  link_paths+=("$target")

  echo "  Attempting to link: $name"
  echo "    From: $source"
  echo "    To:   $target"

  # Validate source file exists before proceeding
  if [[ ! -e "$source" ]]; then
    error "    ✗ Source not found: $source"
    ((failed++))
    return 1
  fi

  # If target already exists
  if [[ -e "$target" || -L "$target" ]]; then
    # Skip if symlink already points to correct location
    if [[ -L "$target" ]] && [[ "$(readlink "$target")" == "$source" ]]; then
      info "    ✓ Already linked correctly (skipping)"
      ((skipped++))
      return 0
    fi

    if $DRY_RUN; then
      warn "    [DRY RUN] Would backup and replace: $target"
      ((created++))
      return 0
    fi

    # Keep the path below HOME, and record it in the manifest: uninstall.sh
    # --restore reads the original locations from there.
    local rel="${target#$HOME/}"
    local backup="$BACKUP_DIR/$rel"
    if ! { mkdir -p "${backup:h}" && mv "$target" "$backup"; } 2>/dev/null; then
      error "    ✗ Failed to backup existing file to $backup"
      ((failed++))
      return 1
    fi
    print -r -- "$rel" >>"$BACKUP_DIR/.manifest"
    warn "    ⚠ Backed up existing file to $backup"
    ((backed_up++))
  fi

  if $DRY_RUN; then
    info "    [DRY RUN] Would link: $source -> $target"
    ((created++))
    return 0
  fi

  # Ensure parent directory exists for target symlink
  mkdir -p "$(dirname "$target")" 2>/dev/null || {
    error "    ✗ Failed to create parent directory: $(dirname "$target")"
    ((failed++))
    return 1
  }

  # Create symlink with force flag to overwrite existing links
  if ln -sf "$source" "$target" 2>/dev/null; then
    info "    ✓ Successfully linked"
    ((created++))
  else
    error "    ✗ Failed to create symlink from $source to $target"
    ((failed++))
    return 1
  fi
  echo "" # Add spacing between items
}

# Tell whether a link into the repository has no use any more.
# Args:
#   $1 - Link path
#   $2 - What it points to
# Returns: 0 if it can go
is_stale_link() {
  local link="$1" source="$2"

  [[ -e "$link" ]] || return 0
  case "$source" in
    # Not a command
    "$DOTFILES_DIR"/src/scripts/*)
      [[ "$link" == "$HOME/.local/bin"/* && ( ! -x "$link" || "$source" == *.md ) ]]
      ;;
    # A pyproject.toml in HOME makes uv treat every directory below it as part of
    # one project, with its virtual environment in ~/.venv.
    "$DOTFILES_DIR/src/language/pyproject.toml") [[ "$link" == "$HOME/pyproject.toml" ]] ;;
    # markdownlint reads this name only in the current directory.
    "$DOTFILES_DIR/src/language/markdownlint.json") [[ "$link" == "$HOME/.markdownlint.json" ]] ;;
    # Where this link is in use, on Linux, it is one of those made above.
    "$DOTFILES_DIR/src/language/clangd_config.yaml")
      [[ "$link" == "$HOME/.config/clangd/config.yaml" ]]
      ;;
    *) return 1 ;;
  esac
}

# Remove stale links from the directories that hold the links made above, or that
# held one before. Links into the private repository are left to its own setup.
remove_stale_links() {
  local dir link source
  local -aU dirs=("${(@)link_paths:h}" "$HOME/.config/clangd")
  for dir in "$dirs[@]"; do
    for link in "$dir"/*(ND@); do
      ((${link_paths[(Ie)$link]})) && continue
      source="$(readlink "$link")"
      [[ "$source" == "$DOTFILES_DIR"/* ]] || continue
      [[ "$source" != "$DOTFILES_DIR"/.dotfiles.private/* ]] || continue
      is_stale_link "$link" "$source" || continue

      if $DRY_RUN; then
        warn "    [DRY RUN] Would remove stale link: $link -> $source"
        ((removed++))
      elif rm -f "$link"; then
        info "    ✓ Removed stale link: $link -> $source"
        ((removed++))
      else
        error "    ✗ Failed to remove stale link: $link"
        ((failed++))
      fi
    done
  done
}

# Generate the colorschemes that Neovim loads from its cache, where one is missing
# or older than what it is made from. Neovim does the same for a single one when
# it needs it, so a failure is reported but does not fail the run.
update_colorscheme_cache() {
  local themes="$DOTFILES_DIR/src/theme"
  local generator="$themes/generate-theme.sh"
  local cache="${XDG_CACHE_HOME:-$HOME/.cache}/nvim/colors"
  local family variant cached output
  local -i generated=0 current=0 broken=0

  echo ""
  echo "Updating the Neovim colorscheme cache..."
  while read -r family variant; do
    cached="$cache/${family}_${variant}.lua"
    if [[ -s "$cached" && "$cached" -nt "$generator" \
      && "$cached" -nt "$themes/templates/neovim.lua" \
      && "$cached" -nt "$themes/$family/$variant/colors.json" ]]; then
      ((current++))
    elif output="$("$generator" "$family" "$variant" neovim 2>&1 </dev/null)"; then
      ((generated++))
    else
      warn "    ⚠ No colorscheme for $family $variant: $output"
      ((broken++))
    fi
  done < <(jq -r '.families | to_entries[] | .key as $f
                  | .value.variants | keys[] | "\($f) \(.)"' \
            "$DOTFILES_DIR/config/themes.json")
  echo "   Generated: $generated, up to date: $current, failed: $broken"
}

# The linked git config signs every commit with an SSH key. Say so if this machine
# has no such key, because git then refuses to commit.
warn_if_commits_cannot_be_signed() {
  local key
  # The tracked file, and through it ~/.gitconfig.local: a dry run has no link yet.
  local -a config=(git config --file "$DOTFILES_DIR/src/git/gitconfig" --includes)

  [[ "$("${config[@]}" --type=bool commit.gpgsign 2>/dev/null)" == true ]] || return 0
  [[ "$("${config[@]}" gpg.format 2>/dev/null)" == ssh ]] || return 0
  key="$("${config[@]}" --type=path user.signingkey 2>/dev/null)"
  # The value can also be the key itself, which ssh-agent then holds.
  [[ -n "$key" && "$key" != (key::|ssh-)* && ! -e "$key" ]] || return 0

  echo ""
  warn "Git will refuse to commit: it signs with $key, which does not exist"
  echo "   To sign with another key: $DOTFILES_DIR/src/git/setup-git-signing"
  echo "   To commit without signing: git config --file ~/.gitconfig.local commit.gpgsign false"
}

# Main execution function
# Process all dotfile symlinks in order of dependencies
main() {
  echo "════════════════════════════════════════════════════════════════════"
  echo "       🔗 Creating Dotfile Symlinks"
  if $DRY_RUN; then
    echo "       (DRY RUN - no changes will be made)"
  fi
  echo "════════════════════════════════════════════════════════════════════"
  echo ""

  # Display configuration root for troubleshooting
  # Helps users verify correct repository detection
  info "Dotfiles directory: $DOTFILES_DIR"

  # Core shell and terminal multiplexer configurations
  # Order matters: zshenv loads first, then zshrc
  create_link "$DOTFILES_DIR/src/zsh/zshrc" "$HOME/.zshrc" "Zsh config"
  create_link "$DOTFILES_DIR/src/zsh/zshenv" "$HOME/.zshenv" "Zsh environment"
  create_link "$DOTFILES_DIR/src/tmux.conf" "$HOME/.tmux.conf" "tmux config"

  # Version control configurations
  # gitconfig contains user settings, gitignore provides global exclusions
  create_link "$DOTFILES_DIR/src/git/gitconfig" "$HOME/.gitconfig" "Git config"
  create_link "$DOTFILES_DIR/src/git/gitignore" "$HOME/.gitignore" "Global gitignore"
  create_link "$DOTFILES_DIR/src/git/gitmessage" "$HOME/.gitmessage" "Git commit template"

  # Alacritty
  create_link "$DOTFILES_DIR/src/alacritty.toml" "$HOME/.config/alacritty/alacritty.toml" "Alacritty config"

  # Neovim - the whole directory, which preserves the structure the config needs
  create_link "$DOTFILES_DIR/src/neovim" "$HOME/.config/nvim" "Neovim config (entire directory)"

  # Starship
  # NO starship symlink: the theme switcher owns ~/.config/starship.toml
  # (switch-theme.sh atomically REPLACES that path with the per-theme file on
  # every switch, which used to silently destroy this symlink and re-fight it
  # on every symlinks.sh rerun). src/zsh/starship.toml is the legacy rich
  # prompt config, kept for reference until merged into the theme templates.

  # WezTerm (if exists)
  if [[ -d "$DOTFILES_DIR/src/wezterm" ]]; then
    create_link "$DOTFILES_DIR/src/wezterm" "$HOME/.config/wezterm" "WezTerm config"
  fi

  # Kitty (if exists)
  if [[ -d "$DOTFILES_DIR/src/kitty" ]]; then
    create_link "$DOTFILES_DIR/src/kitty" "$HOME/.config/kitty" "Kitty terminal config"
  fi

  # i3 window manager (Linux only — the config was previously tracked but
  # deployed by nothing, so fresh Linux installs silently got no i3 setup)
  if [[ "$(uname -s)" == "Linux" ]] && [[ -f "$DOTFILES_DIR/src/i3_config" ]]; then
    create_link "$DOTFILES_DIR/src/i3_config" "$HOME/.config/i3/config" "i3 window manager config"
  fi

  # Ripgrep
  create_link "$DOTFILES_DIR/src/ripgreprc" "$HOME/.ripgreprc" "Ripgrep config"

  # EditorConfig
  create_link "$DOTFILES_DIR/src/editorconfig" "$HOME/.editorconfig" "EditorConfig"

  # LaTeX
  create_link "$DOTFILES_DIR/src/language/latexmkrc" "$HOME/.latexmkrc" "LaTeX config"

  # Language configurations
  create_link "$DOTFILES_DIR/src/language/.clang-format" "$HOME/.clang-format" "C/C++ clang-format"
  # clangd looks for it in a different place on macOS.
  local clangd_dir="$HOME/.config/clangd"
  [[ "$(uname -s)" == "Darwin" ]] && clangd_dir="$HOME/Library/Preferences/clangd"
  create_link "$DOTFILES_DIR/src/language/clangd_config.yaml" \
    "$clangd_dir/config.yaml" "Clangd LSP config"
  create_link "$DOTFILES_DIR/src/language/markdownlint.json" "$HOME/.markdownlintrc" "Markdownlint config"
  create_link "$DOTFILES_DIR/src/language/ruff.toml" "$HOME/.ruff.toml" "Ruff Python formatter/linter"
  create_link "$DOTFILES_DIR/src/language/isort.cfg" "$HOME/.isort.cfg" "isort import sorter"
  create_link "$DOTFILES_DIR/src/language/pyproject.toml" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/black" "Black formatter (user-level config)"

  # Scripts
  for script in "$DOTFILES_DIR/src/scripts"/*; do
    [[ -f "$script" ]] || continue
    name=$(basename "$script")
    [[ "$name" == *.md ]] && continue
    [[ -x "$script" ]] || continue
    # This includes common.sh, which other scripts source from ~/.local/bin.
    create_link "$script" "$HOME/.local/bin/$name" "Script: $name"
  done

  remove_stale_links

  # Note: Private tmuxinator configs should be handled by private setup script

  if ! $DRY_RUN && [[ "${DOTFILES_SKIP_THEME_CACHE:-0}" != "1" ]] && command_exists jq; then
    update_colorscheme_cache
  fi

  # Summary
  echo ""
  echo "════════════════════════════════════════════════════════════════════"
  echo "✨ Symlink Summary:"
  if $DRY_RUN; then
    echo "   Would create: $created"
    echo "   Would remove: $removed"
  else
    echo "   Created: $created"
    echo "   Removed: $removed"
  fi
  echo "   Skipped: $skipped"
  echo "   Backed up: $backed_up"
  echo "   Failed: $failed"
  if [[ $backed_up -gt 0 ]]; then
    echo ""
    echo "   Backups saved to: $BACKUP_DIR"
  fi
  warn_if_commits_cannot_be_signed
  echo "════════════════════════════════════════════════════════════════════"

  ((failed == 0))
}

main "$@"
