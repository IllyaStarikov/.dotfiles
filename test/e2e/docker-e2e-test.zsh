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
    return 1
  fi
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

  return 0
}

phase_run_setup() {
  cd "$DOTFILES_DIR"
  print_debug "Current directory: $(pwd)"
  print_debug "Running setup.sh with --core --skip-brew flags"

  # Run the setup script with core packages only (skip brew)
  # Also skip Starship in Docker since it requires sudo to install to /usr/local/bin
  export SKIP_STARSHIP=1
  if ./src/setup/install.sh --core --skip-brew; then
    print_success "Setup script completed"
    return 0
  else
    print_error "Setup script failed"
    return 1
  fi
}

phase_verify_installations() {
  local tools=(git zsh tmux nvim)
  local missing=()

  for tool in $tools; do
    if command -v "$tool" &>/dev/null; then
      print_success "$tool installed: $(command -v "$tool")"
    else
      print_error "$tool not found"
      missing+=("$tool")
    fi
  done

  if [[ ${#missing[@]} -gt 0 ]]; then
    print_error "Missing tools: ${missing[*]}"
    return 1
  fi

  return 0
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
  # errors as "<file>:<line>: <message>". The one message left out only means that there is no
  # terminal.
  errors=("${(@f)output}")
  errors=("${(@M)errors:#*:<->: *}")
  errors=("${(@)errors:#*can't change option: zle}")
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

phase_run_unit_tests() {
  cd "${DOTFILES_DIR}/test"

  # Set environment for CI - CRITICAL for non-interactive tests
  export CI=true
  export CI_MODE=1
  export E2E_TEST=true
  export SKIP_GUI_TESTS=1
  export SKIP_HARDWARE_TESTS=1
  export SKIP_INTERACTIVE_TESTS=1
  export NONINTERACTIVE=1
  export TERM=dumb
  export NO_COLOR=1

  # Disable any readline/input features
  export DEBIAN_FRONTEND=noninteractive
  unset DISPLAY

  # Make sure stdin is not a TTY to prevent interactive prompts
  exec </dev/null

  # Run unit tests with longer timeout for full tests
  if [[ -x "./runner.zsh" ]]; then
    local timeout_val=300 # Increased from 180
    if [[ "${DEBUG:-false}" == true ]]; then
      print_info "Running FULL unit tests (may take several minutes)..."
      timeout_val=600 # Increased from 300
    fi

    # Run with explicit timeout and non-interactive flags
    print_debug "Running: CI_MODE=1 NONINTERACTIVE=1 E2E_TEST=1 ./runner.zsh --unit"
    if timeout --kill-after=30 --preserve-status "$timeout_val" zsh -c "CI_MODE=1 NONINTERACTIVE=1 E2E_TEST=1 ./runner.zsh --unit < /dev/null"; then
      print_success "Unit tests passed"
      return 0
    else
      local exit_code=$?
      if [[ $exit_code -eq 124 ]] || [[ $exit_code -eq 137 ]] || [[ $exit_code -eq 143 ]]; then
        print_error "Unit tests FAILED - timed out after ${timeout_val}s (exit: $exit_code)"
        return 1 # FAIL on timeout
      else
        print_error "Unit tests FAILED (exit code: $exit_code)"
        # ALL test failures are critical for E2E
        return 1 # FAIL on any test failure
      fi
    fi
  else
    print_error "Test runner not found or not executable"
    return 1
  fi
}

phase_run_functional_tests() {
  cd "${DOTFILES_DIR}/test"

  # Set environment for CI - CRITICAL for non-interactive tests
  export CI=true
  export CI_MODE=1
  export E2E_TEST=true
  export SKIP_GUI_TESTS=1
  export SKIP_HARDWARE_TESTS=1
  export SKIP_INTERACTIVE_TESTS=1
  export NONINTERACTIVE=1
  export TERM=dumb
  export NO_COLOR=1

  # Disable any readline/input features
  export DEBIAN_FRONTEND=noninteractive
  unset DISPLAY

  # Make sure stdin is not a TTY to prevent interactive prompts
  exec </dev/null

  # Run functional tests with longer timeout for full tests
  if [[ -x "./runner.zsh" ]]; then
    local timeout_val=300 # Increased from 180
    if [[ "${DEBUG:-false}" == true ]]; then
      print_info "Running FULL functional tests (may take several minutes)..."
      timeout_val=600 # Increased from 300
    fi

    # Run with explicit timeout and non-interactive flags
    print_debug "Running: CI_MODE=1 NONINTERACTIVE=1 E2E_TEST=1 ./runner.zsh --functional"
    if timeout --kill-after=30 --preserve-status "$timeout_val" zsh -c "CI_MODE=1 NONINTERACTIVE=1 E2E_TEST=1 ./runner.zsh --functional < /dev/null"; then
      print_success "Functional tests passed"
      return 0
    else
      local exit_code=$?
      if [[ $exit_code -eq 124 ]] || [[ $exit_code -eq 137 ]] || [[ $exit_code -eq 143 ]]; then
        print_error "Functional tests FAILED - timed out after ${timeout_val}s (exit: $exit_code)"
        return 1 # FAIL on timeout
      else
        print_error "Functional tests FAILED (exit code: $exit_code)"
        # ALL test failures are critical for E2E
        return 1 # FAIL on any test failure
      fi
    fi
  else
    print_error "Test runner not found or not executable"
    return 1
  fi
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
    print_debug "  CI=$CI"
    print_debug "  E2E_TEST=$E2E_TEST"
  fi

  # Run all test phases
  run_phase "System Information" phase_system_info
  run_phase "Prepare Environment" phase_prepare_environment
  run_phase "Run Setup Script" phase_run_setup || exit 1
  run_phase "Verify Installations" phase_verify_installations || exit 1
  run_phase "Verify Symlinks" phase_verify_symlinks || exit 1
  run_phase "Test Shell Configuration" phase_test_shell_config
  run_phase "Test Neovim" phase_test_neovim
  run_phase "Run Unit Tests" phase_run_unit_tests
  run_phase "Run Functional Tests" phase_run_functional_tests
  run_phase "Verify Development Tools" phase_verify_development_tools

  # Calculate test duration
  local TEST_END_TIME=$(date +%s)
  local DURATION=$((TEST_END_TIME - TEST_START_TIME))

  # Print summary
  print_header "Test Summary"
  echo ""
  echo "Phases Run: $PHASE_COUNT"
  echo "Phases Passed: $PHASE_PASSED"
  echo "Phases Failed: $PHASE_FAILED"
  echo "Duration: ${DURATION}s"
  echo ""

  if [[ $PHASE_FAILED -eq 0 ]]; then
    print_header "✅ E2E Test Completed Successfully!"
    exit 0
  else
    print_header "❌ E2E Test Failed"
    exit 1
  fi
}

# Run main function
main "$@"
