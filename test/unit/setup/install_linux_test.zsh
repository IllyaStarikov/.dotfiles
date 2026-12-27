#!/usr/bin/env zsh
# The Linux half of install.sh, and bootstrap.sh, executed in a sandbox with fake package
# managers. See test/lib/install_sandbox.zsh. Runs on any system.

source "${0:A:h:h:h}/lib/install_sandbox.zsh"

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
  fake gitleaks
}

test_linux_installs_uncommon_packages_one_by_one() {
  local manager install bulk
  for manager install in \
    apt 'apt-get install -y' dnf 'dnf install -y' pacman 'pacman -S --noconfirm'; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.13.0
    # The distribution does not know this one
    fake sudo 'case "$*" in *git-delta*) exit 100 ;; esac'
    run_install_code $manager core install_linux_packages
    assert_equals "$RC" 0 "$OUT_END"
    assert_contains "$(calls)" "sudo $install git-delta"$'\n' "$manager"
    assert_contains "$OUT" "git-delta is not available from $manager" "$manager"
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

test_linux_without_jq_gets_it_before_the_package_lists() {
  local manager install
  local -a installs expected
  for manager install in \
    apt 'apt-get install -y' dnf 'dnf install -y' pacman 'pacman -S --noconfirm'; do
    new_sandbox jq
    fake_linux_tools
    fake_nvim 0.13.0
    fake sudo "case \"\$*\" in '$install jq') $(installs_tool jq) ;; esac"
    run_install_code $manager core install_linux_packages
    assert_equals "$RC" 0 "$manager: $OUT_END"
    installs=("${(@f)$(calls | sed -n "s/^sudo $install //p")}")
    expected=(
      jq
      "$(jq -r --arg list $manager '.[$list] | join(" ")' "$DOTFILES_DIR/config/packages.json")"
      git-delta
    )
    assert_equals "${(F)installs}" "${(F)expected}" "$manager"
  done
}

# An empty list would look like an install that succeeded.
test_linux_stops_when_the_package_lists_cannot_be_read() {
  local problem message
  for problem message in jq "jq" json "packages.json"; do
    new_sandbox $([[ $problem == jq ]] && echo jq)
    fake_linux_tools
    [[ $problem == json ]] && echo '{"apt": ' >"$SB_REPO/config/packages.json"
    run_install_code apt core 'install_linux_packages; echo still-running'
    assert_equals "$RC" 1 "$problem: $OUT_END"
    assert_contains "$OUT_END" "$message" "$problem"
    assert_not_contains "$OUT" "still-running" "$problem"
  done
}

# A container or a minimal system can be used as root, without a sudo command.
test_only_root_can_do_without_sudo() {
  local manager install
  for manager install in \
    apt 'apt-get install -y' dnf 'dnf install -y' pacman 'pacman -S --noconfirm'; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.13.0
    rm "$SANDBOX/bin/sudo"
    fake id 'echo 0'
    run_install_code $manager core 'install_linux_packages; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$manager: $OUT_END"
    assert_not_empty "$(calls | grep "^$install .*ripgrep")" "$manager"
    assert_contains "$OUT" "failed=[]" "$manager"

    : >"$SB_CALLS"
    fake id 'echo 1000'
    run_install_code $manager core 'install_linux_packages; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$manager: $OUT_END"
    assert_not_contains "$(calls)" "$install" "$manager was started without its rights"
    assert_contains "$OUT" "failed=[$manager packages" "$manager"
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
    run_install_on $manager full
    assert_equals "$RC" 0 "$manager: $OUT_END"
    assert_equals "$(readlink "$SB_HOME/.zshrc")" "$SB_REPO/src/zsh/zshrc" "$manager"
    for item in "$manager packages" gitleaks starship lazygit Alacritty WezTerm Rust \
      "tree-sitter CLI" fnm; do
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

# ── Pinned releases ─────────────────────────────────────────────────────────

# Release an executable, as a tar or zip archive. It records its calls as release-<name>.
# Usage: serve_binary <name> <tar.gz|zip> [body of the fake]
serve_binary() {
  local program="$SANDBOX/bin/release-$1" stage="$SANDBOX/stage" archive="$SANDBOX/release.$2"
  mkdir -p "$stage"
  fake "release-$1" "${3:-}"
  case "$2" in
    tar.gz)
      ln -s "$program" "$stage/$1"
      tar -czf "$archive" -C "$stage" "$1"
      ;;
    zip)
      # A file, although a new one starts slowly on macOS (see stand_in.sh): unzip may refuse
      # to make a link that leads out of the directory it unpacks to.
      print -r -- $'#!/bin/sh\n'"exec '$program' \"\$@\"" >"$stage/$1"
      chmod +x "$stage/$1"
      (cd "$stage" && zip -q "$archive" "$1")
      ;;
  esac
  serve_release "$1" "$archive"
}

test_every_release_has_a_download_and_a_digest_per_architecture() {
  local name arch url
  local -a places=('github\.com/.*/releases/download/v' 'static\.rust-lang\.org/rustup/archive/')
  for name in neovim gitleaks fnm lazygit starship rustup; do
    for arch in x86_64 arm64; do
      url="$(jq -r ".releases.$name.linux_$arch" "$DOTFILES_DIR/config/urls.json")"
      assert_match "$url" "^https://(${(j:|:)places})[0-9.]+/" "$name $arch"
      assert_match "$(jq -r ".releases.$name.linux_${arch}_sha256" \
        "$DOTFILES_DIR/config/urls.json")" '^[0-9a-f]{64}$' "$name $arch"
    done
  done
}

# ── gitleaks ────────────────────────────────────────────────────────────────

test_gitleaks_that_the_hook_cannot_use_is_replaced_by_the_release() {
  local machine asset
  for machine asset in x86_64 linux_x64 aarch64 linux_arm64; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.13.0
    fake uname "echo $machine"
    # Debian and Ubuntu package one that does not know the command yet
    fake gitleaks '[ "$1" != git ]'
    serve_binary gitleaks tar.gz '[ "$1" = git ]'
    run_install_code apt core \
      'install_linux_packages; gitleaks git after-install; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$OUT_END"
    assert_contains "$(calls)" "_$asset.tar.gz"
    assert_contains "$(calls)" "release-gitleaks git after-install"
    assert_contains "$OUT" "failed=[]"
    assert_file_executable "$SB_HOME/.local/bin/gitleaks"
  done
}

test_usable_gitleaks_is_kept() {
  new_sandbox
  fake_linux_tools
  fake_nvim 0.13.0
  run_install_code dnf core install_linux_packages
  assert_equals "$RC" 0 "$OUT_END"
  assert_not_contains "$(calls)" "gitleaks/releases"
}

test_unusable_gitleaks_release_is_a_warning() {
  local problem reason
  for problem reason in \
    download "could not be downloaded" \
    digest "sha256 mismatch" \
    too-old "gitleaks release does not work"; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.13.0
    rm "$SANDBOX/bin/gitleaks"
    case $problem in
      download) ;; # the default fake curl fails
      digest)
        serve_binary gitleaks tar.gz
        cp "$DOTFILES_DIR/config/urls.json" "$SB_REPO/config/urls.json"
        ;;
      too-old) serve_binary gitleaks tar.gz '[ "$1" != git ]' ;;
    esac
    run_install_code apt core 'install_linux_packages; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$problem: $OUT_END"
    assert_contains "$OUT" "$reason" "$problem"
    assert_contains "$OUT" "failed=[gitleaks]" "$problem"
    [[ ! -e "$SB_HOME/.local/bin/gitleaks" ]] || fail "$problem: installed an unusable release"
  done
}

