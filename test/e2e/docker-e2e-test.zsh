#!/usr/bin/env zsh
# ════════════════════════════════════════════════════════════════════════════════
# Docker E2E Test Script - Runs inside Docker containers
# ════════════════════════════════════════════════════════════════════════════════
#
# DESCRIPTION:
#   This script runs inside Docker containers to perform full E2E testing of
#   the dotfiles setup process in a clean Linux environment.
#
# ENVIRONMENT:
#   Expected to run inside a Docker container with:
#   - DOTFILES_DIR set to /home/testuser/.dotfiles
#   - HOME set to /home/testuser
#   - CI=true
#   - E2E_TEST=true
#
# ════════════════════════════════════════════════════════════════════════════════

setopt ERR_EXIT
setopt NO_UNSET
setopt PIPE_FAIL

# Colors for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly CYAN='\033[0;36m'
readonly BOLD='\033[1m'
readonly NC='\033[0m'

# Test tracking
typeset -g PHASE_COUNT=0
typeset -g PHASE_PASSED=0
typeset -g PHASE_FAILED=0
typeset -g TEST_START_TIME=$(date +%s)
typeset -g REPO_STATE_BEFORE=""

# ────────────────────────────────────────────────────────────────────────────────
# Helper Functions
# ────────────────────────────────────────────────────────────────────────────────

print_header() {
  echo ""
  echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════════${NC}"
  echo -e "${BOLD}${BLUE}$1${NC}"
  echo -e "${BOLD}${BLUE}════════════════════════════════════════════════════════════════════${NC}"
}

print_phase() {
  PHASE_COUNT=$((PHASE_COUNT + 1))
  echo ""
  echo -e "${CYAN}──────────────────────────────────────────────────────────────────${NC}"
  echo -e "${CYAN}Phase $PHASE_COUNT: $1${NC}"
  echo -e "${CYAN}──────────────────────────────────────────────────────────────────${NC}"
}

print_success() {
  echo -e "${GREEN}✓${NC} $1"
}

print_error() {
  echo -e "${RED}✗${NC} $1"
}

print_warning() {
  echo -e "${YELLOW}⚠${NC} $1"
}

print_info() {
  echo -e "${BLUE}ℹ${NC} $1"
}

print_debug() {
  if [[ "${DEBUG:-false}" == true ]]; then
    echo -e "${CYAN}[DEBUG]${NC} $1"
  fi
}

# Run a phase and count its result. The script goes on after a failure, which finish reports.
run_phase() {
  local phase_name="$1"
  local phase_function="$2"

  print_phase "$phase_name"

  if $phase_function; then
    PHASE_PASSED=$((PHASE_PASSED + 1))
    print_success "$phase_name completed"
  else
    PHASE_FAILED=$((PHASE_FAILED + 1))
    print_error "$phase_name failed"
  fi
}

# Run a phase that the later ones depend on. The script ends if it fails.
run_required_phase() {
  local failed_before=$PHASE_FAILED
  run_phase "$@"
  if (( PHASE_FAILED > failed_before )); then
    finish
  fi
}

# Print the result of all phases and exit with it.
finish() {
  print_header "Test Summary"
  echo ""
  echo "Phases Run: $PHASE_COUNT"
  echo "Phases Passed: $PHASE_PASSED"
  echo "Phases Failed: $PHASE_FAILED"
  echo "Duration: $(($(date +%s) - TEST_START_TIME))s"
  echo ""

  if [[ $PHASE_FAILED -eq 0 ]]; then
    print_header "✅ E2E Test Completed Successfully!"
    exit 0
  else
    print_header "❌ E2E Test Failed"
    exit 1
  fi
}

# Print the changes in the repository since the last commit. The image can contain some, because
# it is built from a checkout. The setup links a git configuration, which must not matter here.
repository_state() {
  local -x GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  git -C "$DOTFILES_DIR" status --porcelain --ignore-submodules=all \
    && git -C "$DOTFILES_DIR" diff --ignore-submodules=all HEAD
}

# ────────────────────────────────────────────────────────────────────────────────
# Test Phases
# ────────────────────────────────────────────────────────────────────────────────

phase_system_info() {
  print_info "Operating System: $(cat /etc/os-release | grep PRETTY_NAME | cut -d'"' -f2)"
  print_info "User: $(whoami)"
  print_info "Home Directory: $HOME"
  print_info "Dotfiles Directory: $DOTFILES_DIR"
  print_info "Shell: $(echo "$SHELL")"
  print_info "Zsh Version: $ZSH_VERSION"
  return 0
}

