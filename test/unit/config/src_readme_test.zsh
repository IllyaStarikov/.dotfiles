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
  listed="$(sed -nE 's/^[├└]── ([^ ]+).*/\1/p' "$README" | sort)"
  actual="$(
    cd "$SRC"
    ls -p | grep -vx README.md | sort
  )"
  assert_not_empty "$listed" "the tree should be found"
  assert_empty "$(diff <(print -r -- "$listed") <(print -r -- "$actual"))"
}

# The section "### /name" describes src/name, and its list items start with a file there.
test_directory_sections_name_files_that_exist() {
  local directory name
  local -i count=0
  awk '
    /^## / { directory = "" }
    /^### / { directory = ($2 ~ /^\// ? substr($2, 2) : "") }
    directory != "" && /^- `/ { split($0, part, "`"); print directory, part[2] }
  ' "$README" | while read -r directory name; do
    count+=1
    [[ -e "$SRC/$directory/$name" ]] || fail "src/$directory/$name does not exist"
  done
  assert_greater_than $count 15 "the lists should be found"
}

test_symlink_map_matches_what_the_setup_links() {
  local home="${TEST_TMP_DIR:A}/readme_home"
  mkdir -p "$home"
  local links
  links="$(HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.state" \
    zsh "$SRC/setup/symlinks.sh" --dry-run 2>&1 \
    | awk -v home="$home/" -v repo="$DOTFILES_DIR/" '
        $1 == "From:" { source = substr($0, index($0, $2)); sub(repo, "", source) }
        $1 == "To:" { target = substr($0, index($0, $2)); sub(home, "~/", target)
                      print source, target }')"
  assert_not_empty "$links" "symlinks.sh --dry-run should print the links"

  local source arrow target rest
  local -i count=0
  grep -E '^src/[^ ]+ +→ ' "$README" | while read -r source arrow target rest; do
    count+=1
    # The setup links this one on Linux only.
    [[ "$source" == src/i3_config && "$OSTYPE" != linux* ]] && continue
    # A "*" stands for every file, each linked under its own name.
    [[ "$source" == */\* ]] && source="${source%\*}fixy" target="${target}fixy"
    print -r -- "$links" | grep -qxF "${source%/} ${target%/}" \
      || fail "the setup does not link $source to $target"
  done
  assert_greater_than $count 15 "the map should be found"
}

run_test_functions
run_tests
