#!/usr/bin/env zsh
# install.sh as a program: it starts, describes itself, and recognises the system. What it
# installs is tested in install_test.zsh, install_packages_test.zsh and install_linux_test.zsh.

source "${0:A:h:h:h}/lib/install_sandbox.zsh"

test_help_describes_every_mode_and_changes_nothing() {
  local option word before
  new_sandbox
  before="$(snapshot_dir "$SB_HOME")"
  for option in --help -h; do
    # Through its #! line, as a user would start it
    in_sandbox "$SB_REPO/src/setup/install.sh" "$option"
    assert_equals "$RC" 0 "$option: $OUT_END"
    for word in Usage --full --core --symlinks --skip-brew --dry-run; do
      assert_contains "$OUT" "$word" "$option"
    done
  done
  assert_empty "$(calls)" "commands run"
  assert_equals "$(snapshot_dir "$SB_HOME")" "$before" "files in HOME"
}

test_system_and_package_manager_are_detected() {
  local system expected
  for system expected in \
    macos "macos none" apt "linux apt" dnf "linux dnf" pacman "linux pacman"; do
    new_sandbox
    run_install_code $system core 'print -r -- "detected: $OS ${PKG_MANAGER:-none}"'
    assert_equals "$RC" 0 "$OUT_END"
    assert_contains "$OUT" "detected: $expected"
  done
}

test_unsupported_systems_are_refused_before_anything_is_linked() {
  local mode system message
  for mode in --core --full; do
    for system message in \
      freebsd14.1 "Unsupported operating system: freebsd14.1" \
      linux-gnu "No supported package manager found" \
      linux-musl "No supported package manager found"; do
      new_sandbox
      in_sandbox zsh -f -c "OSTYPE=$system; source '$SB_REPO/src/setup/install.sh' $mode; main"
      assert_equals "$RC" 1 "$system $mode: $OUT_END"
      assert_contains "$OUT" "$message" "$mode"
      [[ ! -e "$SB_HOME/.zshrc" ]] || fail "$system $mode: the dotfiles were linked"
    done
  done
}

# The message is all that a user of another distribution gets, so what it names must work.
test_an_unknown_distribution_is_told_how_to_go_on() {
  local command
  new_sandbox
  in_sandbox zsh -f -c "OSTYPE=linux-gnu; source '$SB_REPO/src/setup/install.sh' --core; main"
  assert_equals "$RC" 1 "$OUT_END"
  assert_file_exists "$(print -r -- "$OUT" | grep -oE '[^ ]+/packages\.json')" "the package lists"
  command="$(print -r -- "$OUT" | sed -n 's/.* run: //p')"
  assert_not_empty "$command" "the message should name a command" || return
  in_sandbox zsh -f -c "OSTYPE=linux-gnu; source $command; main"
  assert_equals "$RC" 0 "$command: $OUT_END"
  assert_equals "$(readlink "$SB_HOME/.zshrc")" "$SB_REPO/src/zsh/zshrc" "$command"
}

run_test_functions
run_tests
