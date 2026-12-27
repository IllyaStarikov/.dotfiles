#!/usr/bin/env zsh
# The Linux half of install.sh, and bootstrap.sh, executed in a sandbox with fake package
# managers. See test/lib/install_sandbox.zsh. Runs on any system.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"
source "$DOTFILES_DIR/test/lib/install_sandbox.zsh"

# A fake nvim that reports the given version.
fake_nvim() {
  fake nvim "[ \"\$1\" = --version ] && echo 'NVIM v$1'; exit 0"
}

# ── Linux packages ──────────────────────────────────────────────────────────

# Everything install_linux_packages would otherwise try to download.
fake_linux_tools() {
  fake starship
  fake lazygit
  fake tree-sitter
  fake cargo
}

test_linux_installs_uncommon_packages_one_by_one() {
  local manager install tool bulk
  for manager install in \
    apt 'apt-get install -y' dnf 'dnf install -y' pacman 'pacman -S --noconfirm'; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.13.0
    # The distribution does not know these two
    fake sudo 'case "$*" in *git-delta*|*gitleaks*) exit 100 ;; esac'
    run_install_code $manager core install_linux_packages
    assert_equals "$RC" 0 "$OUT_END"
    for tool in git-delta gitleaks; do
      assert_contains "$(calls)" "sudo $install $tool"$'\n' "$manager"
      assert_contains "$OUT" "$tool is not available from $manager" "$manager"
    done
    bulk="$(calls | grep "^sudo $install .*ripgrep")"
    assert_not_empty "$bulk" "$manager bulk install"
    assert_not_contains "$bulk" "git-delta" "$manager bulk install"
  done
}

test_debian_names_get_links() {
  new_sandbox
  fake_linux_tools
  fake_nvim 0.13.0
  fake fdfind 'echo real-fd'
  fake batcat 'echo real-bat'
  run_install_code apt core 'install_linux_packages; fd; bat'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "real-fd"
  assert_contains "$OUT" "real-bat"
  assert_equals "$(readlink "$SB_HOME/.local/bin/fd")" "$SANDBOX/bin/fdfind"
}

