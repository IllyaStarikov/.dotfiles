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
  local tool
  new_sandbox
  fake_full_brew git-delta gitleaks tree-sitter-cli fnm
  fake starship
  run_install_code macos full install_macos_packages
  assert_equals "$RC" 0 "$OUT_END"
  for tool in git-delta gitleaks tree-sitter-cli fnm; do
    assert_contains "$(calls)" "brew install $tool"$'\n'
  done
  assert_not_contains "$(calls)" "brew install tree-sitter"$'\n'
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

# Fakes for all of setup_macos and the language tools, with one package in each list.
fake_mac_with_short_lists() {
  local tool
  for tool in xcode-select defaults killall starship pip3 npm go gem; do fake $tool; done
  jq '.brew = (.brew | with_entries(.value = ["brew-" + .key]))
    | .pip.optional = ["from-pip"] | .npm = ["from-npm"]
    | .go = ["from-go"] | .gem = ["from-gem"]' \
    "$DOTFILES_DIR/config/packages.json" >"$SB_REPO/config/packages.json"
}

test_every_list_in_packages_json_is_installed() {
  local list
  local -a installed=(
    brew-{core,dev,lsp,formatters} "--cask brew-fonts" "--cask brew-gui" brew-extras
  )
  new_sandbox
  fake_brew
  fake_mac_with_short_lists
  run_install_code macos full \
    'setup_macos; setup_python; setup_node; setup_go_tools; setup_ruby_tools'
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(calls | sed -n 's/^brew install //p')" "${(F)installed}"
  for list in pip npm go gem; do
    assert_match "$(calls)" "$list.* install .*from-$list"
  done
  assert_contains "$(calls)" "defaults write com.apple.finder AppleShowAllFiles -bool true"
  assert_contains "$(calls)" "defaults write NSGlobalDomain KeyRepeat -int 2"
}

test_an_emptied_list_installs_nothing() {
  new_sandbox
  fake_brew
  fake starship
  fake npm
  echo '{"brew": {"core": ["git"], "gui": []}, "npm": []}' >"$SB_REPO/config/packages.json"
  run_install_code macos full 'install_macos_packages; setup_node'
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(calls | grep install)" "brew install git"
}

test_mac_without_jq_gets_it_before_the_package_lists() {
  new_sandbox jq
  fake_mac_with_short_lists
  fake brew "case \"\$*\" in
    --prefix) echo /opt/homebrew ;;
    list*) exit 1 ;;
    'install jq') $(installs_tool jq) ;;
  esac"
  run_install_code macos full 'setup_macos; setup_go_tools'
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(calls | grep '^brew install' | head -2)" \
    $'brew install jq\nbrew install brew-core'
  assert_contains "$(calls)" "go install from-go"
}

# An empty list would look like an install that succeeded.
test_mac_stops_when_the_package_lists_cannot_be_read() {
  local problem message
  for problem message in jq "jq" json "packages.json"; do
    new_sandbox $([[ $problem == jq ]] && echo jq)
    fake_brew
    fake_mac_with_short_lists
    [[ $problem == json ]] && echo '{"brew": ' >"$SB_REPO/config/packages.json"
    run_install_code macos full 'setup_macos; echo still-running'
    assert_equals "$RC" 1 "$problem: $OUT_END"
    assert_contains "$OUT_END" "$message" "$problem"
    assert_not_contains "$OUT" "still-running" "$problem"
    assert_not_contains "$(calls)" "brew-core" "$problem"
  done
}

test_mac_without_jq_does_not_get_it_from_a_skipped_homebrew() {
  new_sandbox jq
  fake_brew
  fake_mac_with_short_lists
  run_install_code macos full 'SKIP_BREW_PACKAGES=true; setup_macos; echo still-running'
  assert_equals "$RC" 1 "$OUT_END"
  assert_contains "$OUT_END" "cannot be read without jq"
  assert_not_contains "$OUT" "Installing jq"
  assert_empty "$(calls | grep '^brew' | grep -vx 'brew --prefix')" "Homebrew was used"
}

test_homebrew_that_cannot_be_downloaded_without_jq_is_explained() {
  new_sandbox jq
  run_install_code macos full 'setup_homebrew; echo still-running'
  assert_equals "$RC" 1 "$OUT_END"
  assert_contains "$OUT" "https://brew.sh"
  assert_not_contains "$OUT" "still-running"
  assert_not_contains "$(calls)" "curl"
}

