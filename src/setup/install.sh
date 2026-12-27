#!/usr/bin/env zsh
# setup.sh - Unified dotfiles installation and configuration script
#
# DESCRIPTION:
#   Complete development environment setup for macOS and Linux. Installs packages,
#   creates symlinks, configures shells, and initializes all development tools.
#   Based on Google's best practices for shell scripting:
#   https://google.github.io/styleguide/shellguide.html
#
# USAGE:
#   ./setup.sh [MODE] [OPTIONS]
#
#   ./setup.sh                # Full installation (interactive)
#   ./setup.sh --core        # Core packages only
#   ./setup.sh --symlinks    # Create symlinks only
#
# MODES:
#   full      - Complete setup with all packages and configurations (default)
#   --core    - Essential packages only (git, vim, tmux, zsh)
#   --symlinks - Create/update dotfile symlinks only
#
# OPTIONS:
#   --skip-brew   - Skip Homebrew package installation
#   --force-brew  - Cancel an earlier --skip-brew
#   --dry-run     - With --symlinks: show the links without creating them
#   --verbose     - Show detailed output
#   --help        - Display this help message
#
# PLATFORMS:
#   macOS: Intel and Apple Silicon
#   Linux: Ubuntu, Debian, Fedora, Arch
#
# EXAMPLES:
#   ./setup.sh                     # Full interactive setup
#   ./setup.sh --core             # Quick essential setup
#   ./setup.sh --symlinks         # Update symlinks after changes
#   VERBOSE=true ./setup.sh       # Debug mode with detailed output
#
# FILES:
#   Log: ~/.dotfiles-setup-YYYYMMDD_HHMMSS.log
#   Backup: ~/.dotfiles-backup/ (if files exist)
#

set -euo pipefail

# Configuration constants
# Define paths early to avoid repeated calculations and ensure consistency

readonly SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"
readonly DOTFILES_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"

# Load library (provides colors: $RED, $GREEN, $YELLOW, $BLUE, $MAGENTA, $CYAN, $NC)
source "${DOTFILES_DIR}/src/lib/init.zsh"

# Load config library for reading JSON config files
lib_load config 2>/dev/null || true

# Running this script is the confirmation. Without this, `brew install` and `brew upgrade`
# stop at a [y/n] prompt for every package that brings dependencies.
export HOMEBREW_NO_ASK=1

# Command line argument defaults
# Initialize early to prevent undefined variable errors in strict mode
INSTALL_MODE="full" # full, core, symlinks
VERBOSE="${VERBOSE:-false}"
SKIP_BREW_PACKAGES=""
DRY_RUN=false

# Process arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    full | --full)
      INSTALL_MODE="full"
      shift
      ;;
    core | --core)
      INSTALL_MODE="core"
      shift
      ;;
    symlinks | --symlinks)
      INSTALL_MODE="symlinks"
      shift
      ;;
    --skip-brew)
      SKIP_BREW_PACKAGES="true"
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --verbose)
      VERBOSE=true
      set -x
      shift
      ;;
    --force-brew)
      SKIP_BREW_PACKAGES=""
      shift
      ;;
    --help | -h)
      echo "Usage: $0 [OPTIONS]"
      echo ""
      echo "Options:"
      echo "  full, --full       Install everything (default)"
      echo "  core, --core       Install core packages only"
      echo "  symlinks, --symlinks  Create symlinks only"
      echo "  --skip-brew        Skip Homebrew package installation (for work machines)"
      echo "  --force-brew       Cancel an earlier --skip-brew"
      echo "  --dry-run          With symlinks: show the links without creating them"
      echo "  --verbose          Show detailed output (set -x)"
      echo "  --help, -h         Show this help message"
      echo ""
      echo "Examples:"
      echo "  $0                 Full installation"
      echo "  $0 core            Core packages only"
      echo "  $0 symlinks        Symlinks only"
      echo "  $0 --skip-brew     Full setup but skip Homebrew packages"
      exit 0
      ;;
    *)
      # Nothing may be logged or changed before the arguments are known to be good.
      print -ru2 -- "Unknown option: $1"
      print -ru2 -- "Run '$0 --help' for usage information"
      exit 2
      ;;
  esac
done

if [[ "$DRY_RUN" == true && "$INSTALL_MODE" != "symlinks" ]]; then
  print -ru2 -- "--dry-run works only with --symlinks: '$INSTALL_MODE' would install packages"
  exit 2
fi

if [[ "$DRY_RUN" == true ]]; then
  readonly LOG_FILE=/dev/null
else
  readonly LOG_FILE="$HOME/.dotfiles-setup-$(date +%Y%m%d_%H%M%S).log"
fi

# Logging utilities
# Provide consistent output format with timestamps and color coding

log() {
  local level="$1"
  shift
  local timestamp=$(date "+%Y-%m-%d %H:%M:%S")
  local message="${timestamp} $level $*"
  echo -e "$message"
  echo -e "$message" | sed 's/\x1b\[[0-9;]*m//g' >>"$LOG_FILE"
}

info() { log "${BLUE}[INFO]${NC}" "$@"; }
success() { log "${GREEN}[✓]${NC}" "$@"; }
warning() { log "${YELLOW}[⚠]${NC}" "$@"; }
error() { log "${RED}[✗]${NC}" "$@" >&2; }
progress() { log "${CYAN}[➜]${NC}" "$@"; }

# Run a command with a time limit. macOS has no `timeout`: it comes with coreutils, which
# this script installs, so without it the command runs unlimited instead of failing.
# Usage: run_with_timeout <seconds> <command> [args...]
run_with_timeout() {
  local limit="$1"
  shift
  if command -v timeout &>/dev/null; then
    timeout "$limit" "$@"
  elif command -v gtimeout &>/dev/null; then
    gtimeout "$limit" "$@"
  else
    "$@"
  fi
}

# Names of what could not be installed, for the summary at the end
typeset -ga FAILED_ITEMS=()

# Installed Homebrew packages by kind (formula, cask), read once by install_brew_packages
typeset -gA BREW_INSTALLED=()

# Warn that an optional item was not installed and remember it for the summary.
# Usage: report_failure <name> [reason]
report_failure() {
  local reason="${2:-installation failed}"
  # log() expands backslashes
  warning "✗ $1: ${reason//\\/\\\\}"
  FAILED_ITEMS+=("$1")
}

# Run a command with its output in the log file only. Returns its exit status, and sets
# LAST_ERROR to its last error message, or else to its last line. Not for commands that ask
# questions: they get no input. Call it in a condition, or `set -e` ends the script.
# Usage: run_logged <command> [args...]
run_logged() {
  local start rc=0 line
  LAST_ERROR=""
  print -r -- "\$ $*" >>"$LOG_FILE"
  start=$(wc -c <"$LOG_FILE")
  "$@" </dev/null >>"$LOG_FILE" 2>&1 || rc=$?
  (( rc == 0 )) && return 0

  local error=""
  for line in "${(@f)$(tail -c "+$(( start + 1 ))" "$LOG_FILE")}"; do
    [[ -n "${line//[[:space:]]/}" ]] || continue
    LAST_ERROR="$line"
    # npm ends with "npm error A complete log of this run can be found in: ..."
    [[ "$line" == *([Ee]rror|ERROR)*[^[:space:]]* && "$line" != *"complete log of this run"* ]] \
      && error="$line"
  done
  LAST_ERROR="${error:-${LAST_ERROR:-exit status $rc}}"
  return $rc
}