phase_prepare_environment() {
  # Set execute permissions on scripts. The platform-specific
  # `linux.sh` was removed in favor of the unified `install.sh`
  # script which auto-detects the platform; only the existing
  # scripts are listed here.
  local scripts=(
    "${DOTFILES_DIR}/src/setup/install.sh"
    "${DOTFILES_DIR}/src/setup/symlinks.sh"
    "${DOTFILES_DIR}/src/setup/update.sh"
    "${DOTFILES_DIR}/src/setup/uninstall.sh"
    "${DOTFILES_DIR}/test/runner.zsh"
  )

  for script in $scripts; do
    if [[ -f "$script" ]]; then
      chmod +x "$script"
      print_success "Made executable: $(basename "$script")"
    else
      print_warning "Script not found: $script"
    fi
  done

  # Create necessary directories
  mkdir -p "${HOME}/.config"
  mkdir -p "${HOME}/.local/bin"

  REPO_STATE_BEFORE="$(repository_state 2>&1)"
  return 0
}

phase_run_setup() {
  cd "$DOTFILES_DIR"
  print_debug "Current directory: $(pwd)"
  print_debug "Running setup.sh with --core --skip-brew flags"

  # Run the setup script with core packages only (skip brew)
  if ./src/setup/install.sh --core --skip-brew; then
    print_success "Setup script completed"
    return 0
  else
    print_error "Setup script failed"
    return 1
  fi
}

# install.sh ends with 0 when it could not install one of these, and only prints a warning.
phase_verify_installations() {
  local check tool output failed=0
  local -a checks=(
    "git --version"
    "zsh --version"
    "tmux -V"
    "nvim --version"
    "starship --version"
    "lazygit --version"
    "gitleaks git --help" # what the pre-commit hook runs, and older versions do not have
    # What the tracked gitconfig uses, and Arch installs git without either
    "ssh -V" # comes with ssh-keygen, which signs the commits
    "less --version"
  )

  for check in "${checks[@]}"; do
    tool="${check%% *}"
    if output="$(${=check} 2>&1 </dev/null)"; then
      print_success "$tool runs: $(command -v "$tool")"
    else
      print_error "$tool does not run: $output"
      failed=1
    fi
  done

  return "$failed"
}

phase_verify_symlinks() {
  # The images already contain ~/.config/nvim as a plain directory, so it is not enough that
  # something exists at each path.
  local link target failed=0
  for link target in \
    .zshrc src/zsh/zshrc \
    .gitconfig src/git/gitconfig \
    .tmux.conf src/tmux.conf \
    .config/nvim src/neovim; do
    if [[ -L "$HOME/$link" && "$(readlink "$HOME/$link")" == "$DOTFILES_DIR/$target" ]]; then
      print_success "~/$link is linked to $target"
    else
      print_error "~/$link is not a link to $DOTFILES_DIR/$target"
      failed=1
    fi
  done

  return "$failed"
}

# Run a command in the interactive shell that a user gets.
# TERM: a container has none, and without it zinit ends the shell after it installs a plugin.
# --foreground: in the background, a shell that finds a terminal stops and waits for it.
in_user_shell() {
  TERM=xterm-256color timeout --foreground 180 zsh -ic "$1" </dev/null
}