test_force_brew_cancels_an_earlier_skip_brew() {
  new_sandbox
  fake xcode-select
  fake_brew
  install_command macos 'setup_shell() { :; }; create_symlinks() { :; }; main' \
    --core --skip-brew --force-brew
  in_sandbox "${reply[@]}"
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "brew install git"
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
  assert_contains "$(install_log)" "try again"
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

# The script uses sudo, so it must be the one that the digest in urls.json was made of.
test_starship_installer_runs_only_with_the_right_digest() {
  local digest
  for digest in right wrong; do
    new_sandbox
    fake brew 'case "$*" in list*|"install starship") exit 1 ;; esac'
    echo '{"brew": {"core": ["starship"]}}' >"$SB_REPO/config/packages.json"
    print -r -- "echo \"starship-installer \$*\" >>'$SB_CALLS'" >"$SANDBOX/installer"
    fake_download "$SANDBOX/installer"
    if [[ $digest == right ]]; then
      jq --arg sha "$(sha256_of "$SANDBOX/installer")" '.installers.starship_sha256 = $sha' \
        "$DOTFILES_DIR/config/urls.json" >"$SB_REPO/config/urls.json"
    fi
    run_install_code macos full 'install_macos_packages; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$digest: $OUT_END"
    if [[ $digest == right ]]; then
      assert_contains "$(calls)" "starship-installer -y"
      assert_contains "$OUT" "failed=[]"
    else
      assert_not_contains "$(calls)" "starship-installer" "a script with a wrong digest was run"
      assert_contains "$OUT" "sha256 mismatch"
      assert_contains "$OUT" "failed=[starship]"
    fi
  done
}

test_starship_can_be_left_out() {
  new_sandbox
  fake_brew
  echo '{"brew": {"core": ["git"]}}' >"$SB_REPO/config/packages.json"
  run_install_code macos full \
    'SKIP_STARSHIP=1; install_macos_packages; print -r -- "failed=[$FAILED_ITEMS]"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "failed=[]"
  assert_empty "$(calls | grep '^curl ')" "downloads"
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

# brew works out these two itself, and other programs would look for libraries there.
test_work_mac_keeps_the_real_homebrew_directories() {
  new_sandbox
  make_work_machine
  fake_brew
  run_install_code macos full \
    'setup_homebrew; print -r -- "[${HOMEBREW_PREFIX:-}${HOMEBREW_CELLAR:-}]"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "[]"
}

test_work_mac_gets_pypy_beside_its_python() {
  local pypy existing python3
  # Whether PyPy is there before the run, and a python3 of the user
  for pypy existing in no mine no none yes none; do
    new_sandbox
    make_work_machine
    fake python3 'echo "Python 3.9.6"'
    [[ $pypy == yes ]] && fake pypy3
    fake brew "case \"\$*\" in
      --prefix) echo /opt/homebrew ;;
      'install pypy3') ln -s brew '$SANDBOX/bin/pypy3' ;;
    esac"
    python3="$SB_HOME/.local/bin/python3"
    mkdir -p "${python3:h}"
    [[ $existing == mine ]] && echo mine >"$python3"
    run_install_code macos full 'setup_python; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$OUT_END"
    assert_contains "$OUT" "Python environment configured (PyPy)" "$pypy $existing"
    assert_contains "$OUT" "failed=[]" "$pypy $existing"
    # Scripts start `python3`, and not all of them run on PyPy
    if [[ $existing == mine ]]; then
      assert_equals "$(cat "$python3")" "mine" "the python3 of the user"
    elif [[ -e "$python3" || -L "$python3" ]]; then
      fail "python3 was replaced by PyPy, installed before: $pypy"
    fi
  done
}

test_work_mac_without_pypy_uses_the_system_python() {
  new_sandbox
  make_work_machine
  fake python3 'echo "Python 3.9.6"'
  fake brew 'case "$1" in --prefix) echo /opt/homebrew ;; *) echo "Error: no"; exit 1 ;; esac'
  run_install_code macos full 'setup_python; print -r -- "failed=[$FAILED_ITEMS]"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "Python environment configured (system)"
  assert_contains "$OUT" "failed=[PyPy3]"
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

# Proxies and firewalls can make a download hang there, whatever the mode.
test_core_mode_has_a_time_limit_only_on_a_work_mac() {
  local machine limit installed limited
  limit="$(jq -r '.brew.install' "$DOTFILES_DIR/config/timeouts.json")"
  for machine in work personal; do
    new_sandbox
    [[ $machine == personal ]] || make_work_machine
    fake_brew
    fake xcode-select
    fake timeout 'shift; exec "$@"'
    run_install_code macos core 'setup_shell() { :; }; create_symlinks() { :; }; main'
    assert_equals "$RC" 0 "$machine: $OUT_END"
    installed="$(calls | sed -n 's/^brew install //p')"
    limited="$(calls | sed -n "s/^timeout $limit brew install //p")"
    assert_contains "$installed" "neovim" "$machine"
    if [[ $machine == work ]]; then
      assert_equals "$limited" "$installed" "packages with a time limit"
    else
      assert_not_contains "$(calls)" "timeout"
    fi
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

# A fake pyenv: the current global version, then the installed ones. The pip3 among its shims
# is recorded as shim-pip3.
fake_pyenv() {
  local root="$SANDBOX/pyenv"
  mkdir -p "$root/shims"
  print -r -- "$1" >"$root/version"
  shift
  fake shim-pip3
  ln -s "$SANDBOX/bin/shim-pip3" "$root/shims/pip3"
  fake pyenv "case \"\$*\" in
    root) echo '$root' ;;
    global) cat '$root/version' ;;
    'global '*) echo \"\$2\" >'$root/version' ;;
    'versions --bare') printf '%s\\n' $* ;;
    versions) printf '  %s\\n' $* ;;
    'install --list') printf '  %s\\n' 3.12.9 3.12.11 3.14.0 ;;
  esac"
}

