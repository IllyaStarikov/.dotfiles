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
#   --docker-prune  Also delete unused Docker containers, images, volumes, networks
#
# EXIT STATUS:
#   0 when every step succeeded, 1 when a step failed (the summary names it).
#   A dry run changes nothing and exits 0.
#
# UPDATES:
#   - System: macOS updates, Linux package managers
#   - Packages: Homebrew, apt, dnf, pacman
#   - Languages: Node, Python, Ruby, Go, Rust
#   - Tools: Neovim plugins, shell plugins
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
DOCKER_PRUNE=false
INTERRUPTED=false

# Track update status
UPDATED_LIST=""
FAILED_LIST=""

# Source dotfiles library (provides colors, is_macos, is_linux, command_exists)
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DOTFILES_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
source "${DOTFILES_DIR}/src/lib/init.zsh"

# Running this script is the confirmation. Without this, `brew upgrade` stops at a [y/n]
# prompt whenever something is outdated, and every later step waits for the answer.
export HOMEBREW_NO_ASK=1

# A container or a minimal system can be used as root, and may have no sudo then.
if ! command_exists sudo && [[ "$(id -u)" == 0 ]]; then
    sudo() { "$@"; }
fi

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

# Run a command whose output is only information. Tools such as `npm outdated`
# and `dnf check-update` use their exit status to say that updates exist.
report() {
    "$@" || true
}

# Remove files that are safe to lose. Neovim swap files are not: this config
# writes none, so one that exists is some other session's only recovery copy.
cleanup() {
    if [[ "${DRY_RUN}" == true ]]; then
        echo "[DRY RUN] Would remove old Neovim logs, .zcompdump and .DS_Store files"
        return 0
    fi

    # Remove Neovim logs that are a month old or have grown large
    find ~/.local/state/nvim -name "*.log" -type f \( -mtime +30 -o -size +10240k \) \
        -exec rm -f {} + 2>/dev/null || true

    # Regenerate zsh completion dump
    rm -f ~/.zcompdump*(N) 2>/dev/null || true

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
  --docker-prune     Also delete stopped Docker containers, unused images built
                     over 7 days ago, unused networks and anonymous volumes

WHAT GETS UPDATED:
  System:    OS packages, Mac App Store
  Packages:  Homebrew formulae and casks
  Languages: pipx, npm, gem, cargo, go
  Tools:     Neovim, Zsh plugins, dotfiles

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
    --docker-prune)
      DOCKER_PRUNE=true
      shift
      ;;
    *)
      echo -e "${RED}Unknown option: $1${NC}"
      usage
      exit 1
      ;;
  esac
done

# On interrupt, say what was done so far. Do not start deleting files.
trap 'INTERRUPTED=true; show_summary; exit 130' INT TERM

echo -e "${GREEN}🚀 Universal System Update${NC}"
if is_macos; then
    echo "OS: macOS"
elif is_linux; then
    echo "OS: Linux"
    echo "Package Manager: $(detect_package_manager)"
else
    echo "OS: Unknown"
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
            report mas outdated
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
            echo "From the package lists of the last 'apt-get update':"
            report apt list --upgradable
        else
            update_with_fallback "APT update" sudo apt-get update
            update_with_fallback "APT upgrade" sudo apt-get upgrade -y
            update_with_fallback "APT autoremove" sudo apt-get autoremove -y
        fi
        ;;
      dnf)
        echo "Updating DNF packages..."
        if [[ "${DRY_RUN}" == true ]]; then
            report dnf check-update
        else
            update_with_fallback "DNF upgrade" sudo dnf upgrade -y
            update_with_fallback "DNF autoremove" sudo dnf autoremove -y
        fi
        ;;
      pacman)
        echo "Updating Pacman packages..."
        if [[ "${DRY_RUN}" == true ]]; then
            report pacman -Qu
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
    echo "From the package lists of the last 'brew update':"
    HOMEBREW_NO_AUTO_UPDATE=1 report brew outdated
  else
    update_with_fallback "Homebrew update" brew update

    # Without a name this upgrades formulae and casks
    update_with_fallback "Homebrew upgrade" brew upgrade

    # Comprehensive Homebrew cleanup
    echo "Performing Homebrew cleanup..."
    update_with_fallback "Homebrew cleanup" brew cleanup -s
    update_with_fallback "Homebrew autoremove" brew autoremove

    # Doctor also names deprecated and disabled packages. It exits 1 for any
    # warning, so it does not count as a failed step.
    echo "Homebrew doctor (for information):"
    report brew doctor

    # Refresh font cache after Homebrew updates (fonts may have been installed/updated)
    if command_exists fc-cache; then
      echo "Refreshing font cache..."
      update_with_fallback "Font cache refresh" fc-cache -fv
    fi
  fi
}

