#!/usr/bin/env zsh
# Everyday git work with the tracked configuration linked into a private HOME, as symlinks.sh
# links it: branch, commit through an alias, push to a new remote, pull, resolve a conflict.

export DOTFILES_DIR="${DOTFILES_DIR:-${0:A:h:h:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-${TMPDIR:-/tmp}/git-functional-test-$$}"
mkdir -p "$TEST_TMP_DIR"
source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

readonly WORK="$(mktemp -d "${TEST_TMP_DIR:A}/git.XXXXXX")"
cd "${WORK:?}" || exit 1 # never the repository that the test is started from
export HOME="$WORK/home" GIT_CONFIG_NOSYSTEM=1 GIT_EDITOR=true
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
unset GIT_CONFIG_GLOBAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
mkdir -p "$HOME"
for name in gitconfig gitignore gitmessage; do
  ln -s "$DOTFILES_DIR/src/git/$name" "$HOME/.$name"
done
# This HOME has no SSH key.
git config --file "$HOME/.gitconfig.local" commit.gpgsign false

# Usage: ok <command>...   Fails with the command's output when it does not succeed.
ok() {
  local output rc=0
  output="$("$@" 2>&1 </dev/null)" || rc=$?
  assert_success $rc "$*: $output"
}

# Usage: fresh_clone || return   Sets REPO, a new repository with one commit and the empty bare
# REMOTE as its origin, and enters it. Stop when it fails: the git commands that follow would
# commit to the repository around the current directory, and push it.
fresh_clone() {
  local root
  root="$(mktemp -d "$WORK/case.XXXXXX")" || return
  REMOTE="$root/remote.git" REPO="$root/repo"
  ok git init -q --bare "$REMOTE" && ok git init -q "$REPO" && cd "$REPO" || return
  ok git remote add origin "$REMOTE"
  print base >file
  ok git aa
  ok git cm start
}

test_first_push_needs_no_upstream_option() {
  local REPO REMOTE
  fresh_clone || return
  ok git p
  assert_equals "$(git rev-parse --abbrev-ref '@{upstream}')" origin/main
}

test_pull_keeps_history_linear() {
  local REPO REMOTE
  fresh_clone || return
  ok git p
  ok git clone -q "$REMOTE" "$REPO-other"
  print theirs >"$REPO-other/theirs"
  ok git -C "$REPO-other" aa
  ok git -C "$REPO-other" cm theirs
  ok git -C "$REPO-other" p
  print ours >ours
  ok git aa
  ok git cm ours
  ok git pl
  assert_equals "$(git log --format=%s)" $'ours\ntheirs\nstart'
}

test_conflicts_show_the_common_ancestor() {
  local REPO REMOTE
  fresh_clone || return
  ok git co -b side
  print side >file
  ok git cm side -a
  ok git main
  print main >file
  ok git cm main -a
  git merge side >/dev/null 2>&1 && fail "the branches should conflict"
  assert_match "$(<file)" $'\\|{7}[^\n]*\nbase\n======='
}

test_undo_and_amend_keep_the_work() {
  local REPO REMOTE
  fresh_clone || return
  print more >more
  ok git aa
  ok git cm more
  ok git undo
  assert_equals "$(git log --format=%s)" start
  assert_equals "$(git s | tail -1)" "A  more"
  assert_match "$(git l)" '^\* [0-9a-f]+ \(HEAD -> main\) start$'
  ok git amend
  assert_equals "$(git ls-files)" $'file\nmore'
}

test_wip_commits_everything_but_machine_noise() {
  local REPO REMOTE
  fresh_clone || return
  mkdir lib
  touch lib/code .DS_Store
  ok git wip
  assert_equals "$(git show --format=%s --name-only | xargs)" "WIP lib/code"
}

run_test_functions
cd /
rm -rf "$WORK"
run_tests
exit $?