phase_test_shell_config() {
  local name output failed=0
  local -a errors

  # The first shell also downloads zinit and its plugins, which it reports on stderr.
  output="$(in_user_shell 'print -u2 the-end' 2>&1 >/dev/null)"
  if [[ "$output" != *the-end* ]]; then
    print_error "An interactive zsh ends before it runs a command:"
    print -r -- "$output"
    return 1
  fi

  # zsh carries on after an error in a startup file, so the exit status says nothing. It reports
  # errors as "<file>:<line>: <message>". The one message left out, "can't change option: zle",
  # only means that there is no terminal. The ? stands for the apostrophe, which shfmt would take
  # for the start of a string.
  errors=("${(@f)output}")
  errors=("${(@M)errors:#*:<->: *}")
  errors=("${(@)errors:#*can?t change option: zle}")
  if (( ${#errors} )); then
    print_error "The zsh configuration has errors:"
    print -rl -- "${errors[@]}"
    failed=1
  else
    print_success "Zsh configuration loads without errors"
  fi

  # Debian and Ubuntu install fd and bat under other names, for which setup makes links.
  output="$(in_user_shell '
    [[ "$(alias gs)" == *"git status"* ]] && print "the alias gs"
    for name in fd bat; do
      command $name --version >/dev/null && print $name
    done' 2>/dev/null)"
  for name in "the alias gs" fd bat; do
    if (( ${${(f)output}[(Ie)$name]} )); then
      print_success "An interactive zsh has $name"
    else
      print_error "An interactive zsh does not have $name"
      failed=1
    fi
  done

  return "$failed"
}

phase_test_neovim() {
  local output failed=0
  local -a problems

  # What init.lua leaves behind when all of it was loaded. cquit makes Neovim exit with 1.
  local check='
    local errors = vim.g.dotfiles_load_errors or { "init.lua did not reach its end" }
    if vim.fn.has("nvim-0.12") == 0 then
      table.insert(errors, "this Neovim is older than 0.12")
    end
    if vim.g.mapleader ~= " " or not package.loaded["lazy"] then
      table.insert(errors, "the options or lazy.nvim are missing")
    end
    if #errors > 0 then
      io.stderr:write("\nFailed to load the config: " .. table.concat(errors, ", ") .. "\n")
      vim.cmd("cquit")
    end'

  # The first start also downloads lazy.nvim.
  if ! output="$(timeout 180 nvim --headless -c "lua $check" -c qa 2>&1 </dev/null)"; then
    failed=1
  fi

  # Neovim exits with 0 after most errors in the config, so look at what it printed. Plugins are
  # not installed when CI is set, and those that load at startup are reported as missing.
  problems=("${(@f)${output//$'\r'/}}")
  problems=("${(@)problems:#Plugin * is not installed}")
  problems=("${(@)problems:#Error */init.lua:}")
  problems=("${(@M)problems:#*(Error|E<->:|Failed to|stack traceback)*}")
  if (( failed || ${#problems} )); then
    print_error "Neovim does not start without errors:"
    print -r -- "$output"
    return 1
  fi

  print_success "Neovim starts and loads the config"
}

# The links lead into the repository, so a program that changes its own configuration changes it.
phase_verify_repository() {
  local state
  if ! state="$(repository_state 2>&1)"; then
    print_error "Cannot tell whether the repository has changed: $state"
    return 1
  fi
  if [[ "$state" != "$REPO_STATE_BEFORE" ]]; then
    print_error "The setup, zsh or Neovim changed the repository:"
    diff <(print -r -- "$REPO_STATE_BEFORE") <(print -r -- "$state")
    return 1
  fi
  print_success "The repository is unchanged"
}

phase_run_unit_tests() {
  run_test_category unit
}

phase_run_functional_tests() {
  run_test_category functional
}

# Run the tests of a category without a terminal and with a time limit. The limit is for a run
# that hangs: the unit tests, the longer ones, need several minutes on a CI machine.
# Usage: run_test_category <unit|functional>
run_test_category() {
  local category="$1" limit=600 rc=0
  if [[ "${DEBUG:-false}" == true ]]; then
    print_info "Running all $category tests (may take several minutes)..."
  fi

  (
    unset DISPLAY
    export CI=true CI_MODE=1 E2E_TEST=true NONINTERACTIVE=1 TERM=dumb NO_COLOR=1 \
      DEBIAN_FRONTEND=noninteractive
    cd "$DOTFILES_DIR/test" \
      && timeout --kill-after=30 "$limit" ./runner.zsh "--$category" </dev/null
  ) || rc=$?

  if (( rc == 124 || rc == 137 )); then
    print_error "The $category tests were stopped after ${limit}s"
  elif (( rc )); then
    print_error "The $category tests failed (exit code: $rc)"
  fi
  return "$rc"
}

phase_verify_development_tools() {
  # Check for common development tools
  local dev_tools=(python3 node npm)

  for tool in $dev_tools; do
    if command -v "$tool" &>/dev/null; then
      print_success "$tool available: $(command -v "$tool")"
    else
      print_info "$tool not installed (optional)"
    fi
  done

  # Check for optional but useful tools
  local optional_tools=(rg fd fzf)

  for tool in $optional_tools; do
    if command -v "$tool" &>/dev/null; then
      print_success "$tool available"
    else
      print_info "$tool not installed (optional enhancement)"
    fi
  done

  return 0
}

# ────────────────────────────────────────────────────────────────────────────────
# Main Execution
# ────────────────────────────────────────────────────────────────────────────────

main() {
  print_header "Docker E2E Test Runner"
  print_header "Starting E2E Test in Container"

  if [[ "${DEBUG:-false}" == true ]]; then
    print_info "Debug mode enabled - verbose output active"
    print_debug "Environment variables:"
    print_debug "  HOME=$HOME"
    print_debug "  DOTFILES_DIR=$DOTFILES_DIR"
    print_debug "  CI=${CI:-}"
    print_debug "  E2E_TEST=${E2E_TEST:-}"
  fi

  # Run all test phases
  run_phase "System Information" phase_system_info
  run_phase "Prepare Environment" phase_prepare_environment
  run_required_phase "Run Setup Script" phase_run_setup
  run_required_phase "Verify Installations" phase_verify_installations
  run_required_phase "Verify Symlinks" phase_verify_symlinks
  run_phase "Test Shell Configuration" phase_test_shell_config
  run_phase "Test Neovim" phase_test_neovim
  run_phase "Verify Repository" phase_verify_repository
  run_phase "Run Unit Tests" phase_run_unit_tests
  run_phase "Run Functional Tests" phase_run_functional_tests
  run_phase "Verify Development Tools" phase_verify_development_tools

  finish
}

# Run main function
main "$@"
