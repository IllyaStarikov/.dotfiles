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
#   Language:  ~/.clang-format, ~/.config/clangd/, ~/.latexmkrc, ~/.markdownlint.json,
#              ~/.ruff.toml, ~/.isort.cfg, ~/.config/black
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
declare -i failed=0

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
  create_link "$DOTFILES_DIR/src/language/clangd_config.yaml" "$HOME/.config/clangd/config.yaml" "Clangd LSP config"
  create_link "$DOTFILES_DIR/src/language/markdownlint.json" "$HOME/.markdownlint.json" "Markdownlint config"
  create_link "$DOTFILES_DIR/src/language/ruff.toml" "$HOME/.ruff.toml" "Ruff Python formatter/linter"
  create_link "$DOTFILES_DIR/src/language/isort.cfg" "$HOME/.isort.cfg" "isort import sorter"
  create_link "$DOTFILES_DIR/src/language/pyproject.toml" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/black" "Black formatter (user-level config)"

  # A pyproject.toml in HOME makes uv treat every directory below it as part of
  # one project, with its virtual environment in ~/.venv. Remove our old link.
  local old_pyproject="$HOME/pyproject.toml"
  if [[ -L "$old_pyproject" ]] \
    && [[ "$(readlink "$old_pyproject")" == "$DOTFILES_DIR/src/language/pyproject.toml" ]]; then
    if $DRY_RUN; then
      warn "    [DRY RUN] Would remove obsolete symlink: $old_pyproject"
    elif rm -f "$old_pyproject"; then
      info "    ✓ Removed obsolete symlink: $old_pyproject"
    else
      error "    ✗ Failed to remove obsolete symlink: $old_pyproject"
      ((failed++))
    fi
  fi

  # Scripts. First remove our links to files that are gone or are not commands.
  local existing_link="" existing_target=""
  for existing_link in "$HOME/.local/bin"/*(N@); do
    existing_target="$(readlink "$existing_link")"
    if [[ "$existing_target" == "$DOTFILES_DIR/src/scripts/"* ]] \
      && [[ ! -x "$existing_link" || "$existing_target" == *.md ]]; then
      if $DRY_RUN; then
        warn "    [DRY RUN] Would remove stale script symlink: $existing_link"
      else
        rm -f "$existing_link" \
          && info "    ✓ Removed stale script symlink: $(basename "$existing_link")"
      fi
    fi
  done
  for script in "$DOTFILES_DIR/src/scripts"/*; do
    [[ -f "$script" ]] || continue
    name=$(basename "$script")
    [[ "$name" == *.md ]] && continue
    [[ -x "$script" ]] || continue
    # This includes common.sh, which other scripts source from ~/.local/bin.
    create_link "$script" "$HOME/.local/bin/$name" "Script: $name"
  done

  # Tmuxinator (if exists in src/)
  if [[ -d "$DOTFILES_DIR/src/tmuxinator" ]]; then
    create_link "$DOTFILES_DIR/src/tmuxinator" "$HOME/.config/tmuxinator" "Tmuxinator templates"
  fi

  # Note: Private tmuxinator configs should be handled by private setup script

  # Generate Neovim colorscheme cache from theme templates.
  # Files are written to $XDG_CACHE_HOME/nvim/colors/ (not committed). Neovim
  # will lazy-regenerate any missing entry on demand, so this step is just a
  # one-shot warmup.
  if [[ "$DRY_RUN" != "true" ]] \
    && [[ "${DOTFILES_SKIP_THEME_CACHE:-0}" != "1" ]] \
    && command -v jq >/dev/null \
    && [[ -f "$DOTFILES_DIR/config/themes.json" ]] \
    && [[ -x "$DOTFILES_DIR/src/theme/generate-theme.sh" ]]; then
    echo ""
    echo "Generating Neovim colorscheme cache..."
    local generated=0
    while read -r family variant; do
      if "$DOTFILES_DIR/src/theme/generate-theme.sh" "$family" "$variant" neovim \
        >/dev/null 2>&1; then
        ((generated++))
      fi
    done < <(jq -r '.families | to_entries[] | .key as $f
                    | .value.variants | keys[] | "\($f) \(.)"' \
              "$DOTFILES_DIR/config/themes.json")
    echo "   Generated $generated colorscheme files"
  fi

  # Summary
  echo ""
  echo "════════════════════════════════════════════════════════════════════"
  echo "✨ Symlink Summary:"
  if $DRY_RUN; then
    echo "   Would create: $created"
  else
    echo "   Created: $created"
  fi
  echo "   Skipped: $skipped"
  echo "   Backed up: $backed_up"
  echo "   Failed: $failed"
  if [[ $backed_up -gt 0 ]]; then
    echo ""
    echo "   Backups saved to: $BACKUP_DIR"
  fi
  echo "════════════════════════════════════════════════════════════════════"

  ((failed == 0))
}

main "$@"
