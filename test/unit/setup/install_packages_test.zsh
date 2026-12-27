#!/usr/bin/env zsh
# What install.sh installs on macOS, with a fake Homebrew, pip and npm. See
# test/lib/install_sandbox.zsh.

source "${0:A:h:h:h}/lib/install_sandbox.zsh"

# A fake Homebrew that has every package of config/packages.json, except the given ones.
fake_full_brew() {
  local -a names
  names=(${(f)"$(jq -r '.brew[][]' "$DOTFILES_DIR/config/packages.json")"})
  print -rl -- "${(@)names:|argv}" >"$SANDBOX/installed"
  fake brew "case \"\$1\" in
    --prefix) echo /opt/homebrew ;;
    list) [ \"\$3\" = -1 ] && exec cat '$SANDBOX/installed'
      exec grep -qxF -- \"\$3\" '$SANDBOX/installed' ;;
  esac"
}

# ── macOS packages ──────────────────────────────────────────────────────────

test_mac_installs_the_tools_the_configs_need() {
  local without tool
  # With the lists from packages.json, and with the built-in ones
  for without in none jq; do
    new_sandbox "$without"
    fake_full_brew git-delta gitleaks tree-sitter-cli fnm
    fake starship
    run_install_code macos full install_macos_packages
    assert_equals "$RC" 0 "$OUT_END"
    for tool in git-delta gitleaks tree-sitter-cli fnm; do
      assert_contains "$(calls)" "brew install $tool"$'\n' "without $without"
    done
    assert_not_contains "$(calls)" "brew install tree-sitter"$'\n' "without $without"
  done
}

test_mac_core_mode_installs_the_git_pager() {
  new_sandbox
  fake_brew
  fake xcode-select
  run_install_code macos core 'setup_shell() { :; }; create_symlinks() { :; }; main'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "brew install git-delta"
}

test_nothing_is_asked_per_package_when_all_are_installed() {
  new_sandbox
  fake_full_brew
  fake starship
  run_install_code macos full install_macos_packages
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(calls | grep '^brew list' | sort)" \
    $'brew list --cask -1\nbrew list --formula -1'
  assert_not_contains "$(calls)" "brew install"
  assert_contains "$OUT" "openssl@3 already installed"
}

test_builtin_lists_match_packages_json() {
  local without
  local -A installs
  for without in none jq; do
    new_sandbox "$without"
    fake_brew
    fake starship
    fake pip3
    fake npm
    fake go
    fake gem
    run_install_code macos full \
      'install_macos_packages; setup_python; setup_node; setup_go_tools; setup_ruby_tools'
    assert_equals "$RC" 0 "$OUT_END"
    # Each run has a HOME of its own
    installs[$without]="${"$(calls | grep install)"//$SB_HOME/~}"
  done
  assert_contains "${installs[jq]}" "brew install --cask wezterm"
  assert_equals "${installs[jq]}" "${installs[none]}"
}

# ── Failures ────────────────────────────────────────────────────────────────

test_failed_packages_are_explained_and_do_not_stop_the_rest() {
  new_sandbox
  use_short_package_lists
  fake starship
  fake xcode-select
  fake defaults
  fake killall
  fake brew 'case "$*" in
    --prefix) echo /opt/homebrew ;;
    list*) exit 1 ;;
    "install coreutils") echo "Error: boom"; echo "try again"; exit 1 ;;
    "install --cask font") echo "no such cask" >&2; exit 1 ;;
  esac'
  run_install_code macos full 'setup_shell() { :; }; create_symlinks() { :; }
    setup_python() { :; }; setup_go_tools() { :; }; setup_ruby_tools() { :; }
    setup_node() { :; }; setup_neovim() { :; }; main'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "coreutils: installation failed: Error: boom"
  assert_contains "$OUT" "font: installation failed: no such cask"
  assert_contains "$(calls)" "brew install go"$'\n'
  assert_contains "$(calls)" "brew install --cask app"
  assert_contains "$(calls)" "brew install figlet"
  assert_contains "$(cat "$SB_HOME"/.dotfiles-setup-*.log)" "try again"
  assert_contains "$OUT" "Setup finished with failures (2): coreutils, font"
  assert_not_contains "$OUT" "Setup complete"
}

