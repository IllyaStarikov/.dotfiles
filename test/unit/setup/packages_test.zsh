#!/usr/bin/env zsh
# The package lists in config/packages.json: their shape, and that they fit fixy, the gitconfig
# and the shell. install_packages_test.zsh and install_linux_test.zsh cover their installation.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

PACKAGES="$DOTFILES_DIR/config/packages.json"
command -v jq >/dev/null || skip_file "jq is not installed"

# Commands that do little or nothing until a shell has loaded the code they print
readonly SHELL_TOOLS=(atuin direnv fnm mcfly mise pyenv rbenv starship thefuck zoxide)

# Formatters that are npm packages
readonly NPM_FORMATTERS=(eslint prettier)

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

# None of the Linux lists has them, and npm is the list that every system installs.
test_formatters_from_npm_are_installed_on_every_system() {
  local -a used listed expected missing
  used=("${(@f)$(jq -r '.extensions[].formatters[]' "$DOTFILES_DIR/config/fixy.json")}")
  listed=("${(@f)$(jq -r '.npm[]' "$PACKAGES")}")
  expected=(${NPM_FORMATTERS:*used})
  assert_not_empty "$expected"
  missing=(${expected:|listed})
  assert_empty "$missing" "used by fixy, but not in the npm list"
}

# The tracked gitconfig signs every commit with ssh-keygen and shows long output with less. Arch
# installs git without either, on the other systems git brings them.
test_arch_gets_the_programs_that_the_gitconfig_uses() {
  local gitconfig="$DOTFILES_DIR/src/git/gitconfig" missing
  local -a needed=() listed=("${(@f)$(jq -r '.pacman[]' "$PACKAGES")}")
  [[ "$(git config -f "$gitconfig" gpg.format)" != ssh ]] || needed+=(openssh)
  [[ "$(git config -f "$gitconfig" core.pager)" != *less* ]] || needed+=(less)
  assert_not_empty "$needed"
  missing=(${needed:|listed})
  assert_empty "$missing" "used by git, but not in the pacman list"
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