# ── lazygit and Starship ────────────────────────────────────────────────────

# Install the release of a tool that is missing, for each architecture, and once more with a
# digest that does not match. Nothing else may be downloaded.
# Usage: check_verified_release <name> <package manager> <x86_64 archive> <aarch64 archive>
check_verified_release() {
  local name="$1" manager="$2" digest machine archive downloads
  for digest machine archive in right x86_64 "$3" right aarch64 "$4" wrong x86_64 "$3"; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.13.0
    rm "$SANDBOX/bin/$name"
    fake uname "echo $machine"
    serve_binary "$name" tar.gz
    [[ $digest == right ]] || cp "$DOTFILES_DIR/config/urls.json" "$SB_REPO/config/urls.json"
    run_install_code $manager core 'install_linux_packages; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$manager: $OUT_END"
    downloads=("${(@f)$(calls | sed -n 's/^curl .* //p')}")
    assert_equals "${#downloads}" 1 "$manager: downloads: $downloads"
    assert_match "$downloads" "/releases/download/.*$archive\$" "$manager"
    if [[ $digest == right ]]; then
      assert_file_executable "$SB_HOME/.local/bin/$name" "$manager"
      assert_contains "$OUT" "failed=[]" "$manager"
    else
      [[ ! -e "$SB_HOME/.local/bin/$name" ]] || fail "installed a release with a wrong digest"
      assert_not_contains "$(calls)" "release-$name"
      assert_contains "$OUT" "sha256 mismatch" "$manager"
      assert_contains "$OUT" "failed=[$name]" "$manager"
    fi
    assert_not_contains "$(calls)" "sudo install" "a download was installed as root"
  done
}

test_debian_gets_lazygit_from_its_verified_release() {
  check_verified_release lazygit apt _linux_x86_64.tar.gz _linux_arm64.tar.gz
}

