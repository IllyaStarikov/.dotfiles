#!/usr/bin/env zsh
# Test: README.md at the top of the repository names files, options and requirements that exist.
# The commands run in a sandbox, see test/lib/install_sandbox.zsh.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
source "$TEST_DIR/lib/install_sandbox.zsh"

readonly README="$DOTFILES_DIR/README.md"

# Print a "##" section of the page.
section() {
  awk -v heading="## $1" '/^## / { on = ($0 == heading) } on' "$README"
}

# Print the shell code in standard input.
shell_code() {
  awk '/^```/ { code = /^```bash$/; next } code'
}

# Print the long options in the input, each one once.
options_in() {
  grep -oE -- '--[a-z][a-z-]*' | sort -u
}

test_links_and_pictures_exist() {
  local target
  local -i count=0
  grep -oE '\]\([^)]+\)' "$README" | sed -E 's/^..//; s/\)$//; s/#.*//' \
    | while IFS= read -r target; do
      [[ -z "$target" || "$target" == (http|https):* ]] && continue
      count+=1
      [[ -e "$DOTFILES_DIR/$target" ]] || fail "README.md points to $target"
    done
  assert_greater_than $count 10 "the page should have links"
}

# With --help after them, known options only print the help.
test_setup_scripts_accept_the_options() {
  local line script
  local -i count=0
  local -a shell
  new_sandbox
  grep -oE 'src/setup/[a-z]+\.sh( --[a-z-]+)*' "$README" | sort -u \
    | while IFS= read -r line; do
      count+=1
      script="${line%% *}"
      assert_file_executable "$DOTFILES_DIR/$script"
      shell=(zsh -f)
      [[ "$script" == */bootstrap.sh ]] && shell=(sh)
      in_sandbox "${shell[@]}" "$SB_REPO/$script" ${=line#$script} --help
      assert_equals "$RC" 0 "$line: $OUT_END"
      assert_match "$OUT" "(USAGE|Usage):" "$line should have printed the help"
    done
  assert_greater_than $count 6 "the page should name the setup scripts"
}

test_every_uninstall_option_is_listed() {
  new_sandbox
  in_sandbox zsh -f "$SB_REPO/src/setup/uninstall.sh" --help
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "--full"
  assert_empty "$(comm -13 <(section "Uninstall / Reset" | options_in) \
    <(print -r -- "$OUT" | options_in | grep -vx -e --help))" "options that are not listed"
}

# A new Linux system has neither zsh nor jq, and install.sh needs both.
test_linux_command_starts_without_zsh() {
  local code
  code="$(section Install | shell_code | grep 'bootstrap\.sh')"
  assert_contains "$code" "git clone" "the command should be found" || return
  new_sandbox zsh jq
  fake id 'echo 1000'
  fake apt-get
  # "Installing" the packages is what makes zsh available.
  fake zsh
  mv "$SANDBOX/bin/zsh" "$SANDBOX/zsh"
  fake sudo "case \"\$*\" in *zsh*) mv '$SANDBOX/zsh' '$SANDBOX/bin/zsh' ;; esac"
  in_sandbox sh -c "$code"
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(calls | tail -1)" "zsh $SB_REPO/src/setup/install.sh"
}

test_oldest_neovim_is_that_of_the_installer() {
  local oldest
  oldest="$(section Requirements | sed -nE 's/.*Neovim ([0-9]+\.[0-9]+)\+.*/\1/p')"
  assert_not_empty "$oldest" "the page should name the oldest Neovim" || return
  new_sandbox
  fake nvim 'echo "NVIM v0.9.5"'
  run_install_code apt core ensure_linux_neovim
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "this config needs $oldest or newer"
}

# The oldest git is the first one with the conflict style that the page names. With older
# versions, commands that can merge, such as checkout, stop with an error.
test_reason_for_the_oldest_git_is_in_the_config() {
  local style
  style="$(section Requirements \
    | sed -nE 's/^- `git` [0-9.]+\+.*`([a-z0-9]+)` conflict style.*/\1/p')"
  assert_not_empty "$style" "the page should say what needs that git" || return
  assert_equals "$(git config -f "$DOTFILES_DIR/src/git/gitconfig" merge.conflictstyle)" "$style"
}

test_linux_versions_are_those_of_the_test_containers() {
  local listed tested
  listed="$(section Requirements | awk -F ' *[|] *' '
    !/^[|]/ || ++row < 3 || $2 == "macOS" { next }
    { print tolower($2), tolower($3) }' | sort)"
  tested="$(sed -nE 's/^FROM ([a-z]+):([^ ]+).*/\1 \2/p' "$DOTFILES_DIR"/test/e2e/Dockerfile.* \
    | sed 's/^archlinux latest$/arch rolling/' | sort)"
  assert_not_empty "$tested" "the containers should be found"
  assert_equals "$listed" "$tested"
}

run_test_functions
run_tests
