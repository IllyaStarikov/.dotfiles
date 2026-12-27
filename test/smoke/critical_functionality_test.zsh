#!/usr/bin/env zsh
# Smoke Tests - Critical Functionality
# Quick tests to verify essential features are working

# Without -e, so that the checks after one that failed still run
set -uo pipefail

source "$(dirname "$0")/../lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

readonly DEBUG="${DEBUG:-0}"

#######################################
# Test critical dotfiles functionality
#######################################
echo -e "${BLUE}=== Smoke Tests - Critical Functionality ===${NC}"

test_case "Dotfiles directory structure is intact"
required_dirs=(
  "$DOTFILES_DIR/src"
  "$DOTFILES_DIR/src/neovim"
  "$DOTFILES_DIR/src/zsh"
  "$DOTFILES_DIR/src/scripts"
  "$DOTFILES_DIR/src/theme"
  "$DOTFILES_DIR/test"
)

missing_dirs=()
for dir in "${required_dirs[@]}"; do
  [[ ! -d "$dir" ]] && missing_dirs+=("$dir")
done

if [[ ${#missing_dirs[@]} -eq 0 ]]; then
  pass
else
  fail "Missing directories: ${missing_dirs[*]}"
fi

test_case "Essential configuration files exist"
essential_files=(
  "$DOTFILES_DIR/src/neovim/init.lua"
  "$DOTFILES_DIR/src/zsh/zshrc"
  "$DOTFILES_DIR/src/tmux.conf"
  "$DOTFILES_DIR/src/git/gitconfig"
  "$DOTFILES_DIR/src/theme/switch-theme.sh"
)

missing_files=()
for file in "${essential_files[@]}"; do
  [[ ! -f "$file" ]] && missing_files+=("$(basename "$file")")
done

if [[ ${#missing_files[@]} -eq 0 ]]; then
  pass
else
  fail "Missing files: ${missing_files[*]}"
fi

# Start Neovim with an init.lua and end it when the start is complete. Prints what Neovim says,
# and fails if that is something or if a part of the configuration did not load. The exit status
# is not enough: it is 0 after an error in init.lua.
start_neovim() {
  local output rc
  # Without its plugins Neovim downloads them. CI=true keeps it from adding a missing one, and
  # nvim_offline.lua from writing into the installed ones.
  output=$(CI=true timeout 20 nvim --headless -i NONE -u "$1" \
    --cmd "lua dofile(vim.env.TEST_DIR .. '/lib/nvim_offline.lua').setup()" \
    -c 'lua if not vim.deep_equal(vim.g.dotfiles_load_errors, {}) then vim.cmd("cquit") end' \
    -c 'autocmd VimEnter * qa!' 2>&1 </dev/null)
  rc=$?
  print -r -- "exit status $rc${output:+: $output}"
  [[ $rc -eq 0 && -z "$output" ]]
}

test_case "Neovim starts without errors"
if ! nvim_plugins_synced; then
  skip "the Neovim plugins are not installed"
elif output=$(start_neovim "$DOTFILES_DIR/src/neovim/init.lua"); then
  pass
else
  fail "Neovim does not start cleanly, $output"
fi

test_case "A Neovim configuration with an error is noticed"
if ! command -v nvim >/dev/null 2>&1; then
  skip "nvim is not installed"
else
  config="$TEST_TMP_DIR/init.lua"
  unnoticed=()
  for line in 'error("boom")' 'vim.g.dotfiles_load_errors = { "keymaps: boom" }' \
    'vim.g.dotfiles_load_errors = {} vim.notify("boom", vim.log.levels.ERROR)'; do
    print -r -- "$line" >"$config"
    start_neovim "$config" >/dev/null && unnoticed+=("$line")
  done
  print -r -- 'vim.g.dotfiles_load_errors = {}' >"$config"
  if ! output=$(start_neovim "$config"); then
    fail "Also reported without an error, $output"
  elif [[ ${#unnoticed[@]} -gt 0 ]]; then
    fail "Started without an error: ${unnoticed[*]}"
  else
    pass
  fi
fi

# Load zshenv and zshrc in the home of new_sandbox. Prints the error messages, and fails if there
# is one. The exit status is not enough: it is that of the last line of zshrc.
load_zshrc() {
  local rc
  sandbox_zsh -c 'source "$HOME/.zshrc"' >/dev/null
  rc=$?
  print -r -- "exit status $rc"
  sandbox_errors
  [[ $rc -eq 0 && ! -s "$SANDBOX/stderr" ]]
}

test_case "Zsh configuration loads without errors"
new_sandbox critical
if output=$(load_zshrc); then
  pass
else
  fail "zshrc does not load cleanly, $output"
fi

test_case "A zsh configuration with an error is noticed"
print -r -- "no-such-command" >"$SANDBOX/.zshrc.local"
if output=$(load_zshrc); then
  fail "Loaded without an error"
else
  assert_contains "$output" "no-such-command" && pass
fi

test_case "Theme switcher is executable"
if [[ -x "$DOTFILES_DIR/src/theme/switch-theme.sh" ]]; then
  pass
else
  fail "Theme switcher is not executable"
fi

test_case "Critical scripts have no syntax errors"
critical_scripts=(
  "$DOTFILES_DIR/src/setup/update.sh"
  "$DOTFILES_DIR/src/scripts/theme"
  "$DOTFILES_DIR/src/scripts/fixy"
)

# Read scripts with the shell that their #! line names. Prints the errors, which start with the
# name of the script, and fails if there is one.
check_syntax() {
  local script first rc=0
  for script in "$@"; do
    first=$(head -n 1 "$script" 2>&1)
    if [[ "$first" == '#!'*zsh* ]]; then
      zsh -n "$script" 2>&1 || rc=1
    elif [[ "$first" == '#!'*bash* ]]; then
      bash -n "$script" 2>&1 || rc=1
    else
      echo "$script: neither a zsh nor a bash script: $first"
      rc=1
    fi
  done
  return $rc
}

if errors=$(check_syntax "${critical_scripts[@]}"); then
  pass
else
  fail "Broken scripts:"$'\n'"$errors"
fi

test_case "A broken script is noticed"
unnoticed=()
for shell in zsh bash; do
  script="$TEST_TMP_DIR/broken_$shell"
  print -rl -- "#!/usr/bin/env $shell" 'if [[ -n "$1" ]]; then' >"$script"
  errors=$(check_syntax "$script" "${critical_scripts[@]}") && unnoticed+=("$script")
  [[ "$errors" == *"$script"* ]] || unnoticed+=("the name of $script")
done
errors=$(check_syntax "$TEST_TMP_DIR/no_such_script") && unnoticed+=("a missing script")
if [[ ${#unnoticed[@]} -eq 0 ]]; then
  pass
else
  fail "Not reported: ${unnoticed[*]}"
fi

# Load a file into a tmux server of this test. Prints what tmux does not accept, and fails
# if there is something. Starting tmux with the file succeeds whatever is in it.
load_tmux_config() {
  sandbox_tmux source-file "$1" 2>&1
}

test_case "tmux configuration is valid"
if ! command -v tmux >/dev/null 2>&1; then
  skip "tmux is not installed"
else
  new_tmux_sandbox
  trap stop_tmux_sandbox EXIT
  sandbox_tmux -f /dev/null new-session -d cat

  if output=$(load_tmux_config "$DOTFILES_DIR/src/tmux.conf"); then
    pass
  else
    fail "tmux does not accept src/tmux.conf: $output"
  fi

  test_case "An invalid tmux configuration is noticed"
  accepted=()
  for line in "no-such-command" "set -g no-such-option 1"; do
    print -r -- "$line" >"$TEST_TMP_DIR/invalid.conf"
    load_tmux_config "$TEST_TMP_DIR/invalid.conf" >/dev/null && accepted+=("$line")
  done
  if [[ ${#accepted[@]} -eq 0 ]]; then
    pass
  else
    fail "Loaded without an error: ${accepted[*]}"
  fi

  stop_tmux_sandbox
fi

run_tests