test_language_package_failures_are_explained() {
  local tool
  new_sandbox
  fake_brew
  for tool in go gem pip3; do
    fake $tool "echo 'ERROR: $tool said no' >&2; exit 1"
  done
  fake npm 'echo "npm error 404 Not Found"
    echo "npm error A complete log of this run can be found in: x"; exit 1'
  run_install_code macos full \
    'setup_go_tools; setup_ruby_tools; setup_python; setup_node; print -r -- "F=$FAILED_ITEMS"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "goimports: ERROR: go said no"
  assert_contains "$OUT" "rubocop: ERROR: gem said no"
  assert_contains "$OUT" "pynvim: ERROR: pip3 said no"
  assert_contains "$OUT" "ruff: ERROR: pip3 said no"
  assert_contains "$OUT" "eslint: npm error 404 Not Found"
  assert_match "$OUT" "F=.*goimports.*rubocop.*pynvim.*ruff.*eslint"
}

test_starship_from_its_own_installer_is_not_a_failure() {
  new_sandbox
  use_short_package_lists
  print -r -- '{"brew": {"core": ["starship"], "dev": ["go"], "lsp": ["gopls"],
    "formatters": ["shfmt"], "fonts": ["font"], "gui": ["app"], "extras": ["figlet"]}}' \
    >"$SB_REPO/config/packages.json"
  fake brew 'case "$*" in list*|"install starship") exit 1 ;; esac'
  run_install_code macos full 'installer_run() { print -r -- "installer $*"; }
    lib_load() { :; }; install_macos_packages; print -r -- "failed=[$FAILED_ITEMS]"'
  assert_contains "$OUT" "installer starship sh -- -y"
  assert_contains "$OUT" "failed=[]"
}

test_failed_brew_update_still_links_the_dotfiles() {
  new_sandbox
  fake xcode-select
  fake brew 'case "$1" in
    --prefix) echo /opt/homebrew ;;
    update) echo "fatal: unable to access" >&2; exit 1 ;;
  esac'
  run_install_on macos core
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "brew update failed"
  assert_equals "$(readlink "$SB_HOME/.zshrc")" "$SB_REPO/src/zsh/zshrc"
}

test_brew_never_asks_for_confirmation() {
  new_sandbox
  use_short_package_lists
  fake xcode-select
  fake starship
  fake brew "echo \"ask-off=\${HOMEBREW_NO_ASK:-no} \$1\" >>'$SB_CALLS'
    case \"\$1\" in --prefix) echo /opt/homebrew ;; list) exit 1 ;; esac"
  run_install_code macos full 'ARCH=arm64; setup_homebrew; install_macos_packages'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "ask-off=1 install"
  assert_contains "$(calls)" "ask-off=1 upgrade"
  assert_not_contains "$(calls)" "ask-off=no"
}

# ── Time limits ─────────────────────────────────────────────────────────────

make_work_machine() {
  mkdir -p "$SB_REPO/.dotfiles.private/bin"
  print -r -- $'#!/bin/sh\necho work' >"$SB_REPO/.dotfiles.private/bin/check-machine"
  chmod +x "$SB_REPO/.dotfiles.private/bin/check-machine"
}

test_work_mac_installs_packages_without_timeout() {
  new_sandbox
  use_short_package_lists
  make_work_machine
  fake_brew
  fake starship
  run_install_code macos full 'setup_homebrew; install_macos_packages'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "brew update"
  assert_contains "$(calls)" "brew install git"$'\n'
  assert_contains "$(calls)" "brew install coreutils"
  assert_not_contains "$OUT" "installation failed"
}

test_time_limit_is_applied_once_per_package() {
  local command
  for command in timeout gtimeout; do
    new_sandbox
    use_short_package_lists
    make_work_machine
    fake_brew
    fake starship
    # Every package hits the limit
    fake $command 'exit 124'
    run_install_code macos full install_macos_packages
    assert_equals "$RC" 0 "$OUT_END"
    assert_match "$(calls)" "$command [0-9]+ brew install git"$'\n'
    assert_contains "$OUT" "git: installation timed out"
    assert_not_contains "$(calls)" "--build-from-source"
  done
}

test_python_build_runs_without_timeout_and_survives_failure() {
  new_sandbox
  fake_brew
  fake python3 'echo "Python 3.9.1"'
  fake pyenv 'case "$1 $2" in
    "install --list") echo "  3.13.6" ;;
    "install -v") exit 1 ;;
  esac'
  run_install_code macos full setup_python
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "pyenv install -v 3.13.6"
  assert_contains "$OUT" "Using system Python Python 3.9.1"
}

