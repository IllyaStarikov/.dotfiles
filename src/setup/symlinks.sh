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
#   ./symlinks.sh --force   # Overwrite without prompting
#   ./symlinks.sh --dry-run # Preview changes without applying
#
# OPTIONS:
#   --force    - Overwrite existing files without confirmation
#   --dry-run  - Show what would be done without making changes
#   --verbose  - Show detailed output for each operation
#
# SYMLINKS CREATED:
#   Shell:     ~/.zshrc, ~/.zshenv
#   Editor:    ~/.config/nvim/
#   Terminal:  ~/.config/alacritty/, ~/.config/wezterm/, ~/.config/kitty/, ~/.tmux.conf
#   Git:       ~/.gitconfig, ~/.gitignore, ~/.gitmessage
#   Tools:     ~/.ripgreprc, ~/.editorconfig (starship.toml is owned by the theme switcher)
#
# BACKUP:
#   Existing files backed up to: ~/.dotfiles.backups/YYYYMMDD_HHMMSS/
#
# EXAMPLES:
#   ./symlinks.sh                  # Interactive setup
#   ./symlinks.sh --force          # Non-interactive replacement
#   ./symlinks.sh --dry-run        # Preview mode
#
# SAFETY:
#   - Backs up existing files before replacing
#   - Checks if symlinks already point to correct location
#   - Reports all actions taken

set -uo pipefail # Don't exit on error, continue creating other symlinks

# Configuration
readonly SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"
readonly DOTFILES_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly BACKUP_DIR="$HOME/.dotfiles.backups/$(date +%Y%m%d_%H%M%S)"

# Load library (provides colors: $RED, $GREEN, $YELLOW, $NC)
source "${DOTFILES_DIR}/src/lib/init.zsh"

# Load config library for reading JSON config files
lib_load config 2>/dev/null || true

# Flags
DRY_RUN=false
FORCE=false

# Parse arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=true ;;
    --force) FORCE=true ;;
    --verbose) set -x ;;
    --help | -h)
      head -40 "$0" | tail -38 | sed 's/^# //' | sed 's/^#//'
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

# Utility functions for colored output
# Provide consistent user feedback across all operations
info() { echo -e "${GREEN}[✓]${NC} $1"; }
warn() { echo -e "${YELLOW}[⚠]${NC} $1"; }
error() { echo -e "${RED}[✗]${NC} $1" >&2; }

