#!/usr/bin/env zsh
# src/setup/README.md describes the setup scripts as they are. The scripts run in a sandbox,
# see test/lib/install_sandbox.zsh.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"

source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/install_sandbox.zsh"

README="$DOTFILES_DIR/src/setup/README.md"
SCRIPTS=(install.sh update.sh symlinks.sh uninstall.sh)

# Print the README's section about a script.
section() {
  awk -v heading="### $1" '/^##/ { on = ($0 == heading) } on' "$README"
}

# Print the long options in the input, each one once.
options_in() {
  grep -oE -- '--[a-z][a-z-]*' | sort -u
}

# With --help after it, a known option only prints the help.
test_documented_options_are_accepted() {
  local script option
  local -a options
  new_sandbox
  for script in $SCRIPTS; do
    options=("${(@f)$(section "$script" | options_in)}")
    assert_not_empty "$options" "$script has no options in the README"
    for option in $options; do
      in_sandbox zsh -f "$SB_REPO/src/setup/$script" "$option" --help
      assert_equals "$RC" 0 "$script $option: $OUT_END"
      assert_match "$OUT" "(USAGE|Usage):" "$script $option should have printed the help"
    done
  done
}

test_every_option_is_documented() {
  local script
  new_sandbox
  for script in $SCRIPTS; do
    in_sandbox zsh -f "$SB_REPO/src/setup/$script" --help
    assert_equals "$RC" 0 "$OUT_END"
    # Options that open a line of the help. A mode may be named without the dashes first.
    assert_empty "$(comm -13 <(section "$script" | options_in) \
      <(print -r -- "$OUT" | grep -oE '^ +([a-z]+, |-[a-z], )?--[a-z-]+' | options_in \
        | grep -vx -e --help))" "$script has options that the README does not mention"
  done
}

test_documented_links_and_backup_directory() {
  local source target
  local -i count=0
  new_sandbox
  echo mine >"$SB_HOME/.zshrc"
  in_sandbox zsh -f "$SB_REPO/src/setup/symlinks.sh"
  assert_equals "$RC" 0 "$OUT_END"

  section symlinks.sh | sed -nE 's/^(src\/[^ ]+) → (~[^ ]+)$/\1 \2/p' \
    | while read -r source target; do
      count+=1
      assert_equals "$(readlink "${target/#\~/$SB_HOME}")" "$SB_REPO/$source" "$target"
    done
  assert_greater_than "$count" 5 "the links should be found"

  local -a saved=("$SB_HOME"/.dotfiles*backup*/*/.zshrc(DN))
  assert_equals "${#saved[@]}" 1 "the backup should be found"
  assert_equals "$(grep -oE '~/\.dotfiles[.-]backups?' "$README" | sort -u)" \
    "~/${saved[1]:h:h:t}" "backup directories in the README"
}

test_core_on_macos_is_as_documented() {
  local documented tool
  new_sandbox
  fake brew 'case "$1" in --prefix) echo /opt/homebrew ;; list) exit 1 ;; esac'
  for tool in xcode-select defaults pip3 pyenv go gem npm nvim; do fake "$tool"; done
  run_install_code macos core 'setup_shell() { :; }; create_symlinks() { :; }; main'
  assert_equals "$RC" 0 "$OUT_END"
  documented="$(sed -n 's/^- macOS: \(.*\)/\1/p' "$README" | grep -oE '`[^`]+`' | tr -d '`' | sort)"
  assert_equals "$documented" "$(calls | sed -n 's/^brew install //p' | tr ' ' '\n' | sort)"
  assert_empty "$(calls | grep -E '^(defaults|pip3|pyenv|go|gem|npm|nvim) ')" \
    "core should skip language tools, plugins and macOS settings"
}

test_core_on_linux_is_as_documented() {
  local mode only_full item
  for mode in core full; do
    new_sandbox
    run_install_code pacman $mode install_linux_packages
    assert_equals "$RC" 0 "$OUT_END"
    # Downloads go to a different temporary file each time.
    calls | sed -E 's/ (-o|--output) [^ ]+//' | sort -u >"$TEST_TMP_DIR/linux-$mode"
  done
  only_full="$(comm -13 "$TEST_TMP_DIR/linux-core" "$TEST_TMP_DIR/linux-full")"
  for item in alacritty wezterm rust; do
    assert_contains "$only_full" "$item" "a full install should add $item"
  done
  assert_empty "$(print -r -- "$only_full" | grep -vE 'alacritty|wezterm|rust')" \
    "a full install adds more than the README says"
}

run_test_functions
run_tests
