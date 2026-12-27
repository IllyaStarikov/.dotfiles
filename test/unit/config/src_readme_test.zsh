#!/usr/bin/env zsh
# Unit tests for src/README.md: the files, scripts and links that it lists are the ones that
# the repository has and that symlinks.sh makes.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

SRC="$DOTFILES_DIR/src"
README="$SRC/README.md"

test_directory_tree_lists_what_is_in_src() {
  local listed actual
  # Not a bracket expression: that matches single bytes in the C locale.
  listed="$(sed -nE 's/^(├|└)── ([^ ]+).*/\2/p' "$README" | sort)"
  actual="$(
    cd "$SRC"
    ls -p | grep -vx README.md | sort
  )"
  assert_not_empty "$listed" "the tree should be found"
  assert_empty "$(diff <(print -r -- "$listed") <(print -r -- "$actual"))"
}

# The section "### /name" describes src/name. Its list items start with files there, and a
# description may name more of them.
test_directory_sections_name_files_that_exist() {
  local directory name
  local -i count=0
  awk '
    /^## / { directory = "" }
    /^### / { directory = ($2 ~ /^\// ? substr($2, 2) : "") }
    directory != "" && /^- `/ {
      parts = split($0, part, "`")
      for (i = 2; i <= parts; i += 2) print directory, part[i]
    }
  ' "$README" | while read -r directory name; do
    count+=1
    [[ -e "$SRC/$directory/$name" ]] || fail "src/$directory/$name does not exist"
  done
  assert_greater_than $count 15 "the lists should be found"
}

test_language_list_names_every_config() {
  local listed actual
  listed="$(awk -F '`' '
    /^#/ { found = 0 }
    /^\*\*language\/\*\*/ { found = 1 }
    found && /^- `/ { print $2 }
  ' "$README" | sort)"
  actual="$(
    cd "$SRC/language"
    print -rl -- *(.D) | grep -vxE 'README\.md|\.DS_Store' | sort
  )"
  assert_not_empty "$listed" "the list should be found"
  assert_empty "$(diff <(print -r -- "$listed") <(print -r -- "$actual"))"
}

test_symlink_map_matches_what_the_setup_links() {
  local home="${TEST_TMP_DIR:A}/readme_home"
  mkdir -p "$home"
  local links listed
  # The map has one line for all scripts, each of which is linked under its own name.
  links="$(HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.state" \
    zsh "$SRC/setup/symlinks.sh" --dry-run 2>&1 \
    | awk -v home="$home/" -v repo="$DOTFILES_DIR/" '
        $1 == "From:" { source = substr($0, index($0, $2)); sub(repo, "", source) }
        $1 == "To:" {
          target = substr($0, index($0, $2)); sub(home, "~/", target)
          name = source
          if (sub(/^src\/scripts\//, "", name) && target == "~/.local/bin/" name) {
            source = "src/scripts/*"; target = "~/.local/bin/*"
          }
          print source, target
        }' | sort -u)"
  assert_not_empty "$links" "symlinks.sh --dry-run should print the links"

  listed="$(awk -v ostype="$OSTYPE" '
    !/^src\/[^ ]+ +→ / { next }
    /\(Linux only\)$/ && ostype !~ /^linux/ { next }
    { sub(/\/$/, "", $1); sub(/\/$/, "", $3) }
    $1 ~ /\/\*$/ { $3 = $3 "/*" }
    { print $1, $3 }
  ' "$README" | sort)"
  assert_not_empty "$listed" "the map should be found"
  assert_empty "$(diff <(print -r -- "$listed") <(print -r -- "$links"))"
}

run_test_functions
run_tests
