#!/usr/bin/env zsh
# Unit tests for .github/workflows/release.yml and .github/release/install.sh
#
# Builds the archives of a release from the working tree with the script in the workflow, and
# installs from them in a throwaway home directory. See test/lib/workflow_sandbox.zsh.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$DOTFILES_DIR/test/lib/workflow_sandbox.zsh"

readonly INSTALLER="$DOTFILES_DIR/.github/release/install.sh"
readonly CWD="$BOX/temp/cwd"

# Run an installer from a directory that has nothing to do with it. Sets RC and OUT.
# Usage: install_from <directory of the installer> [VAR=value]...
install_from() {
  mkdir -p "$CWD"
  print notes >"$CWD/my-notes.txt"
  RC=0
  OUT="$(cd "$CWD" && env -i HOME="$BOX/home" PATH="$BOX/bin:$BOX/tools" "${@:2}" \
    bash "$1/install.sh" </dev/null 2>&1)" || RC=$?
}

# Start with a new runner and a small release at a path below its home directory. What it links
# is a file that names the directory.
new_release() {
  new_runner
  RELEASE="$BOX/home/$1"
  mkdir -p "$RELEASE/src/setup"
  cp "$INSTALLER" "$RELEASE/" || return
  print 'print -r -- "${0:A:h:h:h}" >"$HOME/linked"' >"$RELEASE/src/setup/symlinks.sh"
  print secret >"$RELEASE/.hidden"
  real zsh
}

# Run the step that finds the version. Sets RC, OUT and RESULT, the lines that it hands to the next
# steps.
# Usage: determine_version <input of the form> <name of the tag or branch>
determine_version() {
  local output="$BOX/temp/output"
  : >"$output"
  run_step release release "determine version" \
    INPUT="$1" GITHUB_REF_NAME="$2" GITHUB_OUTPUT="$output"
  RESULT="$(<"$output")"
}

test_version_is_the_input_or_the_tag() {
  local version RESULT
  new_runner
  for version in v1.2.3 v1.2.3-rc.1 v2; do
    determine_version "" $version
    assert_equals "$RC" 0 "$OUT"
    assert_equals "${RESULT%%$'\n'*}" "version=$version"
    determine_version $version main
    assert_equals "$RC" 0 "$OUT"
    assert_equals "${RESULT%%$'\n'*}" "version=$version"
  done
}

# GitHub shows the newest release that is no prerelease as the latest one.
test_a_version_with_a_suffix_is_a_prerelease() {
  local version prerelease RESULT
  new_runner
  for version prerelease in \
    v1.2.3 false v2 false v1.2.3-rc.1 true v1.2.3-beta true v1.2.3-alpha.1 true v2-1 true; do
    determine_version $version main
    assert_equals "$RESULT" "version=$version"$'\n'"prerelease=$prerelease"
  done
  assert_equals "$(uses_of release release softprops/action-gh-release | jq -r .prerelease)" \
    '${{ steps.version.outputs.prerelease }}'
}

# Started by hand, there is no tag yet. By default the action tags the newest commit of the default
# branch, which can be another one than that in the archives.
test_the_tag_is_the_commit_in_the_archives() {
  assert_equals "$(uses_of release release softprops/action-gh-release \
    | jq -r .target_commitish)" '${{ github.sha }}'
  assert_equals "$(uses_of release release actions/checkout | jq -r '.ref // "github.sha"')" \
    github.sha
}

# The version becomes part of file names and of the output of the step, which has a line for each
# value.
test_anything_but_a_version_is_refused() {
  local version RESULT
  new_runner
  for version in main 1.2.3 v v1/2 'v1 ' 'v1"; touch pwned; "' 'v1$(touch pwned)' \
    $'v1\nversion=v2'; do
    determine_version "$version" main
    assert_not_equals "$RC" 0 "${(qqqq)version}"
    assert_empty "$RESULT" "${(qqqq)version}"
    assert_contains "$OUT" "::error::" "${(qqqq)version}"
  done
  assert_equals "$(git -C "$WORKSPACE" status --porcelain)" ""
}

# GitHub lists the merged pull requests and links to all changes. A body would be a second list.
test_github_writes_the_notes() {
  assert_equals "$(uses_of release release softprops/action-gh-release \
    | jq -r '"\(.generate_release_notes) \(.body) \(.body_path)"')" "true null null"
}