# Create symlink with atomic backup to prevent data loss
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
    error "    ✗ Source not found: $source (skipping)"
    ((skipped++))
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

    # Create backup with timestamp to prevent conflicts
    mkdir -p "$BACKUP_DIR"
    local backup_name="$(basename "$target")"
    mv "$target" "$BACKUP_DIR/$backup_name" 2>/dev/null || {
      error "    ✗ Failed to backup existing file to $BACKUP_DIR/$backup_name"
      return 1
    }
    warn "    ⚠ Backed up existing file to $BACKUP_DIR/$backup_name"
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
    return 1
  }

  # Create symlink with force flag to overwrite existing links
  if ln -sf "$source" "$target" 2>/dev/null; then
    info "    ✓ Successfully linked"
    ((created++))
  else
    error "    ✗ Failed to create symlink from $source to $target"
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

  # Config directory items
  mkdir -p "$HOME/.config"

  # Alacritty
  mkdir -p "$HOME/.config/alacritty"
  create_link "$DOTFILES_DIR/src/alacritty.toml" "$HOME/.config/alacritty/alacritty.toml" "Alacritty config"

  # Neovim - Link the entire neovim directory
  # This preserves the exact structure needed by the config
  if [[ -d "$DOTFILES_DIR/src/neovim" ]]; then
    # Validate Neovim configuration structure integrity
    # Broken symlinks can occur during development or git operations
    if [[ -L "$DOTFILES_DIR/src/neovim/config" ]]; then
      warn "Found symlink at $DOTFILES_DIR/src/neovim/config - this should be a directory!"
      warn "Attempting to restore from git repository..."
      rm -f "$DOTFILES_DIR/src/neovim/config" 2>/dev/null
      (cd "$DOTFILES_DIR" && git checkout HEAD -- src/neovim/config/) || {
        error "Could not restore config from git. Repository may be corrupted."
        error "Manual fix: cd $DOTFILES_DIR && git checkout HEAD -- src/neovim/"
      }
    fi

    # Backup existing symlinks for clean installation.
    # Guarded by DRY_RUN: this block DELETES the live ~/.config/nvim, and in
    # dry-run mode create_link below would not recreate it — an unguarded
    # --dry-run used to destroy the live symlink (tests hit this).
    if [[ -L "$HOME/.config/nvim" ]] \
      && [[ "$(readlink "$HOME/.config/nvim")" == "$DOTFILES_DIR/src/neovim" ]]; then
      # Already linked correctly — NEVER delete it. Removing a correct link
      # just to recreate it opens a window (interrupt/kill between rm and ln)
      # where the machine has no nvim config at all.
      info "    Neovim already linked correctly"
    elif $DRY_RUN; then
      if [[ -e "$HOME/.config/nvim" || -L "$HOME/.config/nvim" ]]; then
        warn "    [DRY RUN] Would backup and replace: $HOME/.config/nvim"
      fi
    elif [[ -L "$HOME/.config/nvim" ]]; then
      mkdir -p "$BACKUP_DIR"
      # Save symlink target for reference
      readlink "$HOME/.config/nvim" >"$BACKUP_DIR/nvim-symlink-target-$(date +%Y%m%d_%H%M%S).txt"
      rm -f "$HOME/.config/nvim"
    elif [[ -d "$HOME/.config/nvim" ]]; then
      # Backup existing nvim config if it's not a symlink
      if [[ ! -L "$HOME/.config/nvim/init.lua" ]] || [[ ! -L "$HOME/.config/nvim/lua" ]]; then
        mkdir -p "$BACKUP_DIR"
        mv "$HOME/.config/nvim" "$BACKUP_DIR/nvim" 2>/dev/null
        warn "Backed up existing nvim config to $BACKUP_DIR/nvim"
      else
        # Backup directory with symlinks from previous setup
        mkdir -p "$BACKUP_DIR"
        mv "$HOME/.config/nvim" "$BACKUP_DIR/nvim-symlinks-$(date +%Y%m%d_%H%M%S)" 2>/dev/null
        warn "Backed up nvim symlinks directory to $BACKUP_DIR/"
      fi
    fi

    # Create the symlink for the entire nvim directory
    create_link "$DOTFILES_DIR/src/neovim" "$HOME/.config/nvim" "Neovim config (entire directory)"

    # Spell files are now configured directly in Neovim options.lua to use private dotfiles
  else
    error "Neovim directory not found at $DOTFILES_DIR/src/neovim"
    error "This may indicate a corrupted dotfiles repository or incorrect path detection."
  fi

  # Spell files are now handled via the neovim directory symlink above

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
    mkdir -p "$HOME/.config/i3"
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
  create_link "$DOTFILES_DIR/src/language/pyproject.toml" "$HOME/pyproject.toml" "Python project config"

  # Scripts
  mkdir -p "$HOME/.local/bin"
  local existing_link="" existing_target=""
  for existing_link in "$HOME/.local/bin"/*(N@); do
    existing_target="$(readlink "$existing_link")"
    if [[ "$existing_target" == "$DOTFILES_DIR/src/scripts/"* && ! -e "$existing_link" ]]; then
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
  echo "   Created: $created"
  echo "   Skipped: $skipped"
  echo "   Backed up: $backed_up"
  if [[ $backed_up -gt 0 ]]; then
    echo ""
    echo "   Backups saved to: $BACKUP_DIR"
  fi
  echo "════════════════════════════════════════════════════════════════════"
}

main "$@"
