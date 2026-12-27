#!/usr/bin/env zsh
# The package lists in config/packages.json: their shape, and that the shell uses the tools that
# need its help. install_packages_test.zsh and install_linux_test.zsh cover their installation.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"

source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

PACKAGES="$DOTFILES_DIR/config/packages.json"
command -v jq >/dev/null || skip_file "jq is not installed"

# Commands that do little or nothing until a shell has loaded the code they print
readonly SHELL_TOOLS=(atuin direnv fnm mcfly mise pyenv rbenv starship thefuck zoxide)

test_lists_hold_unique_names() {
  local problems
  problems="$(jq -r 'paths(type == "array") as $list | getpath($list)
    | if length == 0 then "is empty"
      elif any(type != "string" or . == "") then "has an entry that is not a name"
      elif (unique | length) != length then "names a package twice"
      else empty end
    | ($list | join(".")) + " " + .' "$PACKAGES")"
  assert_equals "$?" 0 "packages.json cannot be read"
  assert_empty "$problems"
  assert_greater_than "$(jq '[paths(type == "array")] | length' "$PACKAGES")" 10
}

# A list has one entry for each group of Homebrew packages. A name in two of them is
# asked for twice.
test_homebrew_groups_do_not_overlap() {
  assert_empty "$(jq -r '.brew | add | group_by(.)[] | select(length > 1)[0]' "$PACKAGES")"
}

test_the_shell_loads_the_tools_that_need_it() {
  local tool
  local -a installed=("${(@f)$(jq -r '.brew[][]' "$PACKAGES")}") expected
  expected=(${SHELL_TOOLS:*installed})
  assert_not_empty "$expected"
  new_sandbox shell_tools
  for tool in "${expected[@]}"; do make_stub "$STUBS/$tool" ''; done
  sandbox_zsh -ic 'exit 0' >/dev/null
  for tool in "${expected[@]}"; do
    grep -q "^$tool " "$SANDBOX/log" || fail "$tool is installed, but the shell never starts it"
  done
}

run_test_functions
run_tests