test_archives_hold_the_whole_repository_and_the_installer() {
  local format archive listing expected
  local -a files
  git -C "$DOTFILES_DIR" rev-parse HEAD >/dev/null 2>&1 || { skip "not a git checkout"; return; }

  new_runner
  files=("${(@0)$(git -C "$DOTFILES_DIR" ls-files -z --cached --others --exclude-standard)}")
  rm -rf "$WORKSPACE"
  mkdir "$WORKSPACE"
  (cd "$DOTFILES_DIR" && print -rN -- ${^files}(N.,@) | tar --null -T - -cf -) \
    | tar -xf - -C "$WORKSPACE"
  git -C "$WORKSPACE" init -q --template=
  commit
  expected="$({ print install.sh; git -C "$WORKSPACE" ls-files; } | LC_ALL=C sort)"

  run_step release release "create release assets" VERSION=v9.9.9
  assert_equals "$RC" 0 "$OUT"
  for format in tar.gz zip; do
    archive="$WORKSPACE/release/dotfiles-v9.9.9.$format"
    # bsdtar reads zip files, GNU tar does not.
    if [[ $format == zip ]]; then
      whence -p unzip >/dev/null || { skip "unzip is not installed"; continue; }
      listing="$(unzip -Z1 "$archive")"
    else
      listing="$(tar -tzf "$archive")"
    fi
    listing="$(sed -e '/\/$/d' -e 's|^dotfiles-v9.9.9/||' <<<"$listing" | LC_ALL=C sort)"
    assert_equals "$(diff <(print -r -- "$expected") <(print -r -- "$listing"))" "" "$format"
  done

  # What an installation from it can do
  tar -xzf "$WORKSPACE/release/dotfiles-v9.9.9.tar.gz" -C "$BOX/temp"
  real zsh
  install_from "$BOX/temp/dotfiles-v9.9.9"
  assert_equals "$RC" 0 "$OUT"
  assert_equals "${${:-$BOX/home/.zshrc}:A}" "$BOX/home/.dotfiles/src/zsh/zshrc"
  assert_file_executable "$BOX/home/.dotfiles/src/scripts/theme"
  assert_contains "$(env -i HOME="$BOX/home" PATH="$BOX/bin:$BOX/tools" \
    zsh "$BOX/home/.dotfiles/src/theme/switch-theme.sh" --list 2>&1)" "tokyonight_storm"
}

test_installs_from_any_directory_and_keeps_what_was_there() {
  local target
  local -a backups
  for target in "$BOX/home/.dotfiles" "$BOX/home/other/place"; do
    new_release download/dotfiles-v1 || return
    mkdir -p "$target"
    print old >"$target/old.txt"
    install_from "$RELEASE" DOTFILES_DIR="$target"
    assert_equals "$RC" 0 "$OUT"
    assert_equals "$(<"$BOX/home/linked")" "$target"
    assert_file_exists "$target/.hidden"
    [[ ! -e "$target/my-notes.txt" ]] || fail "It copied the current directory"
    [[ ! -e "$target/old.txt" ]] || fail "It installed over the old files"
    backups=("$target".backup.*(N))
    assert_equals "${#backups}" 1 "backups"
    assert_equals "$(<"$backups[1]/old.txt")" old
    assert_equals "$(print -l "$target"*(N) | wc -l | tr -d ' ')" 2 "nothing else is left behind"
  done
}

test_installs_in_place() {
  new_release .dotfiles || return
  install_from "$RELEASE"
  assert_equals "$RC" 0 "$OUT"
  assert_equals "$(<"$BOX/home/linked")" "$BOX/home/.dotfiles"
  assert_file_exists "$BOX/home/.dotfiles/.hidden"
  assert_equals "$(print -l "$BOX"/home/.dotfiles*(N))" "$BOX/home/.dotfiles"
}

test_installs_from_inside_the_directory_that_it_replaces() {
  new_release .dotfiles/dotfiles-v1 || return
  install_from "$RELEASE"
  assert_equals "$RC" 0 "$OUT"
  assert_equals "$(<"$BOX/home/linked")" "$BOX/home/.dotfiles"
  assert_file_exists "$BOX/home/.dotfiles/.hidden"
}

test_a_failed_installation_leaves_the_old_files_alone() {
  local reason
  for reason in "an incomplete release" "a failed copy"; do
    new_release download/dotfiles-v1 || return
    mkdir "$BOX/home/.dotfiles"
    print old >"$BOX/home/.dotfiles/old.txt"
    case "$reason" in
      "an incomplete release") rm "$RELEASE/src/setup/symlinks.sh" ;;
      "a failed copy") fake cp 'exit 1' ;;
    esac
    install_from "$RELEASE"
    assert_not_equals "$RC" 0 "$reason"
    assert_equals "$(<"$BOX/home/.dotfiles/old.txt")" old "$reason"
    [[ ! -e "$BOX/home/linked" ]] || fail "$reason: it made the links"
  done
}

test_without_zsh_it_says_what_to_do() {
  new_release download/dotfiles-v1 || return
  rm "$BOX/bin/zsh"
  install_from "$RELEASE"
  assert_not_equals "$RC" 0 "the links are not made"
  assert_contains "$OUT" "zsh $BOX/home/.dotfiles/src/setup/symlinks.sh"
  assert_file_exists "$BOX/home/.dotfiles/src/setup/symlinks.sh"
}

run_test_functions
run_tests