# zshrc puts the shims of pyenv first in PATH, so later shells and Neovim use its Python. The
# shell that starts the setup may not have them yet. Usage: assert_packages_go_to_pyenv <message>
assert_packages_go_to_pyenv() {
  assert_contains "$(calls)" "shim-pip3 install --upgrade pynvim" "$1"
  assert_empty "$(calls | grep '^pip3 ')" "$1: packages for another Python"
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
    assert_packages_go_to_pyenv "$current"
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
  assert_packages_go_to_pyenv 3.13.10
}

test_a_recent_system_python_is_used() {
  local version
  for version in 3.10.0 3.14.2; do
    new_sandbox
    fake_brew
    fake pip3
    fake python3 "echo 'Python $version'"
    fake_pyenv system 3.9.22
    run_install_code macos full setup_python
    assert_equals "$RC" 0 "$OUT_END"
    assert_contains "$OUT" "System Python $version is sufficient"
    assert_empty "$(calls | grep -E '^pyenv (install|global .)')" "$version"
    assert_not_empty "$(calls | grep '^pip3 install --upgrade pynvim')" "$version"
    assert_not_contains "$(calls)" "shim-pip3" "$version"
  done
}

test_python_is_built_from_the_configured_series() {
  new_sandbox
  fake_brew
  fake pip3
  fake python3 'echo "Python 3.9.1"'
  fake_pyenv system 3.9.22
  # No 3.13 is on offer, so this is the newest of the fallback series
  run_install_code macos full setup_python
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "pyenv install -v 3.12.11"$'\n'"pyenv global 3.12.11"
  assert_packages_go_to_pyenv 3.12.11
}

test_python_build_can_be_skipped_with_a_key() {
  local rest
  zmodload zsh/zpty || { skip "zsh has no zpty module"; return; }
  new_sandbox
  fake_brew
  fake pip3
  fake python3 'echo "Python 3.9.1"'
  fake_pyenv system 3.9.22
  install_command macos 'detect_system; setup_python
    read -t 1 -k 1 rest || rest=none
    print -r -- "failed=[$FAILED_ITEMS] unread=$rest"' full
  zpty terminal "sandbox_env ${(j: :)${(@qq)reply}}"
  # The first key is pressed before the question comes up, so it is no answer to it. If it
  # were taken for one, the second would still be unread at the end.
  zpty -w -n terminal e
  zpty -r terminal OUT "*within 5 seconds*"
  zpty -w -n terminal k
  while zpty -r terminal rest; do OUT+="$rest"; done
  zpty -d terminal
  assert_contains "$OUT" "failed=[] unread=none"
  assert_not_contains "$(calls)" "pyenv install -v"
  assert_contains "$(calls)" "pynvim" "the steps after the build"
}

# ── Language packages ───────────────────────────────────────────────────────

test_language_packages_are_ones_the_formatter_can_use() {
  new_sandbox
  fake_brew
  fake pip3
  fake npm
  run_install_code macos full 'setup_python; setup_node'
  assert_equals "$RC" 0 "$OUT_END"
  # sqlparse provides the `sqlformat` command; the package named sqlformat does not.
  assert_contains "$(calls)" "pip3 install --user sqlparse"
  assert_not_contains "$(calls)" "pip3 install --user sqlformat"
  assert_not_contains "$(calls)" "xmlformatter"
  assert_contains "$(calls)" "npm install -g neovim"
  assert_not_contains "$(calls)" "lua-fmt"
}

# The Python of Homebrew, like that of Debian, refuses packages without this option (PEP 668).
test_an_externally_managed_python_gets_its_packages() {
  new_sandbox
  fake pip3 'case "$*" in
    "install --help") echo "  --break-system-packages  Allow pip to modify" ;;
    *--break-system-packages*) ;;
    *) echo "error: externally-managed-environment" >&2; exit 1 ;;
  esac'
  run_install_code macos full 'setup_python; print -r -- "failed=[$FAILED_ITEMS]"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "pip3 install --break-system-packages --upgrade pynvim"
  assert_contains "$OUT" "failed=[]"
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
