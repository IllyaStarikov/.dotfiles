#!/usr/bin/env zsh
# Smoke Tests - Basic Operations
# Verify basic operations work as expected. Without -e, so that the checks
# after one that failed still run.
set -uo pipefail

source "$(dirname "$0")/../lib/test_helpers.zsh"

readonly DEBUG="${DEBUG:-0}"
readonly TEST_WORKSPACE="${TEST_TMP_DIR}/smoke_workspace"

# Create test workspace
mkdir -p "$TEST_WORKSPACE"
cd "$TEST_WORKSPACE"

echo -e "${BLUE}=== Smoke Tests - Basic Operations ===${NC}"

test_case "Can create and edit files with Neovim"
test_file="$TEST_WORKSPACE/test_edit.txt"
echo "Initial content" >"$test_file"

# Without its plugins Neovim downloads them. CI=true keeps it from adding a missing one, and
# nvim_offline.lua from writing into the installed ones.
if ! nvim_plugins_synced; then
  skip "the Neovim plugins are not installed"
else
  output=$(CI=true timeout 20 nvim --headless -i NONE \
    --cmd "lua dofile(vim.env.TEST_DIR .. '/lib/nvim_offline.lua').setup()" "$test_file" \
    -c "normal! Goadded line" -c "wq!" 2>&1 </dev/null)
  if [[ "$(<"$test_file")" == "Initial content"$'\n'"added line" ]]; then
    pass
  else
    fail "Neovim did not add a line to the file: $output"
  fi
fi

test_case "Shell aliases are defined"
# Without a terminal, zshrc can stop before it gets to the aliases.
output=$(zsh -fc "source '$DOTFILES_DIR/src/zsh/aliases.zsh'; alias")
missing_aliases=()
for name in gs ga update; do
  [[ $'\n'"$output" == *$'\n'"$name="* ]] || missing_aliases+=("$name")
done

if [[ ${#missing_aliases[@]} -eq 0 ]]; then
  pass
else
  fail "Missing aliases: ${missing_aliases[*]}"
fi

test_case "Can execute custom scripts"
# Listing the themes changes nothing
if output=$("$DOTFILES_DIR/src/scripts/theme" --list 2>&1) && [[ "$output" == *tokyonight* ]]; then
  pass
else
  fail "theme --list does not list the themes: ${output[1,300]}"
fi

test_case "File permissions are correct"
# The last digit is what every user of the machine may do with the file: nothing or read it.
# GNU stat goes first: its -f prints something else before it fails, BSD stat rejects -c.
gitconfig="$DOTFILES_DIR/src/git/gitconfig"
perms=$(stat -c %a "$gitconfig" 2>/dev/null || stat -f %OLp "$gitconfig" 2>&1)
if [[ "$perms" =~ '^[0-7]{2,3}[04]$' ]]; then
  pass
else
  fail "Unexpected permissions of $gitconfig: $perms"
fi

# Clean up
cd "$TEST_TMP_DIR"
rm -rf "$TEST_WORKSPACE"

run_tests
