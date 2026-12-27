#!/usr/bin/env zsh
# Smoke Tests: Quick Functionality Verification
# TEST_SIZE: small

# The runner sets these. The defaults are for a file that is started directly.
export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/framework.zsh"

test_git_config_valid() {
  log "TRACE" "Testing git configuration"

  local output
  output=$(git config --file "$DOTFILES_DIR/src/git/gitconfig" --list 2>&1) || {
    log "ERROR" "Git configuration invalid: $output"
    return 1
  }

  return 0
}

test_theme_switcher_exists() {
  log "TRACE" "Testing theme switcher availability"

  local theme_script="$DOTFILES_DIR/src/theme/switch-theme.sh"

  assert_file_exists "$theme_script" "Theme switcher script not found"

  if [[ ! -x "$theme_script" ]]; then
    log "ERROR" "Theme switcher not executable"
    return 1
  fi

  return 0
}

test_essential_commands() {
  log "TRACE" "Testing essential commands availability"

  local -a commands=(git zsh nvim)
  local missing=0

  for cmd in "${commands[@]}"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      log "ERROR" "Essential command not found: $cmd"
      ((missing++))
    fi
  done

  [[ $missing -eq 0 ]] || return 1
  return 0
}

test_dotfiles_symlinks() {
  log "TRACE" "Testing dotfiles symlinks"

  local broken_links=0

  # The links of this machine. The runner gives a test an almost empty HOME.
  local home="${REAL_HOME:-$HOME}"
  local -a common_links=(
    "$home/.config/nvim"
    "$home/.zshrc"
    "$home/.tmux.conf"
    "$home/.gitconfig"
  )

  for link in "${common_links[@]}"; do
    if [[ -L "$link" ]]; then
      if [[ ! -e "$link" ]]; then
        log "ERROR" "Broken symlink: $link"
        ((broken_links++))
      fi
    fi
  done

  [[ $broken_links -eq 0 ]] || return 1
  return 0
}

test_environment_variables() {
  log "TRACE" "Testing environment variables"

  # Probe in a FRESH zsh process: sourcing zshrc inside this framework
  # shell lets zinit's compinit/turbo machinery clobber the test runner's
  # own environment (PATH vanished mid-run before this was isolated).
  # tr strips stray carriage returns zshrc writes to stdout (vim-mode/zinit
  # cursor control) which would otherwise glue onto the probe line.
  local probe
  probe=$(zsh -c "
    source '$DOTFILES_DIR/src/zsh/zshrc' 2>/dev/null || true
    print -r -- \"PATHLEN:\${#PATH} EDITOR:\${EDITOR:-unset}\"
  " 2>/dev/null | tr -d '\r' | tail -1)

  if [[ "$probe" != PATHLEN:* ]]; then
    log "ERROR" "Could not probe environment (got: $probe)"
    return 1
  fi

  local pathlen="${${probe#PATHLEN:}%% *}"
  if [[ "$pathlen" -eq 0 ]]; then
    log "ERROR" "PATH not set after sourcing zshrc"
    return 1
  fi

  if [[ "$probe" == *"EDITOR:unset"* ]]; then
    log "WARNING" "EDITOR not set"
  fi

  return 0
}

run_test_functions
run_tests