# Install Homebrew packages one at a time, so that one failure does not stop the rest.
# Usage: install_brew_packages <formula|cask> <time limit in seconds, 0 for none> <name>...
install_brew_packages() {
  local kind="$1" limit="$2" pkg listing rc
  shift 2
  # One `brew list` for everything: asking about a single package takes half a second.
  if [[ -z "${BREW_INSTALLED[$kind]:-}" ]]; then
    listing=$(brew list "--$kind" -1 2>/dev/null) || listing=""
    BREW_INSTALLED[$kind]=" ${listing//$'\n'/ } "
  fi

  for pkg in "$@"; do
    if [[ "${BREW_INSTALLED[$kind]}" == *" $pkg "* ]]; then
      info "✓ $pkg already installed"
      continue
    fi
    info "Installing $pkg..."
    local -a install=(brew install)
    [[ "$kind" == cask ]] && install+=(--cask)
    (( limit > 0 )) && install=(run_with_timeout "$limit" "${install[@]}")
    rc=0
    run_logged "${install[@]}" "$pkg" || rc=$?
    if (( rc == 0 )); then
      success "✓ $pkg installed successfully"
    elif (( limit > 0 && rc == 124 )); then
      report_failure "$pkg" "installation timed out (likely corporate network restrictions)"
    else
      report_failure "$pkg" "installation failed: $LAST_ERROR"
    fi
  done
}

# System detection utilities
# Determine OS, architecture, and environment configuration

detect_system() {
  info "Detecting system configuration..."

  # OS Detection
  if [[ "$OSTYPE" == "darwin"* ]]; then
    OS="macos"
    OS_NAME="macOS"

    # Detect architecture and actual Homebrew location
    ARCH=$(uname -m)

    # Detect actual Homebrew location (not just based on architecture)
    if command -v brew &>/dev/null; then
      BREW_PREFIX="$(brew --prefix)"
      local brew_binary="$(which brew)"
      if [[ -f "$brew_binary" ]]; then
        local brew_arch=$(file "$brew_binary" | grep -o 'arm64\|x86_64' | head -1)
        if [[ -n "$brew_arch" ]]; then
          info "Detected $ARCH Mac with $brew_arch Homebrew at $BREW_PREFIX"
        else
          info "Detected $ARCH Mac with Homebrew at $BREW_PREFIX"
        fi
      else
        info "Detected $ARCH Mac with Homebrew at $BREW_PREFIX"
      fi
    elif [[ "$ARCH" == "arm64" ]]; then
      BREW_PREFIX="/opt/homebrew"
      info "Detected Apple Silicon Mac (no Homebrew found)"
    else
      BREW_PREFIX="/usr/local"
      info "Detected Intel Mac (no Homebrew found)"
    fi
  elif [[ "$OSTYPE" == "linux-gnu"* ]]; then
    OS="linux"
    OS_NAME="Linux"
    ARCH=$(uname -m)

    # Detect distribution
    if [[ -f /etc/os-release ]]; then
      . /etc/os-release
      DISTRO=${ID:-unknown}
      DISTRO_VERSION=${VERSION_ID:-unknown}
      info "Detected $DISTRO $DISTRO_VERSION"
    fi

    # Detect package manager
    if command -v apt-get &>/dev/null; then
      PKG_MANAGER="apt"
    elif command -v dnf &>/dev/null; then
      PKG_MANAGER="dnf"
    elif command -v pacman &>/dev/null; then
      PKG_MANAGER="pacman"
    else
      error "No supported package manager found. Please install one of: apt-get, dnf, or pacman"
      error "For manual installation, see: https://github.com/IllyaStarikov/.dotfiles#manual-setup"
      exit 1
    fi
  else
    error "Unsupported operating system: $OSTYPE. This script supports macOS and Linux only."
    error "For other platforms, please install packages manually or contribute support."
    exit 1
  fi

  success "System: $OS_NAME ($ARCH)"

  # Detect if we're on a work machine
  detect_work_environment
}

# Corporate environment detection
# Apply special configurations for work machines with restricted environments

detect_work_environment() {
  IS_WORK_MACHINE=false

  # Arch does not install a hostname command by default
  CURRENT_HOSTNAME=$(hostname -f 2>/dev/null) || CURRENT_HOSTNAME="${HOST:-unknown}"

  # Check for work machine using private dotfiles detection
  # Hostname patterns are stored in private dotfiles to avoid exposing work machine names
  local check_machine_script="$HOME/.dotfiles/.dotfiles.private/bin/check-machine"
  if [[ -x "$check_machine_script" ]]; then
    local machine_type
    machine_type=$("$check_machine_script" 2>/dev/null) || machine_type="personal"
    if [[ "$machine_type" != "personal" ]]; then
      IS_WORK_MACHINE=true
      export WORK_MACHINE_TYPE="$machine_type"
      info "Detected corporate work machine ($machine_type): $CURRENT_HOSTNAME"
      info "Will use work-specific configurations (PyPy, timeouts, workarounds)"
    else
      info "Personal machine detected: $CURRENT_HOSTNAME"
    fi
  else
    # No private dotfiles - assume personal machine
    info "Personal machine detected: $CURRENT_HOSTNAME"
  fi

  export IS_WORK_MACHINE
}

# macOS-specific setup functions
# Handle Xcode CLI tools, Homebrew, and platform-specific packages

setup_macos_xcode() {
  progress "Installing Xcode Command Line Tools..."
  if ! xcode-select -p &>/dev/null; then
    xcode-select --install
    warning "Please complete Xcode installation in the popup, then press Enter to continue..."
    read -r
  else
    success "Xcode Command Line Tools already installed"
  fi
}