# Print the global npm packages of a Node version that fnm manages, one per line
npm_globals() {
  local root
  root="$(fnm exec --using="$1" npm root -g 2>/dev/null)" || return 0
  [[ -d "$root" ]] || return 0
  local -a dirs=("$root"/[^@]*(N-/) "$root"/@*/*(N-/))
  print -rl -- "${dirs[@]#$root/}"
}

# Move the default Node to the latest LTS. This runs before the npm step, which
# updates the packages of the default version.
update_node() {
  if ! command_exists fnm; then
    return
  fi

  echo "Updating Node.js via fnm to latest LTS..."
  local previous current
  previous="$(fnm default 2>/dev/null)" || previous=""
  update_with_fallback "fnm Node.js update" fnm install --lts
  update_with_fallback "Setting default Node.js version" fnm default lts-latest
  current="$(fnm default 2>/dev/null)" || current=""

  if [[ -z "$previous" || "$previous" == "$current" ]]; then
    return
  fi

  # Each Node version has its own global packages.
  echo -e "${YELLOW}The default Node changed from $previous to $current.${NC}"
  local -a before after
  before=("${(@f)$(npm_globals "$previous")}")
  after=("${(@f)$(npm_globals "$current")}" npm corepack)
  before=("${(@)before:|after}")
  if [[ -n "${before[*]}" ]]; then
    echo "To install the global packages that only $previous has, run:"
    echo "  fnm exec --using=default npm install -g ${before[*]}"
  fi
}

# Update npm and the global packages of the default Node
update_npm() {
  # This shell's PATH still points at the Node it started with, so when fnm has
  # a default version, run npm under that one.
  local -a node_env=()
  if command_exists fnm && fnm default &>/dev/null; then
    node_env=(fnm exec --using=default)
  elif ! command_exists npm; then
    return
  fi

  echo "Updating npm packages..."
  if [[ "${DRY_RUN}" == true ]]; then
    report "${node_env[@]}" npm outdated -g
  else
    update_with_fallback "npm global update" "${node_env[@]}" npm update -g
    # Skip npm self-update if managed by Homebrew (causes EEXIST errors)
    if [[ "$("${node_env[@]}" which npm)" != /opt/homebrew/* ]]; then
      update_with_fallback "npm self-update" "${node_env[@]}" npm install -g npm@latest
    fi
  fi

  # Name the packages from config/packages.json that this Node does not have
  local root package
  root="$("${node_env[@]}" npm root -g 2>/dev/null)" || root=""
  if [[ -d "$root" ]]; then
    local -a missing=()
    lib_load config
    while IFS= read -r package; do
      [[ -z "$package" || -d "$root/$package" ]] || missing+=("$package")
    done < <(get_config_array packages.json .npm)
    if (( ${#missing} > 0 )); then
      echo "Not installed for this Node, but listed in config/packages.json. To install, run:"
      echo "  ${node_env:+${node_env[*]} }npm install -g ${missing[*]}"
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
  update_npm

  # Ruby/gem - Skip system Ruby (macOS built-in is read-only and deprecated)
  if command_exists gem; then
    # Check if using system Ruby
    if [[ "$(which ruby)" == "/usr/bin/ruby" ]]; then
      echo "Skipping gem updates (system Ruby is read-only, use rbenv/asdf)"
    else
      echo "Updating Ruby gems..."
      if [[ "${DRY_RUN}" == false ]]; then
        # Setup installs its gems with --bindir ~/.local/bin. Here that would put the
        # commands of every updated gem there, over files of the same name. The ones
        # that setup put there run the newest installed version without it.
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

    # Use cargo-update if available (a dry run prints what it would do)
    if [[ "${DRY_RUN}" == true ]] || command_exists cargo-install-update; then
        update_with_fallback "Cargo package update" cargo install-update -a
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
    fi
  fi
}

# Whether a rebase or `git am` has stopped halfway. Usage: rebase_in_progress <git directory>
rebase_in_progress() { [[ -d "$1/rebase-merge" || -d "$1/rebase-apply" ]]; }

# Pull the dotfiles repository. Returns 1 when git refuses.
pull_dotfiles() {
  local repo="$1"
  local git_dir before after
  git_dir="$(git -C "$repo" rev-parse --absolute-git-dir)" || return 1
  before="$(git -C "$repo" rev-parse HEAD)" || return 1

  # Below, a rebase that stops is undone. One that was there before is the user's.
  if rebase_in_progress "$git_dir"; then
    echo "There is an unfinished rebase or 'git am' in $repo. Finish it first."
    return 1
  fi

  # A rebase needs a clean tree, and the plugin sync below leaves the tracked
  # lazy-lock.json modified. A fast-forward works around local edits and stops
  # when upstream changed the same file. No autostash: when its stash conflicts,
  # git exits 0 and leaves conflict markers in files that live programs read.
  if git -C "$repo" diff --quiet --ignore-submodules=all HEAD; then
    if ! git -C "$repo" pull --rebase; then
      if rebase_in_progress "$git_dir"; then
        # The conflict markers may be in the global git config, which is a link into this
        # repository. Git cannot start with those, so it has to do without that file.
        GIT_CONFIG_GLOBAL=/dev/null git -C "$repo" rebase --abort || return 1
        echo "The local commits could not be rebased, so they are as before. Rebase them by hand."
      fi
      return 1
    fi
  else
    echo "There are local edits, so only a fast-forward is possible."
    git -C "$repo" pull --ff-only --no-rebase || return 1
  fi

  after="$(git -C "$repo" rev-parse HEAD)" || return 1
  if [[ "$before" == "$after" ]]; then
    return 0
  fi

  # Check out the submodules that the pull moved. Without --init, one that was
  # never cloned stays that way.
  local -a moved
  moved=(${(f)"$(git -C "$repo" diff --raw "$before" "$after" \
    | awk -F'\t' '/^:160000 160000/ {print $2}')"})
  if (( ${#moved} > 0 )); then
    git -C "$repo" submodule update -- "${moved[@]}" || return 1
  fi

  # Name new files that have no link yet, and links whose file is gone.
  # symlinks.sh moves files that are in its way, so running it is left to the user.
  local links
  links="$("$repo/src/setup/symlinks.sh" --dry-run 2>/dev/null | grep -F '[DRY RUN]' || true)"
  if [[ -n "$links" ]]; then
    echo "$links"
    echo "To apply these changes, run: $repo/src/setup/symlinks.sh"
  fi
}

# Delete unused Docker resources. Only runs when --docker-prune asks for it.
docker_prune() {
  if ! command_exists docker; then
    echo "Docker is not installed, nothing to prune"
  elif [[ "${DRY_RUN}" != true ]] && ! docker info &>/dev/null; then
    echo "Docker daemon not running, skipping cleanup"
  else
    echo "Cleaning up Docker resources..."
    update_with_fallback "Docker container prune" docker container prune -f
    # "until" compares the time an image was built, not when it was last used.
    update_with_fallback "Docker image prune (built >7 days ago)" \
      docker image prune -a --filter "until=168h" -f
    update_with_fallback "Docker volume prune" docker volume prune -f
    update_with_fallback "Docker network prune" docker network prune -f
  fi
}

# Say whether TeX Live has updates. Installing them needs sudo.
check_texlive() {
  echo "Checking TeX Live packages (tlmgr)..."
  local output count
  if ! output="$(tlmgr update --list --machine-readable 2>&1)"; then
    echo -e "${YELLOW}TeX Live check failed:${NC}"
    echo "$output"
    return
  fi

  # Package lines are tab-separated. Status "u" is an update and "a" a package
  # that is new in an installed collection. See MACHINE-READABLE OUTPUT in
  # `tlmgr --help`.
  count="$(echo "$output" | awk -F'\t' '
    { sub(/\r$/, "") }
    $1 == "end-of-updates" { listing = 0 }
    listing && $2 ~ /^[ua]$/ { count++ }
    $1 == "end-of-header" { listing = 1 }
    END { print count + 0 }')"
  if (( count > 0 )); then
    echo "TeX Live updates available: $count. Run 'sudo tlmgr update --all' to install them."
  else
    echo "No TeX Live updates available."
  fi
}

# Update development tools function
update_tools() {
  echo -e "${BLUE}🛠️  Updating development tools...${NC}"

  # dotfiles repository, before the Neovim step so that it uses the new config
  local dotfiles_dir="${DOTFILES:-$HOME/.dotfiles}"
  if [[ -d "${dotfiles_dir}/.git" ]]; then
    echo "Updating dotfiles..."
    if [[ "${DRY_RUN}" == false ]]; then
        update_with_fallback "dotfiles" pull_dotfiles "$dotfiles_dir"
    fi
  fi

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
    check_texlive
  fi

  # pyenv Python Updates
  if command_exists pyenv; then
    echo "Checking for new Python versions..."
    if [[ "${DRY_RUN}" == false ]]; then
        # List available Python versions
        echo "Latest stable Python versions available:"
        pyenv install --list | grep -E "^\s*3\.[0-9]+\.[0-9]+$" | tail -5 || true

        # List Python versions for manual cleanup
        echo "Installed Python versions:"
        report pyenv versions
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
        update_with_fallback "fzf update" git -C "$HOME/.fzf" pull
        update_with_fallback "fzf install" "$HOME/.fzf/install" --all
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

  if [[ "${DRY_RUN}" == true && "${INTERRUPTED}" == false ]]; then
    echo -e "${YELLOW}🔍 DRY RUN COMPLETE${NC}"
    echo "Run without --dry-run to apply updates"
  else
    if [[ "${INTERRUPTED}" == true ]]; then
      echo -e "${YELLOW}⚠️  UPDATE INTERRUPTED${NC}"
    elif [[ -z "${FAILED_LIST}" ]]; then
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

  if [[ "${SKIP_TOOLS}" != true ]]; then
    update_node
  fi

  if [[ "${SKIP_LANGUAGES}" != true ]]; then
    update_languages
  fi

  if [[ "${SKIP_TOOLS}" != true ]]; then
    update_tools
  fi

  if [[ "${DOCKER_PRUNE}" == true ]]; then
    docker_prune
  fi

  # Cleanup, disk report, then summary
  cleanup
  disk_report
  show_summary

  if [[ -n "${FAILED_LIST}" ]]; then
    return 1
  fi

  # Final success message
  if [[ "${DRY_RUN}" == true ]]; then
    return 0
  fi
  echo ""
  echo -e "${GREEN}✅ Update complete!${NC}"
}

main "$@"