# A fake pyenv: the current global version, then the installed ones.
fake_pyenv() {
  local current="$1"
  shift
  fake pyenv "case \"\$*\" in
    global) echo '$current' ;;
    'versions --bare') printf '%s\\n' $* ;;
    versions) printf '  %s\\n' $* ;;
    'install --list') printf '  %s\\n' 3.12.9 3.12.11 3.14.0 ;;
  esac"
}

test_chosen_python_is_left_alone() {
  local current
  for current in 3.9.22 3.13.6; do
    new_sandbox
    fake_brew
    fake pip3
    fake_pyenv $current 3.9.22 3.11.9 3.13.6
    run_install_code macos full setup_python
    assert_equals "$RC" 0 "$OUT_END"
    assert_not_contains "$(calls)" "pyenv global 3" "$current"
    assert_contains "$(calls)" "pynvim" "$current"
  done
}

test_newest_python_replaces_the_system_one() {
  new_sandbox
  fake_brew
  fake pip3
  fake_pyenv system 3.9.22 3.11.9 3.13.6 3.13.6/envs/tools 3.13.10 pypy3.10-7.3
  run_install_code macos full setup_python
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "pyenv global 3.13.10"$'\n'
  assert_contains "$(calls)" "pynvim"
}

test_python_is_built_from_the_configured_series() {
  new_sandbox
  fake_brew
  fake python3 'echo "Python 3.9.1"'
  fake_pyenv system 3.9.22
  # No 3.13 is on offer, so this is the newest of the fallback series
  run_install_code macos full setup_python
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "pyenv install -v 3.12.11"$'\n'"pyenv global 3.12.11"
}

# ── Language packages ───────────────────────────────────────────────────────

test_language_packages_are_ones_the_formatter_can_use() {
  local without
  for without in none jq; do
    new_sandbox "$without"
    fake_brew
    fake pip3
    fake npm
    run_install_code macos full 'setup_python; setup_node'
    assert_equals "$RC" 0 "$OUT_END"
    # sqlparse provides the `sqlformat` command; the package named sqlformat does not.
    assert_contains "$(calls)" "pip3 install --user sqlparse" "without $without"
    assert_not_contains "$(calls)" "pip3 install --user sqlformat" "without $without"
    assert_not_contains "$(calls)" "xmlformatter" "without $without"
    assert_contains "$(calls)" "npm install -g neovim" "without $without"
    assert_not_contains "$(calls)" "lua-fmt" "without $without"
  done
}

test_gem_commands_are_installed_on_path() {
  new_sandbox
  fake gem
  run_install_code macos full setup_ruby_tools
  assert_equals "$RC" 0 "$OUT_END"
  # zshenv puts ~/.local/bin on PATH, and nothing puts the gem directory there
  assert_contains "$(calls)" "gem install --bindir $SB_HOME/.local/bin rubocop"
  assert_contains "$(calls)" "gem install --bindir $SB_HOME/.local/bin rufo"
}

# Run setup_node with a fake fnm. Its `default` command, the one that tells whether a version
# has been chosen, exits with the given status.
run_setup_node_with_fnm() {
  new_sandbox
  fake_brew
  fake npm
  fake fnm "case \"\$*\" in default) exit $1 ;; env*) echo 'FNM_ENV=loaded' ;; esac"
  run_install_code macos full 'setup_node; print -r -- "env=${FNM_ENV:-} failed=[$FAILED_ITEMS]"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "env=loaded failed=[]"
  assert_contains "$(calls)" "npm install -g neovim"
  # Homebrew's Node would be a second one, with global packages of its own
  assert_not_contains "$(calls)" "brew install"
}

test_mac_node_comes_from_fnm() {
  run_setup_node_with_fnm 1
  assert_contains "$(calls)" $'fnm install --lts\nfnm default lts-latest\n'
}

test_chosen_node_is_left_alone() {
  run_setup_node_with_fnm 0
  assert_not_contains "$(calls)" "fnm install"
  assert_not_contains "$(calls)" "fnm default lts"
}

test_node_without_fnm_still_gets_its_packages() {
  new_sandbox
  fake_brew
  fake npm
  run_install_code macos full setup_node
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "fnm is not installed"
  assert_contains "$(calls)" "npm install -g neovim"
}

run_test_functions
run_tests