setup_homebrew() {
  progress "Setting up Homebrew..."

  if ! command -v brew &>/dev/null; then
    info "Installing Homebrew..."
    lib_load installer
    installer_run homebrew /bin/bash || die 1 "Homebrew installer failed (sha256 mismatch or network error)"

    # Add Homebrew to PATH
    if [[ "$ARCH" == "arm64" ]]; then
      echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >>"$HOME/.zprofile"
      eval "$(/opt/homebrew/bin/brew shellenv)"
    else
      echo 'eval "$(/usr/local/bin/brew shellenv)"' >>"$HOME/.zprofile"
      eval "$(/usr/local/bin/brew shellenv)"
    fi
  else
    success "Homebrew already installed"
  fi

  # Permission check only relevant for Intel Macs (/usr/local); Apple Silicon uses /opt/homebrew
  if [[ "${BREW_PREFIX}" == "/usr/local" ]]; then
    info "Checking Homebrew directory permissions..."
    local brew_dirs=("/usr/local/bin" "/usr/local/etc" "/usr/local/sbin" "/usr/local/share" "/usr/local/share/doc")
    local non_writable_dirs=()
    for dir in "${brew_dirs[@]}"; do
      if [[ -d "$dir" ]] && [[ ! -w "$dir" ]]; then
        non_writable_dirs+=("$dir")
      fi
    done

    if [[ ${#non_writable_dirs[@]} -gt 0 ]]; then
      warning "Detected non-writable Homebrew directories."
      info "Attempting to fix permissions with sudo. You may be prompted for your password."
      if sudo chown -R "$USER" "${non_writable_dirs[@]}" \
        && chmod u+w "${non_writable_dirs[@]}"; then
        success "Homebrew directory permissions fixed."
      else
        warning "Could not fix the permissions of: ${non_writable_dirs[*]}"
      fi
    else
      success "Homebrew directory permissions are correct."
    fi
  fi

  # Apply corporate environment workarounds to prevent conflicts
  # Corporate networks often redirect Homebrew to non-standard paths like /usr/local/Homebrew
  # Reference: https://docs.brew.sh/Installation for standard paths
  # Use parameter expansion to prevent "unbound variable" errors in strict mode
  if [[ "${IS_WORK_MACHINE:-false}" == true ]]; then
    export HOMEBREW_PREFIX="/usr/local/Homebrew"
    export HOMEBREW_CELLAR="/usr/local/Homebrew/Cellar"
  fi

  # Update Homebrew (with timeout for work machines)
  if [[ "${IS_WORK_MACHINE:-false}" == true ]]; then
    local brew_update_timeout
    brew_update_timeout=$(get_config "timeouts.json" ".brew.update" "30")
    run_with_timeout "$brew_update_timeout" brew update 2>/dev/null || info "Brew update skipped (timeout or restricted)"
  else
    brew update || warning "brew update failed, continuing with the current package index"
  fi
  # Check if Homebrew architecture matches system architecture
  if ! command -v brew &>/dev/null; then
    warning "Homebrew command not found, cannot check architecture or upgrade."
    return
  fi

  local brew_prefix
  brew_prefix=$(brew --prefix)
  local brew_arch=""

  if [[ "$brew_prefix" == "/opt/homebrew" ]]; then
    brew_arch="arm64"
  elif [[ "$brew_prefix" == "/usr/local" ]]; then
    brew_arch="x86_64"
  fi

  if [[ -z "$brew_arch" ]]; then
    warning "Could not determine Homebrew architecture from prefix: $brew_prefix"
    info "Attempting to upgrade packages anyway..."
    brew upgrade || warning "Some packages failed to upgrade"
  elif [[ "$brew_arch" != "$ARCH" ]]; then
    warning "Architecture mismatch: System is $ARCH but Homebrew is $brew_arch (prefix: $brew_prefix)"
    warning "Skipping brew upgrade to avoid architecture conflicts."
    info "If this is a Rosetta environment, this may be expected."
    info "Consider reinstalling Homebrew for your native architecture if you encounter issues."
  else
    info "Upgrading Homebrew packages for $ARCH architecture..."
    brew upgrade || warning "Some packages failed to upgrade"
  fi
}

install_macos_packages() {
  # Check if we should skip Homebrew packages
  if [[ "$SKIP_BREW_PACKAGES" == "true" ]]; then
    warning "Skipping Homebrew package installation (--skip-brew flag set)"
    info "You can manually install packages later or use --force-brew to override"
    return 0
  fi

  progress "Installing packages via Homebrew..."

  # Load packages from config/packages.json if available, fallback to hardcoded
  local -a core_packages dev_packages lsp_packages formatter_packages

  if has_config "packages.json" 2>/dev/null; then
    info "Loading package lists from config/packages.json..."
    load_config_array core_packages "packages.json" ".brew.core"
    load_config_array dev_packages "packages.json" ".brew.dev"
    load_config_array lsp_packages "packages.json" ".brew.lsp"
    load_config_array formatter_packages "packages.json" ".brew.formatters"
  fi

  # Fallback to hardcoded if config loading failed or returned empty
  if [[ ${#core_packages[@]} -eq 0 ]]; then
    core_packages=(
      "git" "git-extras" "git-lfs" "neovim" "vim" "tmux" "tmuxinator"
      "starship" "ripgrep" "fd" "bat" "eza" "fzf" "zoxide"
      "gh" "jq" "tree" "htop" "ranger" "wget" "curl" "gnupg" "pinentry-mac"
      "colordiff" "coreutils" "readline" "ncurses" "sqlite" "openssl@3"
      "ca-certificates" "lua" "luajit" "luarocks" "git-delta" "gitleaks"
    )
  fi

  if [[ ${#dev_packages[@]} -eq 0 ]]; then
    dev_packages=(
      "pyenv" "pyenv-virtualenv" "ruby" "rust" "rustup" "go"
      "openjdk" "julia" "cmake" "ninja" "llvm" "gcc" "colima" "lima"
      "cloc" "ctags" "dos2unix" "git-filter-repo" "git-quick-stats"
      "gnu-sed" "texlab" "tree-sitter-cli" "telnet" "unbound"
      "automake" "autoconf" "libtool" "pkgconf" "lazygit" "fnm"
    )
  fi

  if [[ ${#lsp_packages[@]} -eq 0 ]]; then
    lsp_packages=(
      "lua-language-server" "typescript-language-server" "rust-analyzer"
      "gopls" "pyright"
    )
  fi

  if [[ ${#formatter_packages[@]} -eq 0 ]]; then
    formatter_packages=(
      "prettier" "shfmt" "stylua" "clang-format" "astyle" "swiftformat"
      "taplo" "shellcheck" "yamllint" "xmlstarlet" "perl" "perltidy"
      "latexindent" "pgformatter" "nasm"
    )
  fi

  # On a work machine, proxies and firewalls can make a download hang. The limit covers a
  # package and all its dependencies.
  local time_limit=0
  if [[ "${IS_WORK_MACHINE:-false}" == true ]]; then
    time_limit=$(get_config "timeouts.json" ".brew.install" "600")
  fi

  info "Installing core packages..."
  install_brew_packages formula "$time_limit" "${core_packages[@]}"
  info "Installing development packages..."
  install_brew_packages formula 0 "${dev_packages[@]}"
  info "Installing language servers..."
  install_brew_packages formula 0 "${lsp_packages[@]}"
  info "Installing code formatters and linters..."
  install_brew_packages formula 0 "${formatter_packages[@]}"

  # Load fonts, GUI apps, and extras from config if available
  local -a font_packages gui_packages extra_packages

  if has_config "packages.json" 2>/dev/null; then
    load_config_array font_packages "packages.json" ".brew.fonts"
    load_config_array gui_packages "packages.json" ".brew.gui"
    load_config_array extra_packages "packages.json" ".brew.extras"
  fi

  # Fallback to hardcoded if config loading failed
  if [[ ${#font_packages[@]} -eq 0 ]]; then
    font_packages=("font-jetbrains-mono-nerd-font" "font-hack-nerd-font" "font-ibm-plex-mono")
  fi
  if [[ ${#gui_packages[@]} -eq 0 ]]; then
    gui_packages=("wezterm" "raycast" "amethyst")
  fi
  if [[ ${#extra_packages[@]} -eq 0 ]]; then
    extra_packages=(
      "cmatrix" "cowsay" "figlet" "fastfetch"
      "ffmpeg" "imagemagick" "yt-dlp" "tesseract"
    )
  fi

  info "Installing Nerd Fonts..."
  install_brew_packages cask 0 "${font_packages[@]}"
  info "Installing GUI applications..."
  install_brew_packages cask 0 "${gui_packages[@]}"
  info "Installing extra tools..."
  install_brew_packages formula 0 "${extra_packages[@]}"

  success "Package installation complete"

  # Ensure Starship is installed (critical for prompt)
  # Skip if SKIP_STARSHIP is set (e.g., in Docker containers)
  if [[ -n "${SKIP_STARSHIP:-}" ]]; then
    info "Skipping Starship installation (SKIP_STARSHIP is set)"
  elif ! command -v starship &>/dev/null; then
    info "Installing Starship via official installer..."
    lib_load installer
    if installer_run starship sh -- -y \
      || { command -v cargo &>/dev/null && cargo install starship --locked; }; then
      # Homebrew may have failed to install it above
      FAILED_ITEMS=(${FAILED_ITEMS:#starship})
      success "✓ Starship installed"
    elif (( ! ${FAILED_ITEMS[(Ie)starship]} )); then
      report_failure starship
    fi
  else
    success "Starship already installed"
  fi
}

setup_macos() {
  setup_macos_xcode
  setup_homebrew
  install_macos_packages

  # macOS specific settings
  if [[ "$INSTALL_MODE" == "full" ]]; then
    progress "Applying macOS settings..."

    # Apply settings from config if available, otherwise use hardcoded defaults
    if has_config "macos-defaults.json" 2>/dev/null && command -v jq &>/dev/null; then
      info "Loading macOS defaults from config/macos-defaults.json..."
      local config_file="${DOTFILES_DIR}/config/macos-defaults.json"

      # Process each domain in the config
      for domain in $(jq -r 'keys[]' "$config_file" 2>/dev/null | grep -v '^\$'); do
        for key in $(jq -r ".\"$domain\" | keys[]" "$config_file" 2>/dev/null); do
          local value_type=$(jq -r ".\"$domain\".\"$key\".type" "$config_file" 2>/dev/null)
          local value=$(jq -r ".\"$domain\".\"$key\".value" "$config_file" 2>/dev/null)

          case "$value_type" in
            int) defaults write "$domain" "$key" -int "$value" ;;
            bool) defaults write "$domain" "$key" -bool "$value" ;;
            string) defaults write "$domain" "$key" -string "$value" ;;
            float) defaults write "$domain" "$key" -float "$value" ;;
          esac || warning "Could not set $domain $key"
        done
      done
    else
      # Fallback to hardcoded defaults
      # Keyboard repeat rate
      defaults write NSGlobalDomain KeyRepeat -int 2
      defaults write NSGlobalDomain InitialKeyRepeat -int 15

      # Show hidden files
      defaults write com.apple.finder AppleShowAllFiles -bool true

      # Disable press-and-hold for keys
      defaults write NSGlobalDomain ApplePressAndHoldEnabled -bool false
    fi

    killall Finder || true
    success "macOS settings applied"
  fi
}

# Linux-specific setup functions
# Support multiple distributions with appropriate package managers

# Install packages with the distribution's package manager.
linux_install() {
  case "$PKG_MANAGER" in
    apt) sudo apt-get install -y "$@" ;;
    dnf | yum) sudo dnf install -y "$@" ;;
    pacman) sudo pacman -S --noconfirm "$@" ;;
    *) return 1 ;;
  esac
}

# Debian and Ubuntu install fd as `fdfind` and bat as `batcat`. The shell config and the
# scripts here use the upstream names.
link_debian_command_names() {
  local name debian_name
  for name debian_name in fd fdfind bat batcat; do
    command -v "$name" &>/dev/null && continue
    command -v "$debian_name" &>/dev/null || continue
    mkdir -p "$HOME/.local/bin"
    if ln -sf "$(command -v "$debian_name")" "$HOME/.local/bin/$name"; then
      success "Linked $name to $debian_name"
    else
      warning "Could not link $name to $debian_name"
    fi
  done
}

# Print the version of a Neovim binary as "major.minor.patch". Fails if it does not run.
nvim_version() {
  local output
  output=$("$1" --version 2>/dev/null) || return 1
  [[ "$output" =~ 'NVIM v([0-9]+\.[0-9]+\.[0-9]+)' ]] || return 1
  print -r -- "${match[1]}"
}

# True if the first version is the second or newer.
version_at_least() {
  autoload -Uz is-at-least
  is-at-least "$2" "$1"
}

# Most distributions package a Neovim that is too old for this config. If so, install the
# official release under ~/.local. Never fails: the rest of the setup works without it.
ensure_linux_neovim() {
  local minimum current=""
  minimum=$(get_config "urls.json" ".releases.neovim.minimum" "0.12")
  current=$(nvim_version nvim) || current=""
  if [[ -n "$current" ]] && version_at_least "$current" "$minimum"; then
    success "Neovim $current is recent enough"
    return 0
  fi

  info "Neovim ${current:-is missing}, this config needs $minimum or newer"
  if install_neovim_release "$minimum"; then
    success "Neovim $(nvim_version nvim) installed in $HOME/.local"
  else
    FAILED_ITEMS+=(Neovim)
    warning "Neovim $minimum or newer is not installed, so the Neovim config will not work"
    warning "Install it from https://github.com/neovim/neovim/releases"
  fi
}

# Download the pinned Linux release of a tool (.releases.<name> in config/urls.json), verify
# it and unpack it into a directory. A failure prints a warning that says why.
# Usage: unpack_linux_release <name> <directory>
unpack_linux_release() {
  local name="$1" dir="$2" arch url sha
  case "$ARCH" in
    x86_64 | amd64) arch="x86_64" ;;
    aarch64 | arm64) arch="arm64" ;;
    *)
      warning "There is no pinned $name release for $ARCH"
      return 1
      ;;
  esac

  url=$(get_config "urls.json" ".releases.$name.linux_${arch}")
  sha=$(get_config "urls.json" ".releases.$name.linux_${arch}_sha256")
  if [[ -z "$url" || -z "$sha" ]]; then
    warning "Could not read the $name release from config/urls.json (is jq installed?)"
    return 1
  fi

  lib_load installer
  local archive="$dir/${url:t}"
  local -a unpack=(tar -xzf "$archive" -C "$dir")
  [[ "$url" == *.zip ]] && unpack=(unzip -q "$archive" -d "$dir")
  info "Downloading $name from $url"
  if ! curl --proto '=https' --tlsv1.2 -fsSL --retry 3 --max-time 600 -o "$archive" "$url" \
    || ! _installer_verify_sha "$archive" "$sha" \
    || ! "${unpack[@]}"; then
    warning "The $name release could not be downloaded, verified or unpacked"
    return 1
  fi
}

# Install a tool that is a single binary from its pinned release as ~/.local/bin/<name>. The
# new binary must succeed with the given arguments, or it is not installed.
# Usage: install_linux_binary <name> <argument>...
install_linux_binary() {
  local name="$1" tmp rc=1
  shift
  tmp=$(mktemp -d) || return 1
  if unpack_linux_release "$name" "$tmp"; then
    if "$tmp/$name" "$@" &>/dev/null; then
      mkdir -p "$HOME/.local/bin" && mv -f "$tmp/$name" "$HOME/.local/bin/$name" && rc=0
    else
      warning "The $name release does not work on this system"
    fi
  fi
  rm -rf "$tmp"
  rehash
  return $rc
}

# Install the pinned Neovim release and link it as ~/.local/bin/nvim.
# Usage: install_neovim_release <minimum version>
install_neovim_release() {
  local minimum="$1" version tmp target installed="" link="$HOME/.local/bin/nvim"
  local -a unpacked
  if [[ -e "$link" && ! -L "$link" ]]; then
    warning "$link is not a symlink, leaving it alone"
    return 1
  fi

  version=$(get_config "urls.json" ".releases.neovim.version" "release")
  target="$HOME/.local/opt/nvim-$version"
  tmp=$(mktemp -d) || return 1
  if ! unpack_linux_release neovim "$tmp"; then
    rm -rf "$tmp"
    return 1
  fi
  unpacked=("$tmp"/nvim-*(N/))
  # A release built for a newer glibc unpacks but does not run.
  installed=$(nvim_version "${unpacked[1]:-$tmp}/bin/nvim") || installed=""
  if [[ -z "$installed" ]] || ! version_at_least "$installed" "$minimum"; then
    rm -rf "$tmp"
    warning "The Neovim $version release does not work on this system"
    return 1
  fi

  mkdir -p "${target:h}" "${link:h}" \
    && rm -rf "$target" \
    && mv "${unpacked[1]}" "$target" \
    && ln -sfn "$target/bin/nvim" "$link" || {
    rm -rf "$tmp"
    return 1
  }
  rm -rf "$tmp"
  rehash
}

# The pre-commit hook runs `gitleaks git`, which older versions do not have.
gitleaks_works_for_hook() {
  gitleaks git --help &>/dev/null
}

# Debian and Ubuntu package a gitleaks that is too old for the hook, and other distributions
# may not have it at all. Without a usable one the hook rejects every commit.
ensure_linux_gitleaks() {
  if gitleaks_works_for_hook; then
    success "gitleaks works for the pre-commit hook"
  elif install_linux_binary gitleaks git --help; then
    success "gitleaks installed in $HOME/.local/bin"
  else
    report_failure gitleaks "the pre-commit hook needs version 8.19 or newer"
  fi
}

install_linux_packages() {
  progress "Installing packages for Linux..."

  # Update package manager. A stale package list or an unreachable mirror is no reason to stop.
  case "$PKG_MANAGER" in
    apt) sudo apt-get update ;;
    dnf | yum) sudo dnf upgrade -y ;;
    pacman) sudo pacman -Syu --noconfirm ;;
    *) warning "Cannot update unknown package manager" ;;
  esac || warning "Could not update the package lists, continuing"

  # Core packages (varies by distro) - load from config if available
  local -a packages

  if has_config "packages.json" 2>/dev/null; then
    info "Loading package lists from config/packages.json..."
    case "$PKG_MANAGER" in
      apt) load_config_array packages "packages.json" ".apt" ;;
      dnf | yum) load_config_array packages "packages.json" ".dnf" ;;
      pacman) load_config_array packages "packages.json" ".pacman" ;;
    esac
  fi

  # Fallback to hardcoded if config loading failed or returned empty
  if [[ ${#packages[@]} -eq 0 ]]; then
    case "$PKG_MANAGER" in
      apt)
        packages=(
          "build-essential" "git" "curl" "wget" "tmux" "neovim" "ripgrep"
          "fd-find" "bat" "fzf" "jq" "tree" "gnupg" "unzip" "python3-pip"
          "python3-venv" "cargo"
        )
        ;;
      dnf | yum)
        packages=(
          "gcc" "gcc-c++" "make" "git" "curl" "wget" "tmux" "neovim"
          "ripgrep" "fd-find" "bat" "fzf" "jq" "tree" "gnupg2" "unzip"
          "python3-pip"
        )
        ;;
      pacman)
        packages=(
          "base-devel" "git" "curl" "wget" "tmux" "neovim" "ripgrep" "fd"
          "bat" "fzf" "jq" "tree" "gnupg" "unzip" "python-pip" "gitleaks"
        )
        ;;
      *)
        warning "Unknown package manager: $PKG_MANAGER"
        return 1
        ;;
    esac
  fi

  # Install packages
  if [[ ${#packages[@]} -gt 0 ]]; then
    info "Installing packages: ${packages[*]}"
    linux_install "${packages[@]}" \
      || report_failure "$PKG_MANAGER packages" "some packages failed to install"
  fi

  # Not every supported release has these. One unknown name fails the whole transaction,
  # so each gets its own.
  local -a optional_packages
  load_config_array optional_packages "packages.json" ".linux_optional"
  if [[ ${#optional_packages[@]} -eq 0 ]]; then
    optional_packages=("git-delta")
  fi
  local pkg
  for pkg in "${optional_packages[@]}"; do
    linux_install "$pkg" || {
      FAILED_ITEMS+=("$pkg")
      warning "$pkg is not available from $PKG_MANAGER, skipping"
    }
  done

  # The commands installed below go here, and a fresh login shell may not have it yet.
  export PATH="$HOME/.local/bin:$PATH"
  link_debian_command_names
  ensure_linux_neovim
  ensure_linux_gitleaks

  # Install Starship
  if [[ -z "${SKIP_STARSHIP:-}" ]] && ! command -v starship &>/dev/null; then
    lib_load installer
    installer_run starship sh -- -y || report_failure starship
  fi

  # Install lazygit
  if ! command -v lazygit &>/dev/null; then
    info "Installing lazygit..."
    case "$PKG_MANAGER" in
      apt)
        # For Ubuntu/Debian - install from GitHub releases
        local lazygit_api_url
        lazygit_api_url=$(get_config "urls.json" ".apis.lazygit_releases" "https://api.github.com/repos/jesseduffield/lazygit/releases/latest")
        # `|| LAZYGIT_VERSION=""`: under set -euo pipefail a failed curl (e.g. the
        # GitHub API rate-limiting a shared CI runner) would otherwise exit the
        # whole script here instead of reaching the skip-with-warning below.
        LAZYGIT_VERSION=$(curl -sf "$lazygit_api_url" | jq -r '.tag_name' | sed 's/v//') \
          || LAZYGIT_VERSION=""
        if [[ -z "$LAZYGIT_VERSION" || "$LAZYGIT_VERSION" == "null" ]]; then
          report_failure lazygit "could not fetch its version (GitHub API rate limit?)"
        else
          # Match the lazygit release asset for the current architecture so
          # ARM Linux doesn't silently get an x86_64 binary.
          local lazygit_arch
          case "$(uname -m)" in
            aarch64 | arm64) lazygit_arch="arm64" ;;
            armv7l | armv6l) lazygit_arch="armv6" ;;
            i386 | i686) lazygit_arch="32-bit" ;;
            *) lazygit_arch="x86_64" ;;
          esac
          # Wrap in if/else to handle download/extraction failures gracefully
          # This prevents flaky CI failures due to network issues
          if curl -fLo lazygit.tar.gz "https://github.com/jesseduffield/lazygit/releases/latest/download/lazygit_${LAZYGIT_VERSION}_Linux_${lazygit_arch}.tar.gz" && \
             tar xf lazygit.tar.gz lazygit 2>/dev/null && \
             sudo install lazygit /usr/local/bin; then
            rm -f lazygit lazygit.tar.gz
            success "lazygit installed"
          else
            rm -f lazygit lazygit.tar.gz
            report_failure lazygit "could not download or install the GitHub release"
          fi
        fi
        ;;
      dnf | yum)
        # For Fedora/RHEL
        if sudo dnf copr enable atim/lazygit -y && sudo dnf install -y lazygit; then
          success "lazygit installed"
        else
          report_failure lazygit
        fi
        ;;
      pacman)
        # For Arch Linux
        if sudo pacman -S --noconfirm lazygit; then
          success "lazygit installed"
        else
          report_failure lazygit
        fi
        ;;
      *)
        warning "Cannot install lazygit for unknown package manager"
        ;;
    esac
  else
    success "lazygit already installed"
  fi

  # Install Terminal Emulators (Linux) - Both Alacritty and WezTerm
  if [[ "$INSTALL_MODE" == "full" ]]; then
    # Install Alacritty
    if ! command -v alacritty &>/dev/null; then
      info "Installing Alacritty..."
      case "$PKG_MANAGER" in
        apt)
          # For Ubuntu/Debian - using cargo for latest version
          if command -v cargo &>/dev/null; then
            sudo apt-get install -y cmake pkg-config libfreetype6-dev libfontconfig1-dev \
              libxcb-xfixes0-dev libxkbcommon-dev python3 \
              && cargo install alacritty \
              || report_failure Alacritty
          else
            # Try snap as fallback
            sudo snap install alacritty --classic 2>/dev/null || report_failure Alacritty
          fi
          ;;
        dnf | yum)
          # For Fedora/RHEL
          sudo dnf install -y alacritty || report_failure Alacritty
          ;;
        pacman)
          # For Arch Linux
          sudo pacman -S --noconfirm alacritty || report_failure Alacritty
          ;;
        *)
          warning "Cannot install Alacritty for unknown package manager"
          ;;
      esac
    else
      success "Alacritty already installed"
    fi

    # Install WezTerm
    if ! command -v wezterm &>/dev/null; then
      info "Installing WezTerm..."
      case "$PKG_MANAGER" in
        apt)
          # For Ubuntu/Debian
          local wezterm_key_url wezterm_repo_url
          wezterm_key_url=$(get_config "urls.json" ".repositories.wezterm_apt_key" "https://apt.fury.io/wez/gpg.key")
          wezterm_repo_url=$(get_config "urls.json" ".repositories.wezterm_apt_repo" "https://apt.fury.io/wez/")
          if curl -fsSL "$wezterm_key_url" \
            | sudo gpg --yes --dearmor -o /usr/share/keyrings/wezterm-fury.gpg \
            && echo "deb [signed-by=/usr/share/keyrings/wezterm-fury.gpg] ${wezterm_repo_url} * *" \
            | sudo tee /etc/apt/sources.list.d/wezterm.list >/dev/null \
            && sudo apt-get update \
            && sudo apt-get install -y wezterm; then
            success "WezTerm installed"
          else
            # Without its key the repository makes every later `apt-get update` fail
            sudo rm -f /etc/apt/sources.list.d/wezterm.list || true
            report_failure WezTerm
          fi
          ;;
        dnf | yum)
          # For Fedora/RHEL
          sudo dnf copr enable -y wezfurlong/wezterm-nightly \
            && sudo dnf install -y wezterm \
            || report_failure WezTerm
          ;;
        pacman)
          # For Arch Linux
          sudo pacman -S --noconfirm wezterm || {
            # Try AUR if not in official repos
            if command -v yay &>/dev/null; then
              yay -S --noconfirm wezterm || report_failure WezTerm
            else
              report_failure WezTerm "not in the official repositories, install it from the AUR"
            fi
          }
          ;;
        *)
          warning "Cannot install WezTerm for unknown package manager"
          local wezterm_docs_url
          wezterm_docs_url=$(get_config "urls.json" ".documentation.wezterm_linux_install" "https://wezfurlong.org/wezterm/install/linux.html")
          info "Visit $wezterm_docs_url for manual installation"
          ;;
      esac
    else
      success "WezTerm already installed"
    fi
  fi

  # Install Rust
  if ! command -v rustup &>/dev/null && [[ "$INSTALL_MODE" == "full" ]]; then
    lib_load installer
    installer_run rust sh -- -y || report_failure Rust
    if [[ -f "$HOME/.cargo/env" ]]; then
      source "$HOME/.cargo/env"
    fi
  fi

  # Ensure rustfmt is installed (comes with rustup but make sure it's available)
  if command -v rustup &>/dev/null; then
    rustup component add rustfmt 2>/dev/null || info "rustfmt already installed"
  fi

  # Install tree-sitter CLI via cargo
  if command -v cargo &>/dev/null; then
    if ! command -v tree-sitter &>/dev/null; then
      info "Installing tree-sitter CLI..."
      cargo install tree-sitter-cli || report_failure "tree-sitter CLI"
    else
      success "tree-sitter CLI already installed"
    fi
  else
    warning "Cargo not found, cannot install tree-sitter CLI"
    warning "Install Rust/Cargo and run: cargo install tree-sitter-cli"
  fi

  success "Linux packages installed"
}