test_starship_comes_from_its_verified_release() {
  local manager
  for manager in apt dnf pacman; do
    check_verified_release starship $manager \
      /starship-x86_64-unknown-linux-musl.tar.gz /starship-aarch64-unknown-linux-musl.tar.gz
  done
}

# The image for the end-to-end tests does without it.
test_starship_can_be_left_out() {
  new_sandbox
  fake_linux_tools
  fake_nvim 0.13.0
  rm "$SANDBOX/bin/starship"
  run_install_code apt core \
    'SKIP_STARSHIP=1; install_linux_packages; print -r -- "failed=[$FAILED_ITEMS]"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "failed=[]"
  assert_empty "$(calls | grep '^curl ')" "downloads"
}

test_other_distributions_package_lazygit() {
  local manager install
  for manager install in dnf 'dnf install -y' pacman 'pacman -S --noconfirm'; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.13.0
    rm "$SANDBOX/bin/lazygit"
    run_install_code $manager core install_linux_packages
    assert_equals "$RC" 0 "$OUT_END"
    assert_contains "$(calls)" "sudo $install lazygit"
    assert_not_contains "$(calls)" "copr" "a third-party repository was added"
  done
}

# ── Rust ────────────────────────────────────────────────────────────────────

# The installer is a program, not an archive, and it acts as rustup under any other name.
test_rust_comes_from_its_verified_installer() {
  local digest machine target
  local -a leftovers
  for digest machine target in \
    right x86_64 x86_64-unknown-linux-gnu \
    right aarch64 aarch64-unknown-linux-gnu \
    wrong x86_64 x86_64-unknown-linux-gnu; do
    new_sandbox
    fake_linux_tools
    fake alacritty
    fake wezterm
    fake_nvim 0.13.0
    fake uname "echo $machine"
    print -r -- $'#!/bin/sh\n'"echo \"run \${0##*/} \$*\" >>'$SB_CALLS'" >"$SANDBOX/release"
    serve_release rustup "$SANDBOX/release"
    [[ $digest == right ]] || cp "$DOTFILES_DIR/config/urls.json" "$SB_REPO/config/urls.json"
    run_install_code apt full 'install_linux_packages; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$digest $machine: $OUT_END"
    assert_match "$(calls | grep '^curl ')" "/$target/rustup-init\$" "$digest $machine"
    if [[ $digest == right ]]; then
      assert_equals "$(calls | grep '^run ')" "run rustup-init -y" "$machine"
      assert_contains "$OUT" "failed=[]" "$machine"
    else
      assert_not_contains "$(calls)" "run rustup-init" "a program with a wrong digest was run"
      assert_contains "$OUT" "sha256 mismatch"
      assert_contains "$OUT" "failed=[Rust]"
    fi
    leftovers=("$SANDBOX"/tmp/*(DN))
    assert_empty "$leftovers" "$digest $machine: temporary files"
  done
}

# ── Node ────────────────────────────────────────────────────────────────────

test_linux_node_comes_from_fnm() {
  if ! command -v zip &>/dev/null || ! command -v unzip &>/dev/null; then
    skip "zip and unzip are not installed"
    return
  fi
  local machine asset package
  for machine asset in x86_64 fnm-linux aarch64 fnm-arm64; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.13.0
    fake uname "echo $machine"
    fake npm 'echo "not the npm of fnm"; exit 1'
    fake fnm-npm
    mkdir "$SANDBOX/node"
    ln -s "$SANDBOX/bin/fnm-npm" "$SANDBOX/node/npm"
    # Like the real one: no default version yet, and `env` prints shell code
    serve_binary fnm zip "case \"\$*\" in
      default) exit 1 ;;
      env*) echo 'export PATH=\"$SANDBOX/node:\$PATH\"' ;;
    esac"
    # nvm's installer added itself to ~/.zshrc, which is a file in the repository
    ln -s "$SB_REPO/src/zsh/zshrc" "$SB_HOME/.zshrc"
    run_install_code apt core \
      'install_linux_packages; setup_node; print -r -- "failed=[$FAILED_ITEMS]"'
    assert_equals "$RC" 0 "$OUT_END"
    assert_contains "$(calls)" "/$asset.zip"
    assert_contains "$(calls)" \
      $'release-fnm install --lts\n'"release-fnm default lts-latest"$'\n'
    for package in "${(@f)$(jq -r '.npm[]' "$DOTFILES_DIR/config/packages.json")}"; do
      assert_contains "$(calls)" "fnm-npm install -g $package"
    done
    assert_contains "$OUT" "failed=[]"
    cmp -s "$SB_REPO/src/zsh/zshrc" "$DOTFILES_DIR/src/zsh/zshrc" || fail "~/.zshrc was edited"
    assert_not_contains "$(calls)" "nvm"
  done
}

# ── Python ──────────────────────────────────────────────────────────────────

test_pynvim_comes_from_the_distribution_when_pip_fails() {
  local manager install package available failed
  for manager install package in \
    apt 'apt-get install -y' python3-pynvim \
    dnf 'dnf install -y' python3-neovim \
    pacman 'pacman -S --noconfirm' python-pynvim; do
    for available failed in yes '' no pynvim; do
      new_sandbox
      echo '{"pip": {"optional": []}}' >"$SB_REPO/config/packages.json"
      fake pip3 'exit 1'
      fake sudo "[ $available = yes ] && [ \"\$*\" = '$install $package' ]"
      run_install_code $manager full 'setup_python; print -r -- "failed=[$FAILED_ITEMS]"'
      assert_equals "$RC" 0 "$manager: $OUT_END"
      assert_contains "$(calls)" "sudo $install $package" "$manager"
      assert_contains "$OUT" "failed=[$failed]" "$manager, available: $available"
    done
  done
}

# ── Neovim ──────────────────────────────────────────────────────────────────

# Release an nvim of the given version.
serve_neovim_release() {
  local version="$1" stage="$SANDBOX/stage/nvim-linux"
  mkdir -p "$stage/bin"
  fake release-nvim "[ \"\$1\" = --version ] && echo 'NVIM v$version'; exit 0"
  ln -s "$SANDBOX/bin/release-nvim" "$stage/bin/nvim"
  tar -czf "$SANDBOX/release.tar.gz" -C "$SANDBOX/stage" nvim-linux
  serve_release neovim "$SANDBOX/release.tar.gz"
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
  local problem reason
  for problem reason in \
    download "could not be downloaded" \
    digest "sha256 mismatch" \
    layout "release does not work" \
    too-old "release does not work"; do
    new_sandbox
    fake_linux_tools
    fake_nvim 0.9.5
    case $problem in
      download) ;; # the default fake curl fails
      digest)
        serve_neovim_release 0.13.0
        cp "$DOTFILES_DIR/config/urls.json" "$SB_REPO/config/urls.json"
        ;;
      layout)
        echo readme >"$SANDBOX/README"
        tar -czf "$SANDBOX/release.tar.gz" -C "$SANDBOX" README
        serve_release neovim "$SANDBOX/release.tar.gz"
        ;;
      too-old) serve_neovim_release 0.11.0 ;;
    esac
    run_install_code apt core 'install_linux_packages; echo still-running'
    assert_equals "$RC" 0 "$problem: $OUT_END"
    assert_contains "$OUT" "still-running" "$problem"
    assert_contains "$OUT" "$reason" "$problem"
    assert_contains "$OUT" "the Neovim config will not work" "$problem"
    [[ ! -e "$SB_HOME/.local/bin/nvim" ]] || fail "$problem: linked an unusable release"
  done
}

# A file there is not the installer's link, so it is the user's.
test_own_neovim_in_local_bin_is_kept() {
  new_sandbox
  fake_linux_tools
  fake_nvim 0.9.5
  serve_neovim_release 0.13.0
  mkdir -p "$SB_HOME/.local/bin"
  echo mine >"$SB_HOME/.local/bin/nvim"
  run_install_code apt core 'install_linux_packages; print -r -- "failed=[$FAILED_ITEMS]"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(cat "$SB_HOME/.local/bin/nvim")" mine
  assert_contains "$OUT" "nvim is not a symlink, leaving it alone"
  assert_contains "$OUT" "failed=[Neovim]"
}

# ── bootstrap.sh ────────────────────────────────────────────────────────────

test_bootstrap_installs_prerequisites_then_runs_install() {
  local manager commands
  # A new Debian system has no package lists before the first update
  for manager commands in \
    apt-get $'sudo apt-get update\nsudo apt-get install -y' \
    dnf 'sudo dnf install -y' \
    pacman 'sudo pacman -Syu --noconfirm --needed'; do
    new_sandbox zsh jq
    rm "$SANDBOX"/bin/{git,curl}
    fake id 'echo 1000'
    fake $manager
    # "Installing" the packages is what makes zsh available
    fake zsh
    mv "$SANDBOX/bin/zsh" "$SANDBOX/zsh"
    fake sudo "case \"\$*\" in *zsh*) mv '$SANDBOX/zsh' '$SANDBOX/bin/zsh' ;; esac"
    in_sandbox sh "$SB_REPO/src/setup/bootstrap.sh" --core --skip-brew
    assert_equals "$RC" 0 "$manager: $OUT_END"
    assert_equals "$(calls | grep '^sudo')" "$commands zsh git curl jq" "$manager"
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
