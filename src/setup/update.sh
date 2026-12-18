#!/usr/bin/env zsh
# update-dotfiles - Universal system update script
#
# DESCRIPTION:
#   Comprehensive update tool for all package managers, development tools,
#   and plugins across macOS and Linux. Handles failures gracefully.
#
# USAGE:
#   update-dotfiles [OPTIONS]
#
# OPTIONS:
#   --verbose       Show detailed output
#   --dry-run       Show what would be done without executing
#   --skip-system   Skip OS system updates
#   --skip-packages Skip package manager updates
#   --skip-languages Skip language tool updates
#   --skip-tools    Skip development tool updates
#
# UPDATES:
#   - System: macOS updates, Linux package managers
#   - Packages: Homebrew, apt, dnf, pacman
#   - Languages: Node, Python, Ruby, Go, Rust
#   - Tools: Neovim plugins, tmux plugins, shell plugins
#
# Style Guide: https://google.github.io/styleguide/shellguide.html

# Exit on error, but continue on individual command failures
set -euo pipefail

# Captured at file scope: inside a zsh function $0 is the FUNCTION name
# (FUNCTION_ARGZERO), so usage() would print "Usage: usage" otherwise.
readonly SCRIPT_NAME="$(basename "$0")"

# Configuration
VERBOSE=false
DRY_RUN=false
SKIP_SYSTEM=false
SKIP_PACKAGES=false
SKIP_LANGUAGES=false
SKIP_TOOLS=false

# Track update status
UPDATED_LIST=""
FAILED_LIST=""

# Source dotfiles library (provides colors, is_macos, is_linux, command_exists)
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DOTFILES_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "${DOTFILES_DIR}/src/lib/init.zsh"

detect_package_manager() {
    if command_exists apt-get; then echo "apt"
    elif command_exists dnf; then echo "dnf"
    elif command_exists pacman; then echo "pacman"
    else echo "unknown"; fi
}

# Function to handle errors gracefully
update_with_fallback() {
    local description="$1"
    shift
    echo "$description"

    if [[ "${DRY_RUN}" == true ]]; then
        echo "[DRY RUN] Would execute: $*"
        return 0
    fi

    if ! "$@"; then
        echo "⚠️  $description failed, continuing..."
        FAILED_LIST="${FAILED_LIST}$description\n"
        # Return 0: under `set -e` a bare `update_with_fallback ...` call
        # returning 1 would abort the whole run — the opposite of this
        # function's purpose. Failures are reported via FAILED_LIST.
        return 0
    fi
    UPDATED_LIST="${UPDATED_LIST}$description\n"
    return 0
}

