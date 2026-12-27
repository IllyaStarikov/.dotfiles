#!/usr/bin/env zsh
# Whole runs of install.sh in a private HOME: what a new machine ends up with, and what a
# second run changes. Commands that reach the machine or the network are fakes, see
# test/lib/install_sandbox.zsh. The single steps are tested in test/unit/setup/.

source "${0:A:h:h}/lib/install_sandbox.zsh"

# Everything in HOME except the repository and the logs, one entry per line.
home_listing() {
  snapshot_dir "$SB_HOME" | grep -vE "^$SB_HOME/(\.dotfiles|\.local/state/dotfiles)/"
}

# The links that every mode creates.
assert_dotfiles_linked() {
  local target source
  for target source in \
    .zshrc zsh/zshrc \
    .zshenv zsh/zshenv \
    .gitconfig git/gitconfig \
    .tmux.conf tmux.conf \
    .config/nvim neovim \
    .config/kitty kitty; do
    assert_equals "$(readlink "$SB_HOME/$target")" "$SB_REPO/src/$source" "~/$target"
  done

  local link
  for link in "$SB_HOME"/*(DN@) "$SB_HOME"/.config/**/*(DN@) "$SB_HOME"/.local/**/*(DN@); do
    [[ -e "$link" ]] || fail "$link is a broken link to $(readlink "$link")"
  done
}

# Every step of a full install on a Mac, as a fake that succeeds. git is the real one,
# because the setup configures it and installs hooks into the repository.
fake_full_mac() {
  local tool
  use_short_package_lists
  fake_brew
  for tool in xcode-select defaults killall starship pip3 go gem perl cpan npm nvim gitleaks; do
    fake $tool
  done
  fake fnm 'case "$1 $#" in "default 1") exit 1 ;; env*) ;; esac'
  rm "$SANDBOX/bin/git"
  ln -s "$(whence -p git)" "$SANDBOX/tools/git"
}

# git in the sandbox's copy of the repository. Prints what git prints.
repo_git() {
  in_sandbox git -C "$SB_REPO" -c user.name=test -c user.email=test@example.invalid "$@"
  print -r -- "$OUT"
}

test_first_run_keeps_existing_files_and_a_second_run_changes_nothing() {
  local first
  new_sandbox
  mkdir -p "$SB_HOME/.config/nvim"
  echo "my old zshrc" >"$SB_HOME/.zshrc"
  echo "my old init" >"$SB_HOME/.config/nvim/init.lua"

  run_install --symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "Setup complete"
  assert_dotfiles_linked
  assert_equals "$(cat "$SB_HOME"/.dotfiles.backups/*/.zshrc)" "my old zshrc"
  assert_equals "$(cat "$SB_HOME"/.dotfiles.backups/*/.config/nvim/init.lua)" "my old init"
  first="$(home_listing)"

  run_install --symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(home_listing)" "$first" "the second run changed HOME"
}

test_core_install_without_homebrew_only_links() {
  new_sandbox
  fake_brew
  run_install_on macos --core --skip-brew
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "Setup complete"
  assert_dotfiles_linked
  assert_empty "$(calls | grep '^brew' | grep -vx 'brew --prefix')" "Homebrew was used"
}

test_core_install_survives_a_failing_package() {
  new_sandbox
  fake xcode-select
  fake brew 'case "$*" in
    --prefix) echo /opt/homebrew ;;
    list*|"install tmux") exit 1 ;;
  esac'
  run_install_on macos --core
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "Setup finished with failures (1): tmux"
  assert_contains "$(calls)" "brew install ripgrep"
  assert_dotfiles_linked
}

test_full_install_does_every_step_and_leaves_the_repository_clean() {
  local step first
  new_sandbox
  fake_full_mac
  repo_git init -q >/dev/null
  repo_git add -A >/dev/null
  repo_git commit -qm start >/dev/null
  assert_equals "$RC" 0 "could not commit the sandbox: $OUT"

  run_install_on macos --full
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "Setup complete"
  assert_dotfiles_linked
  for step in \
    "xcode-select -p" \
    "brew install git" \
    "brew install --cask app" \
    "defaults write" \
    "pip3 install" \
    "go install" \
    "gem install" \
    "npm install -g" \
    "nvim --headless"; do
    assert_contains "$(calls)" "$step"
  done
  assert_equals "$(readlink "$SB_REPO/.git/hooks/pre-commit")" "$SB_REPO/src/git/pre-commit-hook"
  # Links in HOME lead into the repository, so a tool that edits its own config edits it.
  assert_empty "$(repo_git status --porcelain)" "the install changed tracked files"
  assert_empty "$(calls | grep '^sudo')" "sudo was used on a Mac"

  first="$(home_listing)"
  run_install_on macos --full
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(home_listing)" "$first" "the second run changed HOME"
  assert_empty "$(repo_git status --porcelain)" "the second run changed tracked files"
}

# --skip-brew is for a Mac where Homebrew hangs or must not be installed.
test_full_install_without_homebrew_never_uses_it() {
  local machine
  for machine in personal work without-homebrew; do
    new_sandbox
    fake_full_mac
    repo_git init -q >/dev/null
    # Too old, so the setup looks for a newer Python
    fake python3 'echo "Python 3.9.6"'
    fake pyenv '[ "$*" != "install --list" ] || echo "  3.13.6"'
    case $machine in
      work) make_work_machine ;;
      without-homebrew) rm "$SANDBOX/bin/brew" ;;
    esac
    run_install_on macos --full --skip-brew
    assert_equals "$RC" 0 "$machine: $OUT_END"
    assert_contains "$OUT" "Setup complete" "$machine"
    assert_dotfiles_linked
    assert_empty "$(calls | grep '^brew' | grep -vx 'brew --prefix')" "$machine: Homebrew was used"
    assert_contains "$(calls)" "npm install -g" "$machine"
    if [[ $machine == work ]]; then
      assert_contains "$OUT" "PyPy is not installed, using system Python"
    else
      assert_contains "$(calls)" "pyenv install -v 3.13.6" "$machine"
    fi
  done
}

run_test_functions
run_tests
