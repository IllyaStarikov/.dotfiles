#!/usr/bin/env zsh
# Unit tests for .gitattributes
#
# Commits files with Windows line endings under the names that this repo uses, and checks them out
# again on a system that asks for Windows line endings.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

git -C "$DOTFILES_DIR" rev-parse HEAD >/dev/null 2>&1 || skip_file "not a git checkout"

readonly REPO="$TEST_TMP_DIR/repo"

# The tracked files, one per line: line endings in the index, in the working tree, attributes, name
readonly TRACKED="$(git -C "$DOTFILES_DIR" ls-files --eol)"

# Start with a repository that has the attributes, and files with Windows line endings.
# Usage: new_repo <name>...
new_repo() {
  local name
  rm -rf "$REPO"
  git init -q --template= "$REPO"
  cp "$DOTFILES_DIR/.gitattributes" "$REPO/"
  for name; do
    printf 'one\r\ntwo\r\n' >"$REPO/$name"
  done
  git -C "$REPO" add -A 2>/dev/null # warns about every file that it changes
}

test_text_has_unix_line_endings_whatever_its_name() {
  local wrong
  local -aU names
  # One file for each extension, and each name without one. Git calls binary files "-text".
  names=("${(@f)$(sed -nE -e '/^i\/(-text|none| )/d' -e 's/.*'$'\t''//' -e 's|.*/||' \
    -e 's/.+\././' -e p <<<"$TRACKED")}")
  names=("${(@)names/#./sample.}")
  assert_greater_than "${#names}" 40 "kinds of text files" || return

  new_repo "${names[@]}"
  wrong="$(git -C "$REPO" ls-files --eol | grep -v '^i/lf ')"
  assert_empty "$wrong" "Committed with Windows line endings"

  rm "$REPO"/*(D.)
  git -C "$REPO" -c core.autocrlf=true -c core.eol=crlf checkout -q -- .
  wrong="$(git -C "$REPO" ls-files --eol | grep -v ' w/lf ')"
  assert_empty "$wrong" "Checked out with Windows line endings"
}

test_binary_files_are_left_alone() {
  local name
  local -aU extensions
  extensions=(${(f)"$(sed -nE 's/^i\/-text .*(\.[A-Za-z0-9]+)$/\1/p' <<<"$TRACKED")"})
  assert_greater_than "${#extensions}" 2 "kinds of binary files" || return

  # Without a null character in it, Git would take the content for text.
  new_repo sample$^extensions
  for name in sample$^extensions; do
    assert_equals "$(git -C "$REPO" cat-file blob ":$name" | od -An -c)" \
      "$(od -An -c <"$REPO/$name")" "$name"
  done
}

test_no_tracked_file_has_windows_line_endings() {
  assert_empty "$(grep -E '^i/(crlf|mixed)' <<<"$TRACKED")"
}

run_test_functions
run_tests