test_upstream_names_are_left_alone() {
  new_sandbox
  fake_linux_tools
  fake_nvim 0.13.0
  local name
  for name in fd fdfind bat; do fake $name; done
  run_install_code dnf core install_linux_packages
  assert_equals "$RC" 0 "$OUT_END"
  local -a links=("$SB_HOME"/.local/bin/*(N))
  assert_empty "$links"
}

test_builtin_linux_lists_match_packages_json() {
  local manager without
  local -A installs
  for manager in apt dnf pacman; do
    for without in none jq; do
      new_sandbox "$without"
      fake_linux_tools
      fake_nvim 0.13.0
      run_install_code $manager core install_linux_packages
      assert_equals "$RC" 0 "$OUT_END"
      installs[$without]="$(calls | grep '^sudo')"
    done
    assert_contains "${installs[jq]}" "ripgrep" "$manager"
    assert_equals "${installs[jq]}" "${installs[none]}" "$manager"
  done
}

# ── Failing optional steps ──────────────────────────────────────────────────

test_failing_downloads_still_link_the_dotfiles() {
  local manager item
  for manager in apt dnf pacman; do
    new_sandbox
    fake_nvim 0.13.0
    fake sudo 'case "$1" in tee|gpg) cat >/dev/null ;; esac; exit 100'
    fake cargo 'exit 101'
    fake "${${manager/#%apt/apt-get}}"
    in_sandbox zsh -f -c 'OSTYPE=linux-gnu; source "$1" full
      setup_python() { :; }; setup_go_tools() { :; }; setup_ruby_tools() { :; }
      setup_latex_tools() { :; }; setup_node() { :; }; main' \
      install "$SB_REPO/src/setup/install.sh"
    assert_equals "$RC" 0 "$manager: $OUT_END"
    assert_equals "$(readlink "$SB_HOME/.zshrc")" "$SB_REPO/src/zsh/zshrc" "$manager"
    for item in "$manager packages" starship lazygit Alacritty WezTerm Rust "tree-sitter CLI"; do
      assert_contains "${OUT##*Setup finished with failures}" "$item" "$manager"
    done
  done
}

test_wezterm_repository_is_added_only_with_its_key() {
  local list=/etc/apt/sources.list.d/wezterm.list downloads
  for downloads in yes no; do
    new_sandbox
    fake_linux_tools
    fake alacritty
    fake rustup
    fake_nvim 0.13.0
    fake sudo 'case "$1" in tee|gpg) cat >/dev/null ;; esac'
    [[ $downloads == no ]] || fake curl 'echo key'
    run_install_code apt full 'install_linux_packages; echo still-running'
    assert_contains "$OUT" "still-running" "$downloads"
    if [[ $downloads == yes ]]; then
      assert_contains "$(calls)" "sudo tee $list"
      assert_contains "$(calls)" "sudo apt-get install -y wezterm"
      assert_not_contains "$(calls)" "sudo rm"
    else
      assert_not_contains "$(calls)" "sudo tee $list"
      assert_not_contains "$(calls)" "install -y wezterm"
      assert_contains "$(calls)" "sudo rm -f $list"
    fi
  done
}

# ── Neovim release on Linux ─────────────────────────────────────────────────

# Build a release archive that holds an nvim of the given version, make curl deliver it and
# put its digest in the sandbox's urls.json.
serve_neovim_release() {
  local version="$1" stage="$SANDBOX/stage/nvim-linux" digest
  mkdir -p "$stage/bin"
  print -r -- "#!/bin/sh
printf '%s\\n' \"release-nvim \$*\" >>'$SB_CALLS'
[ \"\$1\" = --version ] && echo 'NVIM v$version'
exit 0" >"$stage/bin/nvim"
  chmod +x "$stage/bin/nvim"
  tar -czf "$SANDBOX/release.tar.gz" -C "$SANDBOX/stage" nvim-linux
  digest="$( (shasum -a 256 "$SANDBOX/release.tar.gz" 2>/dev/null \
    || sha256sum "$SANDBOX/release.tar.gz") | awk '{print $1}')"
  fake curl "while [ \$# -gt 1 ]; do
    [ \"\$1\" = -o ] && exec cp '$SANDBOX/release.tar.gz' \"\$2\"
    shift
  done
  exit 1"
  jq --arg sha "$digest" \
    '.releases.neovim.linux_x86_64_sha256 = $sha | .releases.neovim.linux_arm64_sha256 = $sha' \
    "$DOTFILES_DIR/config/urls.json" >"$SB_REPO/config/urls.json"
}

test_old_linux_neovim_is_replaced_by_the_release() {
  local machine asset
  for machine asset in x86_64 nvim-linux-x86_64 aarch64 nvim-linux-arm64; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.9.5
    fake uname "echo $machine"
    serve_neovim_release 0.13.0
    # The rest of the setup must use the new one
    run_install_code apt core 'install_linux_packages; nvim after-install'
    assert_equals "$RC" 0 "$OUT_END"
    assert_contains "$(calls)" "/$asset.tar.gz"
    assert_contains "$(calls)" "release-nvim after-install" "$OUT_END"
    assert_contains "$("$SB_HOME/.local/bin/nvim" --version)" "NVIM v0.13.0"
  done
}

test_recent_linux_neovim_is_kept() {
  local version
  for version in 0.12.0 0.13.0 1.0.0; do
    new_sandbox
    fake_linux_tools
    fake_nvim $version
    run_install_code apt core install_linux_packages
    assert_equals "$RC" 0 "$OUT_END"
    assert_not_contains "$(calls)" "neovim/releases" "nvim $version"
  done
}

test_unusable_neovim_release_is_a_warning() {
  local problem
  for problem in download digest too-old; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.9.5
    case $problem in
      download) ;; # the default fake curl fails
      digest)
        serve_neovim_release 0.13.0
        cp "$DOTFILES_DIR/config/urls.json" "$SB_REPO/config/urls.json"
        ;;
      too-old) serve_neovim_release 0.11.0 ;;
    esac
    run_install_code apt core 'install_linux_packages; echo still-running'
    assert_equals "$RC" 0 "$problem: $OUT_END"
    assert_contains "$OUT" "still-running" "$problem"
    assert_contains "$OUT" "the Neovim config will not work" "$problem"
    [[ ! -e "$SB_HOME/.local/bin/nvim" ]] || fail "$problem: linked an unusable release"
  done
}

# ── bootstrap.sh ────────────────────────────────────────────────────────────

test_bootstrap_installs_prerequisites_then_runs_install() {
  local manager install
  for manager install in apt-get 'apt-get install -y' dnf 'dnf install -y' \
    pacman 'pacman -Syu --noconfirm --needed'; do
    new_sandbox zsh jq
    rm "$SANDBOX/bin/curl"
    fake id 'echo 1000'
    fake $manager
    # "Installing" the packages is what makes zsh available
    fake sudo "case \"\$*\" in *zsh*)
      printf '#!/bin/sh\necho \"zsh \$*\" >>$SB_CALLS\n' >'$SANDBOX/bin/zsh'
      chmod +x '$SANDBOX/bin/zsh' ;;
    esac"
    in_sandbox sh "$SB_REPO/src/setup/bootstrap.sh" --core --skip-brew
    assert_equals "$RC" 0 "$manager: $OUT_END"
    assert_contains "$(calls)" "sudo $install zsh curl jq"$'\n' "$manager"
    assert_equals "$(calls | tail -1)" \
      "zsh $SB_REPO/src/setup/install.sh --core --skip-brew" "$manager"
  done
}

test_bootstrap_as_root_needs_no_sudo() {
  new_sandbox jq
  rm "$SANDBOX/bin/sudo"
  fake id 'echo 0'
  fake zsh
  fake dnf
  in_sandbox sh "$SB_REPO/src/setup/bootstrap.sh"
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "dnf install -y jq"
}

test_bootstrap_installs_nothing_when_everything_is_there() {
  new_sandbox
  fake zsh
  fake apt-get
  in_sandbox sh "$SB_REPO/src/setup/bootstrap.sh" --symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(calls)" "zsh $SB_REPO/src/setup/install.sh --symlinks"
}

test_bootstrap_without_a_package_manager_says_what_is_missing() {
  new_sandbox zsh jq
  in_sandbox sh "$SB_REPO/src/setup/bootstrap.sh"
  assert_equals "$RC" 1 "$OUT_END"
  assert_contains "$OUT" "zsh jq"
}

run_test_functions
run_tests