# Cleanup function (runs silently)
cleanup() {
    # Clean tmux cache files
    rm -f /tmp/.tmux_*_cache 2>/dev/null || true

    # Clean old Neovim swap files
    rm -f ~/.local/state/nvim/swap/* 2>/dev/null || true

    # Remove old Neovim log files (keep last 5)
    if [[ -d ~/.local/state/nvim ]]; then
        find ~/.local/state/nvim -name "*.log" -type f 2>/dev/null \
          | sort -r | tail -n +6 | xargs rm -f 2>/dev/null || true
    fi

    # Regenerate zsh completion dump
    rm -f ~/.zcompdump* 2>/dev/null || true

    # Remove .DS_Store files from dotfiles directory
    find "${DOTFILES_DIR}" -name ".DS_Store" -delete 2>/dev/null || true
}

# Show usage
usage() {
  cat << EOF
Usage: $SCRIPT_NAME [OPTIONS]

Universal system update script. Works on macOS and Linux.
Updates system packages, language package managers, and development tools.

OPTIONS:
  -h, --help         Show this help
  -n, --dry-run      Show what would be updated
  -v, --verbose      Verbose output
  --skip-system      Skip system package updates
  --skip-packages    Skip Homebrew updates
  --skip-languages   Skip language package managers
  --skip-tools       Skip development tools

WHAT GETS UPDATED:
  System:    OS packages, Mac App Store
  Packages:  Homebrew formulae and casks
  Languages: pip, npm, gem, cargo, go
  Tools:     tmux, Neovim, Zsh plugins, dotfiles

EXAMPLES:
  update-dotfiles                    # Update everything
  update-dotfiles --dry-run          # See what would be updated
  update-dotfiles --skip-system      # Skip system updates

EOF
}

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    -h|--help)
      usage
      exit 0
      ;;
    -n|--dry-run)
      DRY_RUN=true
      shift
      ;;
    -v|--verbose)
      VERBOSE=true
      set -x
      shift
      ;;
    --skip-system)
      SKIP_SYSTEM=true
      shift
      ;;
    --skip-packages)
      SKIP_PACKAGES=true
      shift
      ;;
    --skip-languages)
      SKIP_LANGUAGES=true
      shift
      ;;
    --skip-tools)
      SKIP_TOOLS=true
      shift
      ;;
    *)
      echo -e "${RED}Unknown option: $1${NC}"
      usage
      exit 1
      ;;
  esac
done

# Set trap to cleanup on interrupt only (not normal exit)
trap 'cleanup; exit 130' INT TERM

echo -e "${GREEN}🚀 Universal System Update${NC}"
echo "OS: $(is_macos && echo macOS || is_linux && echo Linux || echo Unknown)"
if is_linux; then
    echo "Package Manager: $(detect_package_manager)"
fi
echo

# Update system packages function
update_system() {
  echo -e "${BLUE}🔄 Updating system packages...${NC}"

  if is_macos; then
    # macOS System Updates
    echo "Checking for macOS system updates..."
    if softwareupdate -l 2>&1 | grep -q "No new software available"; then
        echo "No macOS system updates available."
    else
        echo -e "${YELLOW}macOS updates available. Use 'sudo softwareupdate -ia' to install.${NC}"
    fi

    # Mac App Store updates
    if command_exists mas; then
        echo "Checking Mac App Store updates..."
        if [[ "${DRY_RUN}" == true ]]; then
            mas outdated
        else
            update_with_fallback "Mac App Store" mas upgrade
        fi
    fi
  elif is_linux; then
    local pm
    pm="$(detect_package_manager)"

    case "${pm}" in
      apt)
        echo "Updating APT packages..."
        if [[ "${DRY_RUN}" == true ]]; then
            sudo apt-get update
            apt list --upgradable
        else
            update_with_fallback "APT update" sudo apt-get update
            update_with_fallback "APT upgrade" sudo apt-get upgrade -y
            update_with_fallback "APT autoremove" sudo apt-get autoremove -y
        fi
        ;;
      dnf)
        echo "Updating DNF packages..."
        if [[ "${DRY_RUN}" == true ]]; then
            dnf check-update
        else
            update_with_fallback "DNF upgrade" sudo dnf upgrade -y
            update_with_fallback "DNF autoremove" sudo dnf autoremove -y
        fi
        ;;
      pacman)
        echo "Updating Pacman packages..."
        if [[ "${DRY_RUN}" == true ]]; then
            pacman -Qu
        else
            update_with_fallback "Pacman sync" sudo pacman -Syu --noconfirm
        fi
        ;;
      *)
        echo -e "${YELLOW}Unknown package manager: ${pm}${NC}"
        ;;
    esac
  fi
}

# Update Homebrew function
update_homebrew() {
  if ! command_exists brew; then
    return
  fi

  echo -e "${BLUE}🍺 Updating Homebrew...${NC}"

  if [[ "${DRY_RUN}" == true ]]; then
    brew update
    brew outdated
    brew outdated --cask
  else
    update_with_fallback "Homebrew update" brew update

    # Check for deprecated packages and remove them
    echo "Checking for deprecated packages..."
    deprecated_packages=()
    while IFS= read -r pkg; do
      if [[ -n "$pkg" ]] && [[ "$pkg" =~ ^[a-zA-Z0-9._@+-]+$ ]]; then
        deprecated_packages+=("$pkg")
      fi
    done < <(brew outdated --formula 2>&1 | grep -F "has been disabled because it is deprecated" | awk '{print $2}')

    if [[ ${#deprecated_packages[@]} -gt 0 ]]; then
      echo "Found deprecated packages: ${deprecated_packages[*]}"
      for pkg in "${deprecated_packages[@]}"; do
        if [[ "$pkg" =~ ^[a-zA-Z0-9._@+-]+$ ]]; then
          update_with_fallback "Removing $pkg" brew uninstall --ignore-dependencies -- "$pkg"
        fi
      done
    fi

    # Upgrade remaining packages
    update_with_fallback "Homebrew formula upgrade" brew upgrade
    update_with_fallback "Homebrew cask upgrade" brew upgrade --cask

    # Comprehensive Homebrew cleanup
    echo "Performing Homebrew cleanup..."
    update_with_fallback "Homebrew cleanup" brew cleanup -s
    update_with_fallback "Homebrew doctor" brew doctor || true
    update_with_fallback "Homebrew autoremove" brew autoremove || true

    # Refresh font cache after Homebrew updates (fonts may have been installed/updated)
    if command_exists fc-cache; then
      echo "Refreshing font cache..."
      update_with_fallback "Font cache refresh" fc-cache -fv
    fi
  fi
}

# Update language-specific package managers function
update_languages() {
  echo -e "${BLUE}📦 Updating language package managers...${NC}"

  # Python/pip - Skip for Homebrew-managed Python (PEP 668)
  # Use pipx for CLI tools, or virtual environments for project dependencies
  if command_exists pip3; then
    echo "Skipping pip upgrades (Homebrew-managed Python, use pipx for CLI tools)"
  fi

  # pipx - Python CLI tool manager
  if command_exists pipx; then
    echo "Updating pipx packages..."
    if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "pipx upgrade-all" pipx upgrade-all
    fi
  fi

  # Node.js/npm
  if command_exists npm; then
    echo "Updating npm packages..."
    if [[ "${DRY_RUN}" == true ]]; then
        npm outdated -g
    else
        update_with_fallback "npm global update" npm update -g
        # Skip npm self-update if managed by Homebrew (causes EEXIST errors)
        if [[ "$(which npm)" != /opt/homebrew/* ]]; then
            update_with_fallback "npm self-update" npm install -g npm@latest
        fi
    fi
  fi

  # Ruby/gem - Skip system Ruby (macOS built-in is read-only and deprecated)
  if command_exists gem; then
    # Check if using system Ruby
    if [[ "$(which ruby)" == "/usr/bin/ruby" ]]; then
      echo "Skipping gem updates (system Ruby is read-only, use rbenv/asdf)"
    else
      echo "Updating Ruby gems..."
      if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "gem update" gem update
        update_with_fallback "gem cleanup" gem cleanup
      fi
    fi
  fi

  # Rust/cargo
  if command_exists rustup; then
    echo "Updating Rust toolchain..."
    if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "rustup update" rustup update
    fi
  fi

  if command_exists cargo; then
    echo "Updating global Cargo packages..."
    # Install cargo-update if not present
    if ! command_exists cargo-install-update; then
        echo "Installing cargo-update for better Cargo package management..."
        update_with_fallback "cargo-update installation" cargo install cargo-update
    fi

    # Use cargo-update if available
    if command_exists cargo-install-update; then
        if [[ "${DRY_RUN}" == false ]]; then
            update_with_fallback "Cargo package update" cargo install-update -a
        fi
    else
        # Fallback to manual method
        cargo install --list | grep -E '^[a-zA-Z0-9_-]+ v[0-9\.]+' | awk '{print $1}' | xargs -n1 cargo install 2>/dev/null || true
    fi
  fi

  # Go modules
  if command_exists go; then
    echo "Updating Go tools..."
    if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "gopls update" go install golang.org/x/tools/gopls@latest
        update_with_fallback "gofumpt update" go install mvdan.cc/gofumpt@latest
        update_with_fallback "Go cache clean" go clean -modcache
    fi
  fi
}

# Update development tools function
update_tools() {
  echo -e "${BLUE}🛠️  Updating development tools...${NC}"

  # Neovim plugins
  if command_exists nvim; then
    echo "Updating Neovim plugins..."
    if [[ "${DRY_RUN}" == false ]]; then
        # "Lazy! sync" = install + clean + update; the nvim-treesitter build hook
        # (:TSUpdate) refreshes parsers when that plugin changes.
        update_with_fallback "Neovim plugin sync" nvim --headless +"Lazy! sync" +qa
        # :MasonUpdate only refreshes registries; :MasonUpgradeAll (commands.lua)
        # installs the newer versions of outdated LSPs, linters and formatters.
        update_with_fallback "Mason registry update" nvim --headless +"MasonUpdate" +qa
        update_with_fallback "Mason package upgrade" nvim --headless +"MasonUpgradeAll" +qa
        # Archive Neovim plugin caches for rebuild
        echo "Archiving Neovim caches..."
        local NVIM_CACHE_BACKUP="$HOME/.dotfiles-cleanup-backups/nvim-cache-$(date +%Y%m%d_%H%M%S)"
        if [[ -d ~/.local/share/nvim/lazy/readme ]]; then
            mkdir -p "$NVIM_CACHE_BACKUP"
            mv ~/.local/share/nvim/lazy/readme "$NVIM_CACHE_BACKUP/lazy-readme" 2>/dev/null || true
        fi
        if [[ -d ~/.cache/nvim/luac ]]; then
            mkdir -p "$NVIM_CACHE_BACKUP"
            mv ~/.cache/nvim/luac "$NVIM_CACHE_BACKUP/luac" 2>/dev/null || true
        fi
    fi
  fi

  # Zinit
  if [[ -d "${HOME}/.local/share/zinit" ]]; then
    echo "Updating Zinit..."
    if [[ "${DRY_RUN}" == false ]]; then
        zsh -ic "zinit self-update" 2>/dev/null || true
        update_with_fallback "Zinit plugins" zsh -ic "zinit update --all" 2>/dev/null
    fi
  fi

  # dotfiles repository
  local dotfiles_dir="${DOTFILES:-$HOME/.dotfiles}"
  if [[ -d "${dotfiles_dir}/.git" ]]; then
    echo "Updating dotfiles..."
    if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "dotfiles" sh -c "cd '$dotfiles_dir' && git pull --rebase"
    fi
  fi

  # Additional Node.js package managers
  if command_exists yarn; then
    echo "Updating global Yarn packages..."
    if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "Yarn global upgrade" yarn global upgrade
    fi
  fi

  if command_exists pnpm; then
    echo "Updating global pnpm packages..."
    if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "pnpm global update" pnpm update -g
    fi
  fi

  # TeX Live Manager Updates (tlmgr)
  if command_exists tlmgr; then
    echo "Checking TeX Live packages (tlmgr)..."
    tlmgr update --list 2>/dev/null | grep -q "update available" && echo "TeX Live updates available. Run 'sudo tlmgr update --all' manually." || echo "No TeX Live updates available."
  fi

  # fnm (Fast Node Manager) Updates
  if command_exists fnm; then
    echo "Updating Node.js via fnm to latest LTS..."
    if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "fnm Node.js update" fnm install --lts
        update_with_fallback "Setting default Node.js version" fnm default lts-latest
    fi
  fi

  # pyenv Python Updates
  if command_exists pyenv; then
    echo "Checking for new Python versions..."
    if [[ "${DRY_RUN}" == false ]]; then
        # Update pyenv itself first
        if is_macos && command_exists brew; then
            update_with_fallback "pyenv update" brew upgrade pyenv
        fi
        # List available Python versions
        echo "Latest stable Python versions available:"
        pyenv install --list | grep -E "^\s*3\.[0-9]+\.[0-9]+$" | tail -5

        # List Python versions for manual cleanup
        echo "Installed Python versions:"
        pyenv versions
        echo ""
        echo "To remove unused versions, run: pyenv uninstall <version>"

        # Clean pyenv shims
        update_with_fallback "Rehashing pyenv shims" pyenv rehash
    fi
  fi

  # Starship Prompt - no update needed (config is part of dotfiles)

  # FZF Updates (if installed via git)
  if [[ -d "$HOME/.fzf" ]]; then
    echo "Updating fzf..."
    if [[ "${DRY_RUN}" == false ]]; then
        (cd "$HOME/.fzf" && update_with_fallback "fzf update" git pull && update_with_fallback "fzf install" ./install --all)
    fi
  fi

  # Ollama model updates (local AI models)
  if command_exists ollama; then
    echo "Updating Ollama models..."
    if [[ "${DRY_RUN}" == false ]]; then
      if ollama list &>/dev/null; then
        local models
        models=$(ollama list 2>/dev/null | awk 'NR>1 {print $1}')
        if [[ -n "$models" ]]; then
          echo "$models" | while read -r model; do
            [[ -n "$model" ]] && update_with_fallback "Ollama pull $model" ollama pull "$model"
          done
        else
          echo "No Ollama models installed"
        fi
      else
        echo "Ollama not running, skipping model updates"
      fi
    fi
  fi

  # Docker cleanup (containers, images, volumes)
  if command_exists docker; then
    echo "Cleaning up Docker resources..."
    if [[ "${DRY_RUN}" == false ]]; then
      if docker info &>/dev/null; then
        update_with_fallback "Docker container prune" docker container prune -f
        update_with_fallback "Docker image prune (>7 days)" docker image prune -a --filter "until=168h" -f
        update_with_fallback "Docker volume prune" docker volume prune -f
        update_with_fallback "Docker network prune" docker network prune -f
      else
        echo "Docker daemon not running, skipping cleanup"
      fi
    fi
  fi
}

# Disk space report
disk_report() {
  echo ""
  echo "💾 Disk Space Report:"
  echo "===================="
  command df -h / | head -2

  echo ""
  echo "📦 Large directories in home:"
  du -sh ~/Library/Caches ~/.Trash ~/Downloads ~/.cache ~/.local/share/nvim ~/.npm ~/.yarn ~/.cargo ~/.rustup 2>/dev/null | sort -hr | head -10 || true
}

# Show summary
show_summary() {
  echo
  echo
  echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

  if [[ "${DRY_RUN}" == true ]]; then
    echo -e "${YELLOW}🔍 DRY RUN COMPLETE${NC}"
    echo "Run without --dry-run to apply updates"
  else
    if [[ -z "${FAILED_LIST}" ]]; then
      echo -e "${GREEN}✅ UPDATE COMPLETED SUCCESSFULLY${NC}"
    else
      echo -e "${YELLOW}⚠️  UPDATE COMPLETED WITH WARNINGS${NC}"
    fi

    if [[ -n "${UPDATED_LIST}" ]]; then
      echo
      echo -e "${GREEN}Successfully updated:${NC}"
      echo -e "${UPDATED_LIST}" | grep -v '^$' | sed 's/^/  ✓ /' | sort -u
    fi

    if [[ -n "${FAILED_LIST}" ]]; then
      echo
      echo -e "${YELLOW}Skipped/Failed (non-critical):${NC}"
      echo -e "${FAILED_LIST}" | grep -v '^$' | sed 's/^/  ⚠ /' | sort -u
    fi
  fi

  echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
  echo
}

# Main execution
main() {
  # Run updates based on flags
  if [[ "${SKIP_SYSTEM}" != true ]]; then
    update_system
  fi

  if [[ "${SKIP_PACKAGES}" != true ]]; then
    update_homebrew
  fi

  if [[ "${SKIP_LANGUAGES}" != true ]]; then
    update_languages
  fi

  if [[ "${SKIP_TOOLS}" != true ]]; then
    update_tools
  fi

  # Cleanup, disk report, then summary
  cleanup
  disk_report
  show_summary

  # Final success message
  echo ""
  echo -e "${GREEN}✅ Update complete!${NC}"
}

main "$@"