setup_linux() {
  install_linux_packages

  # Skip Homebrew on Linux - use native package managers instead
  # Homebrew on Linux is optional and often not needed with good native package managers
  info "Using native package manager for Linux (Homebrew not required)"
}

# Cross-platform setup functions
# Common functionality for shell, languages, and development tools

setup_shell() {
  progress "Setting up Zsh..."

  if [[ "${SHELL:-}" != *zsh* ]]; then
    set_login_shell
  fi

  # zshrc clones Zinit when the first interactive shell starts. Zinit's own installer would
  # also append its loader to ~/.zshrc, which is a link into this repository.
}

# Make zsh the login shell. A wrong path here would lock the user out of new terminals, so
# use only a zsh that runs and that the system accepts as a login shell.
set_login_shell() {
  local zsh_path=/bin/zsh
  if [[ "$OS" != "macos" ]]; then
    zsh_path=$(command -v zsh) || zsh_path=""
  fi
  if [[ ! -x "$zsh_path" ]] || ! grep -qxF -- "$zsh_path" /etc/shells; then
    warning "Not changing the login shell: '$zsh_path' is not listed in /etc/shells"
    return 0
  fi

  info "Setting $zsh_path as the login shell..."
  chsh -s "$zsh_path" \
    || warning "Could not change the login shell. Run this yourself: chsh -s $zsh_path"
}

