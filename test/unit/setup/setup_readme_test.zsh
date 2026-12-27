#!/usr/bin/env zsh
# src/setup/README.md describes the setup scripts as they are. The scripts run in a sandbox,
# see test/lib/install_sandbox.zsh.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/install_sandbox.zsh"

README="$DOTFILES_DIR/src/setup/README.md"
SCRIPTS=(install.sh update.sh symlinks.sh uninstall.sh)

# Print the README's section about a script.
section() {
  awk -v heading="### $1" '/^##/ { on = ($0 == heading) } on' "$README"
}

# Print a "##" section of the README on one line, so that a phrase in it can be found where
# the text wraps.
prose_of() {
  awk -v heading="## $1" '/^## / { on = ($0 == heading) } on' "$README" | tr '\n' ' '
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

test_log_directory_and_its_limit_are_as_documented() {
  local text dir limit
  text="$(section install.sh | tr '\n' ' ')"
  dir="$(print -r -- "$text" | sed -nE 's/.* a log to `~\/([^`]+)\/`.*/\1/p')"
  limit="$(print -r -- "$text" | sed -nE 's/.* keeps the last ([0-9]+).*/\1/p')"
  assert_not_empty "$dir" "the README should name the directory of the logs" || return
  assert_not_empty "$limit" "the README should say how many logs are kept" || return

  new_sandbox
  mkdir -p "$SB_HOME/$dir"
  touch "$SB_HOME/$dir"/setup-20200101_0000{10..40}.log
  # With a system named: run_install would take that of the machine, and on Linux install.sh stops
  # because the sandbox has no package manager.
  run_install_on apt --symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "Log file: $SB_HOME/$dir/setup-"
  local -a logs=("$SB_HOME/$dir"/*(DN))
  assert_equals "${#logs[@]}" "$limit" "logs that are kept"

  # The README says that the uninstaller knows the logs.
  in_sandbox zsh -f "$SB_REPO/src/setup/uninstall.sh" --purge
  assert_equals "$RC" 0 "$OUT_END"
  [[ ! -e "$SB_HOME/$dir" ]] || fail "uninstall.sh --purge left the logs"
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

test_docker_prune_age_is_as_documented() {
  local tool days
  new_sandbox
  for tool in docker df du; do fake "$tool"; done
  in_sandbox zsh -f "$SB_REPO/src/setup/update.sh" --skip-system --skip-packages \
    --skip-languages --skip-tools --docker-prune
  assert_equals "$RC" 0 "$OUT_END"
  days="$(section update.sh | sed -nE 's/.*over ([0-9]+) days.*/\1/p')"
  assert_contains "$(calls)" "docker image prune -a --filter until=$(( days * 24 ))h"
}

test_work_machine_time_limits_are_as_documented() {
  local text check_machine tool limit
  text="$(prose_of 'Work Machine Detection')"
  new_sandbox
  use_short_package_lists
  check_machine="$SB_REPO/.dotfiles.private/bin/check-machine"
  mkdir -p "${check_machine:h}"
  print -r -- $'#!/bin/sh\necho work' >"$check_machine"
  chmod +x "$check_machine"
  fake_brew
  for tool in xcode-select starship; do fake "$tool"; done
  fake timeout 'shift; exec "$@"'
  run_install_code macos full 'setup_homebrew; install_macos_packages'
  assert_equals "$RC" 0 "$OUT_END"

  limit="$(print -r -- "$text" | sed -nE 's/.* ([0-9]+) seconds .*/\1/p')"
  assert_contains "$(calls)" "timeout $limit brew update"$'\n' "the limit for an update"
  limit="$(print -r -- "$text" | sed -nE 's/.* ([0-9]+) minutes .*/\1/p')"
  # The core packages of the short lists, and no others.
  assert_equals "$(calls | grep '^timeout .* install ')" \
    "$(printf "timeout $(( limit * 60 )) brew install %s\n" git coreutils)" \
    "the limit for each core package"
}

test_python_on_a_work_mac_is_as_documented() {
  local pypy python link
  prose_of 'Work Machine Detection' \
    | sed -nE 's/.* installs PyPy as `([^`]+)`.* leaves `([^`]+)` alone.*/\1 \2/p' \
    | read -r pypy python
  assert_not_empty "$python" "the README should say what happens to Python" || return
  new_sandbox
  fake "$python"
  fake brew "case \"\$*\" in
    --prefix) echo /opt/homebrew ;;
    'install $pypy') ln -s true '$SANDBOX/bin/$pypy' ;;
  esac"
  fake true
  mkdir -p "$SB_HOME/.local/bin"
  run_install_code macos full 'IS_WORK_MACHINE=true; setup_python'
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "PyPy3 is installed as $pypy"
  link="$SB_HOME/.local/bin/$python"
  [[ ! -e "$link" && ! -L "$link" ]] || fail "$python was replaced by PyPy"
}

test_oldest_neovim_on_linux_is_as_documented() {
  local oldest
  oldest="$(prose_of 'Packages Installed' \
    | sed -nE 's/.*Neovim is older than ([0-9.]+[0-9]).*/\1/p')"
  new_sandbox
  fake nvim 'echo "NVIM v0.9.5"'
  run_install_code apt core ensure_linux_neovim
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "this config needs $oldest or newer"
}

run_test_functions
run_tests
