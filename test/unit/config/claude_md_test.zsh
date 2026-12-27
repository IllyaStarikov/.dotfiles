#!/usr/bin/env zsh
# Test: CLAUDE.md names files, directories and commands that exist, and its numbers are true.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

readonly PAGE="$DOTFILES_DIR/CLAUDE.md"

# Paths with a placeholder or a pattern are left out.
test_paths_exist() {
  local name
  local -i count=0
  grep -oE '`/?(config|src|styleguide|test)/[^` *<>{}$]+`' "$PAGE" | tr -d '`' | sort -u \
    | while IFS= read -r name; do
      # A clone without its submodule has an empty styleguide directory.
      [[ "$name" == styleguide/* && ! -e "$DOTFILES_DIR/styleguide/README.md" ]] && continue
      count+=1
      [[ -e "$DOTFILES_DIR/${name#/}" ]] || fail "$name does not exist"
    done
  assert_greater_than $count 10 "the page should name files"
}

test_neovim_directories_exist() {
  local name
  local -a names
  names=(${(f)"$(awk '/^src\/neovim\/$/ { on = 1 } /^```$/ { on = 0 } on' "$PAGE" \
    | grep -oE '[a-z_]+/ ' | tr -d ' ')"})
  assert_greater_than $#names 3 "the tree should be found"
  for name in $names; do
    assert_directory_exists "$DOTFILES_DIR/src/neovim/$name"
  done
}

test_cortex_commands_exist() {
  local cortex="$DOTFILES_DIR/src/scripts/cortex" name
  local -x DOTFILES="$DOTFILES_DIR" # where the command looks for its package
  "$cortex" --help >/dev/null 2>&1 || { skip "cortex does not run here"; return 77 }
  local -a names=(${(f)"$(grep -oE '^cortex [a-z]+' "$PAGE" | cut -d ' ' -f 2 | sort -u)"})
  assert_greater_than $#names 1 "the page should name commands"
  for name in $names; do
    "$cortex" "$name" --help >/dev/null 2>&1 || fail "cortex $name does not exist"
  done
}

test_number_of_neovim_plugins_is_true() {
  assert_equals "$(grep -oE '[0-9]+ Neovim plugins' "$PAGE")" \
    "$(jq length "$DOTFILES_DIR/src/neovim/lazy-lock.json") Neovim plugins"
}

# Starts the real zshrc with a zinit that only prints what it is asked to load.
test_number_of_zsh_plugins_is_true() {
  new_sandbox claude_md
  local zinit="$SANDBOX/.local/share/zinit" name
  local -aU plugins=()
  mkdir -p "$zinit/zinit.git" "$zinit/plugins/zsh-users---zsh-completions"
  cat >"$zinit/zinit.git/zinit.zsh" <<'ZSH'
zinit() { [[ "$1" == ice ]] || print -rl -- "${(@)${(@M)@:#[a-zA-Z0-9]*/*}/#/PLUGIN }" }
zicdreplay() { : }
ZSH
  for name in ${(M)${(f)"$(sandbox_zsh -ic exit)"}:#PLUGIN *}; do plugins+=("${name#PLUGIN }"); done
  assert_equals "$(grep -oE '[0-9]+ Zsh plugins' "$PAGE")" "$#plugins Zsh plugins" "$plugins"
}

run_test_functions
run_tests