# Print the newest installed pyenv Python that is 3.10 or later. Prints nothing without one.
newest_pyenv_python() {
  local -a versions
  versions=(${(f)"$(pyenv versions --bare 2>/dev/null)"})
  # Plain versions only, not virtualenvs such as 3.13.6/envs/x
  versions=(${(M)versions:#3.<10->.<->})
  versions=(${(On)versions})
  print -r -- "${versions[1]:-}"
}

# Make sure `python3` is a recent one, without changing a version the user has chosen.
setup_pyenv_python() {
  local current chosen series system_version
  current=$(pyenv global 2>/dev/null) || current=""
  current="${current%%$'\n'*}"
  if [[ -n "$current" && "$current" != "system" ]]; then
    info "pyenv already uses Python $current, leaving it alone"
    return 0
  fi

  chosen=$(newest_pyenv_python)
  if [[ -n "$chosen" ]]; then
    info "Found existing Python $chosen, using it"
    pyenv global "$chosen" || report_failure "Python $chosen" "could not make it the default"
    return 0
  fi

  if command -v python3 &>/dev/null; then
    system_version=$(python3 --version 2>/dev/null) || system_version=""
    if [[ "${system_version#Python }" == 3.<10->* ]]; then
      info "System $system_version is sufficient, using it"
      return 0
    fi
  fi

  warning "No suitable Python found, will attempt installation"
  info "Press Ctrl+C within 5 seconds to skip Python installation..."
  sleep 5

  # Update pyenv to ensure latest Python versions are available
  # Corporate firewalls may block updates, so continue on failure
  info "Updating pyenv to get latest Python versions..."
  brew update && brew upgrade pyenv 2>/dev/null || true

  local -a available matches
  available=(${(f)"$(pyenv install --list 2>/dev/null)"})
  available=(${available//[[:space:]]/})
  for series in \
    "$(get_config "timeouts.json" ".versions.python_preferred" "3.13")" \
    "$(get_config "timeouts.json" ".versions.python_fallback" "3.12")"; do
    matches=(${(M)available:#${series}.<->})
    matches=(${(On)matches})
    chosen="${matches[1]:-}"
    [[ -n "$chosen" ]] && break
  done

  if [[ -n "$chosen" ]]; then
    info "Installing Python $chosen (this may take 5-10 minutes)..."
    warning "Python is being compiled from source. This is normal but can be slow."
    info "To speed up future installs, consider using python-build with precompiled binaries"

    # Compilation can hang on corporate networks or fail due to security restrictions,
    # so limit it and show its progress.
    local python_install_timeout
    python_install_timeout=$(get_config "timeouts.json" ".python.install" "600")
    if run_with_timeout "$python_install_timeout" pyenv install -v "$chosen" \
      && pyenv global "$chosen"; then
      success "Python $chosen configured"
      return 0
    fi
  fi

  report_failure "Python ${chosen:-3.10+}" "it could not be found, built or made the default"
  info "This can happen due to corporate security or network issues"
  if [[ -n "${system_version:-}" ]]; then
    info "Using system Python $system_version"
  fi
}

setup_python() {
  progress "Setting up Python environment..."

  # Use PyPy on work machines to avoid compilation issues
  # Corporate environments often have restricted build tools or network access
  # PyPy provides a faster alternative that doesn't require compilation
  if [[ "${IS_WORK_MACHINE:-false}" == true ]]; then
    info "Work machine detected - using PyPy to avoid compilation"

    if command -v pypy3 &>/dev/null; then
      info "PyPy3 already installed: $(pypy3 --version)"
      success "Python environment configured (PyPy)"
      return 0
    fi

    # Install PyPy via Homebrew
    if [[ "$OS" == "macos" ]] && command -v brew &>/dev/null; then
      info "Installing PyPy3 via Homebrew..."
      run_logged brew install pypy3 || report_failure PyPy3 "$LAST_ERROR"

      # Create python3 symlink to pypy3 for compatibility
      if command -v pypy3 &>/dev/null; then
        info "Creating python3 -> pypy3 symlink for compatibility"
        mkdir -p "$HOME/.local/bin"
        ln -sf "$(which pypy3)" "$HOME/.local/bin/python3"
        success "PyPy3 configured for work environment"
        return 0
      fi
    fi

    # Fall back to system Python if PyPy installation fails
    if command -v python3 &>/dev/null; then
      warning "PyPy installation failed, using system Python"
      info "System Python: $(python3 --version)"
      success "Python environment configured (system)"
      return 0
    fi
  fi

  # Personal machine - use regular Python setup
  if [[ "$OS" == "macos" ]] && command -v pyenv &>/dev/null; then
    setup_pyenv_python
  fi

  # Install global Python packages
  if command -v pip3 &>/dev/null; then
    # Determine pip install flags based on environment
    # PEP 668 (externally managed) requires --break-system-packages on modern Python
    local pip_flags=""
    if pip3 install --help 2>&1 | grep -q "break-system-packages"; then
      pip_flags="--break-system-packages"
    fi

    # Load pip packages from config if available
    local -a pip_required pip_optional
    local pynvim_min_version="0.6.0"

    if has_config "packages.json" 2>/dev/null; then
      load_config_array pip_required "packages.json" ".pip.required"
      load_config_array pip_optional "packages.json" ".pip.optional"
    fi

    # Get pynvim minimum version from config
    if has_config "timeouts.json" 2>/dev/null; then
      local config_pynvim_min
      config_pynvim_min=$(get_config "timeouts.json" ".versions.pynvim_min" "0.6.0")
      [[ -n "$config_pynvim_min" ]] && pynvim_min_version="$config_pynvim_min"
    fi

    # Fallback to hardcoded if config loading failed
    if [[ ${#pip_required[@]} -eq 0 ]]; then
      pip_required=("pynvim>=${pynvim_min_version}")
    fi
    if [[ ${#pip_optional[@]} -eq 0 ]]; then
      pip_optional=(
        "black" "ruff" "mypy" "ipython" "yapf" "autopep8" "isort"
        "sqlparse" "cmake-format" "toml-sort" "beautysh"
      )
    fi

    # pynvim is ESSENTIAL for Neovim's Python integration
    # Install to system Python that Neovim uses (not --user which may not be in path)
    info "Installing pynvim for Neovim Python integration..."
    # The --user flag is the fallback
    if run_logged pip3 install $pip_flags --upgrade "pynvim>=${pynvim_min_version}" \
      || run_logged pip3 install --user --upgrade "pynvim>=${pynvim_min_version}"; then
      success "pynvim installed successfully"
    else
      local pynvim_error="$LAST_ERROR" pynvim_package=""
      if [[ "$OS" == "linux" ]]; then
        info "Installing pynvim with pip failed, trying the system package manager..."
        case "$PKG_MANAGER" in
          apt) pynvim_package="python3-pynvim" ;;
          dnf | yum) pynvim_package="python3-neovim" ;;
          pacman) pynvim_package="python-pynvim" ;;
        esac
      fi
      if [[ -z "$pynvim_package" ]] || ! linux_install "$pynvim_package"; then
        report_failure pynvim "$pynvim_error"
      fi
    fi

    # Install other Python packages (these are optional, use --user to avoid permission issues)
    for pkg in "${pip_optional[@]}"; do
      run_logged pip3 install --user "$pkg" \
        || run_logged pip3 install $pip_flags "$pkg" \
        || report_failure "$pkg" "$LAST_ERROR"
    done
  fi

  success "Python environment configured"
}

setup_go_tools() {
  progress "Setting up Go tools and formatters..."

  if command -v go &>/dev/null; then
    info "Installing Go tools..."

    # Load Go packages from config if available
    local -a go_packages

    if has_config "packages.json" 2>/dev/null; then
      load_config_array go_packages "packages.json" ".go"
    fi

    # Fallback to hardcoded if config loading failed
    if [[ ${#go_packages[@]} -eq 0 ]]; then
      go_packages=(
        "golang.org/x/tools/cmd/goimports@latest"
        "github.com/google/keep-sorted@latest"
        "github.com/klauspost/asmfmt/cmd/asmfmt@latest"
      )
    fi

    for pkg in "${go_packages[@]}"; do
      local pkg_name="${pkg##*/}"
      pkg_name="${pkg_name%@*}"
      run_logged go install "$pkg" || report_failure "$pkg_name" "$LAST_ERROR"
    done

    success "Go tools installed"
  else
    warning "Go not found, skipping Go tools installation"
    info "Install Go and re-run setup to get Go tools"
  fi
}

setup_ruby_tools() {
  progress "Setting up Ruby tools and formatters..."

  if command -v gem &>/dev/null; then
    info "Installing Ruby gems..."

    # Load Ruby gems from config if available
    local -a gem_packages

    if has_config "packages.json" 2>/dev/null; then
      load_config_array gem_packages "packages.json" ".gem"
    fi

    # Fallback to hardcoded if config loading failed
    if [[ ${#gem_packages[@]} -eq 0 ]]; then
      gem_packages=("rubocop" "rufo")
    fi

    # The directory where gem puts commands by default is on nobody's PATH.
    for pkg in "${gem_packages[@]}"; do
      run_logged gem install --bindir "$HOME/.local/bin" "$pkg" \
        || report_failure "$pkg" "$LAST_ERROR"
    done

    success "Ruby tools installed"
  else
    warning "Ruby/gem not found, skipping Ruby tools installation"
  fi
}

setup_node() {
  progress "Setting up Node.js environment..."

  # fnm manages Node: zshrc activates it, and update.sh moves it to each new LTS version. On
  # macOS it is one of the Homebrew packages. Its own installer would edit ~/.zshrc, which is
  # a link into this repository.
  if [[ "$OS" == "linux" ]] && ! command -v fnm &>/dev/null; then
    install_linux_binary fnm --version || report_failure fnm "could not install its release"
  fi

  if command -v fnm &>/dev/null; then
    if fnm default &>/dev/null; then
      info "fnm already has a default Node.js version, leaving it alone"
    else
      info "Installing the latest LTS version of Node.js..."
      run_logged fnm install --lts && run_logged fnm default lts-latest \
        || report_failure "Node.js LTS" "$LAST_ERROR"
    fi
    # Put that version first in PATH for the rest of this script
    eval "$(fnm env --shell zsh)"
  else
    warning "fnm is not installed, using the Node.js that is on PATH"
  fi

  # Install global npm packages for Neovim and formatters, regardless of OS
  if command -v npm &>/dev/null; then
    info "Installing global npm packages for Neovim and formatters..."

    # Load npm packages from config if available
    local -a npm_packages

    if has_config "packages.json" 2>/dev/null; then
      load_config_array npm_packages "packages.json" ".npm"
    fi

    # Fallback to hardcoded if config loading failed
    if [[ ${#npm_packages[@]} -eq 0 ]]; then
      npm_packages=("neovim" "eslint" "@fsouza/prettierd" "@mermaid-js/mermaid-cli")
    fi

    for pkg in "${npm_packages[@]}"; do
      run_logged npm install -g "$pkg" || report_failure "$pkg" "$LAST_ERROR"
    done
  else
    warning "npm not found, skipping global package installation for Neovim and formatters."
  fi

  success "Node.js environment configured"
}

create_symlinks() {
  progress "Creating dotfile symlinks..."

  # Run the symlink creation script
  local -a link_args
  [[ "$DRY_RUN" == true ]] && link_args=(--dry-run)
  if [[ -f "$SCRIPT_DIR/symlinks.sh" ]]; then
    zsh "$SCRIPT_DIR/symlinks.sh" "${link_args[@]}"
  else
    error "Symlink script not found"
    return 1
  fi

  if [[ "$DRY_RUN" != true ]]; then
    success "Symlinks created"
  fi
}

setup_neovim() {
  progress "Setting up Neovim..."

  if ! command -v nvim &>/dev/null; then
    warning "nvim is not on PATH, skipping its plugins. Run nvim once after installing it."
    return 0
  fi

  # Startup installs missing plugins at the commits in lazy-lock.json, and `restore` moves
  # the ones already there to those commits. `sync` would update them past the lockfile.
  # lazy.nvim does not exit non-zero when a clone fails, so ask it what is missing.
  local missing_check="lua local ok, err = pcall(function()
    local missing = {}
    for _, plugin in ipairs(require('lazy').plugins()) do
      if plugin.url and not plugin._.installed then
        table.insert(missing, plugin.name)
      end
    end
    assert(#missing == 0, 'missing plugins: ' .. table.concat(missing, ', '))
  end)
  if not ok then
    io.stderr:write(tostring(err), '\\n')
    vim.cmd.cquit()
  end"
  missing_check="${missing_check//$'\n'/ }"

  # lazy.nvim drops a plugin from the lockfile when its clone fails, so keep a copy.
  local lockfile="$DOTFILES_DIR/src/neovim/lazy-lock.json" pinned="" ok=true
  [[ -f "$lockfile" ]] && pinned=$(<"$lockfile")
  nvim --headless "+Lazy! restore" +qa </dev/null >>"$LOG_FILE" 2>&1 \
    && nvim --headless "+$missing_check" +qa </dev/null >>"$LOG_FILE" 2>&1 \
    || ok=false
  if [[ -n "$pinned" && "$(<"$lockfile")" != "$pinned" ]]; then
    print -r -- "$pinned" >|"$lockfile"
  fi

  if [[ "$ok" == true ]]; then
    success "Neovim configured"
  else
    FAILED_ITEMS+=("Neovim plugins")
    warning "Some Neovim plugins were not installed. Start nvim to retry; details: $LOG_FILE"
  fi
}

setup_tmux() {
  progress "Setting up tmux..."

  # The tmux configuration is minimal and doesn't use plugins
  # Just ensure tmux config is linked
  info "Using minimal tmux configuration (no plugins)"

  # Create tmux config directory if needed
  [[ ! -d "$HOME/.config/tmux" ]] && mkdir -p "$HOME/.config/tmux"

  success "tmux configured"
}

# Main execution flow
# Coordinate setup based on detected system and user preferences

main() {
  # Initialize IS_WORK_MACHINE early to prevent unbound variable errors in strict mode
  # Will be properly detected later by detect_work_environment() function
  IS_WORK_MACHINE=false

  echo "════════════════════════════════════════════════════════════════════"
  echo "       🚀 DOTFILES UNIFIED SETUP"
  echo "════════════════════════════════════════════════════════════════════"
  echo ""

  info "Setup mode: $INSTALL_MODE"
  [[ "$DRY_RUN" == true ]] || info "Log file: $LOG_FILE"
  echo ""

  # Detect system
  detect_system

  # Display corporate environment warnings to help users understand potential issues
  # Work environments often have restrictive security policies that affect installation
  if [[ "${IS_WORK_MACHINE:-false}" == true ]]; then
    echo ""
    warning "═══════════════════════════════════════════════════════════════"
    warning "   WORK MACHINE DETECTED: Corporate Environment Settings Active"
    warning "═══════════════════════════════════════════════════════════════"
    info "• Homebrew packages may timeout or fail due to corporate policies"
    info "• Use --skip-brew to skip package installation if it hangs"
    info "• PyPy will be used instead of compiling Python from source"
    info "• Work-specific configurations will be applied"
    echo ""

    # Check for corporate Homebrew configurations that need special handling
    # Some corporate environments force non-standard Homebrew paths
    if [[ -n "${HOMEBREW_CELLAR:-}" ]] && [[ "${HOMEBREW_CELLAR:-}" == "/usr/local/Homebrew/Cellar" ]]; then
      warning "Corporate Homebrew environment detected. Applying workarounds."
    fi
  fi

  # Create necessary directories
  if [[ "$DRY_RUN" != true ]]; then
    mkdir -p "$HOME/.config" "$HOME/.local/bin" "$HOME/.cache"
  fi

  case "$INSTALL_MODE" in
    full)
      info "Running full installation..."

      # OS-specific setup
      if [[ "$OS" == "macos" ]]; then
        setup_macos
      else
        setup_linux
      fi

      # Common setup
      setup_shell
      create_symlinks
      setup_python
      setup_go_tools
      setup_ruby_tools
      setup_node
      setup_neovim
      setup_tmux

      # Install git hooks
      if [[ -f "$DOTFILES_DIR/src/git/install-git-hooks" ]]; then
        zsh "$DOTFILES_DIR/src/git/install-git-hooks" || report_failure "git hooks"
        gitleaks_works_for_hook \
          || warning "Commits here will be rejected until gitleaks 8.19 or newer is installed"
      fi
      ;;

    core)
      info "Running core installation..."

      # Minimal OS setup. Honor --skip-brew here too: CI/e2e and work
      # machines invoke `--core --skip-brew` expecting no brew activity.
      if [[ "$OS" == "macos" ]]; then
        if [[ "$SKIP_BREW_PACKAGES" != "true" ]]; then
          setup_macos_xcode
          setup_homebrew
          install_brew_packages formula 0 git git-delta neovim tmux starship ripgrep fd
        else
          info "Skipping Homebrew setup and packages (--skip-brew)"
        fi
      else
        install_linux_packages
      fi

      setup_shell
      create_symlinks
      ;;

    symlinks)
      info "Creating symlinks only..."
      create_symlinks
      ;;
  esac

  if [[ "$DRY_RUN" == true ]]; then
    info "Dry run: no links were created"
    return 0
  fi

  echo ""
  echo "════════════════════════════════════════════════════════════════════"
  # Everything reported is optional, so the exit status stays 0.
  if (( ${#FAILED_ITEMS[@]} > 0 )); then
    warning "Setup finished with failures (${#FAILED_ITEMS[@]}): ${(j:, :)FAILED_ITEMS}"
  else
    success "✨ Setup complete!"
  fi
  echo ""
  local -a steps=("Restart your terminal or run: source ~/.zshrc")
  # Until the first theme is set, the terminals, tmux and the prompt have stock colors.
  if [[ ! -f "${XDG_CONFIG_HOME:-$HOME/.config}/theme/current-theme.sh" ]]; then
    steps+=("Run: theme to set the colors of the terminals, tmux, Neovim and the prompt")
  fi
  steps+=(
    "Run: nvim to finish plugin installation"
    "Check the log file for any warnings: $LOG_FILE"
  )
  local private_setup=".dotfiles/.dotfiles.private/bin/setup"
  if [[ -x "$HOME/$private_setup" ]]; then
    steps+=("Run: ~/$private_setup for work configs and tmuxinator templates")
  fi
  echo "Next steps:"
  local -i i
  for (( i = 1; i <= ${#steps[@]}; i++ )); do
    echo "  $i. ${steps[i]}"
  done
  echo "════════════════════════════════════════════════════════════════════"
}

# Run only when executed, so that tests can source this file and call one function.
if [[ "$ZSH_EVAL_CONTEXT" != *:file* ]]; then
  main "$@"
fi
