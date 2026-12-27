#!/usr/bin/env zsh
# Tests for src/git/gitconfig and src/git/gitmessage: git itself reads them, from a private HOME.

export DOTFILES_DIR="${DOTFILES_DIR:-${0:A:h:h:h:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-${TMPDIR:-/tmp}/git-config-test-$$}"
mkdir -p "$TEST_TMP_DIR"
source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

readonly WORK="$(mktemp -d "${TEST_TMP_DIR:A}/gitconfig.XXXXXX")"
readonly GITCONFIG="$DOTFILES_DIR/src/git/gitconfig"

export HOME="$WORK/home" GIT_CONFIG_NOSYSTEM=1
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
unset GIT_CONFIG_GLOBAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PAGER PAGER GIT_EDITOR
mkdir -p "$HOME"
ln -s "$GITCONFIG" "$HOME/.gitconfig"
ln -s "$DOTFILES_DIR/src/git/gitmessage" "$HOME/.gitmessage"
cd "$WORK"
setopt extended_glob

# Usage: tracked <git config arguments>   Reads the tracked file alone.
tracked() { git config --file "$GITCONFIG" "$@"; }

test_git_can_parse_the_config() {
  local output rc=0
  output="$(tracked --list 2>&1)" || rc=$?
  assert_success $rc "$output"
}

test_settings_have_the_intended_values() {
  assert_equals "$(tracked --type=bool pull.rebase)" true
  assert_equals "$(tracked --type=bool push.autoSetupRemote)" true
  assert_equals "$(tracked merge.conflictstyle)" zdiff3
  assert_equals "$(tracked diff.algorithm)" histogram
  assert_equals "$(tracked init.defaultBranch)" main
  assert_equals "$(tracked gpg.format)" ssh
  assert_equals "$(tracked --type=bool commit.gpgsign)" true
  assert_equals "$(tracked --type=bool transfer.fsckobjects)" true
  assert_equals "$(git config --type=path core.excludesfile)" "$HOME/.gitignore"
  assert_equals "$(git config --type=path gpg.ssh.allowedSignersFile)" \
    "$HOME/.ssh/allowed_signers"
  assert_not_empty "$(tracked user.name)"
  assert_match "$(tracked user.email)" '^[^@ ]+@[^@ ]+$'
}

# git ignores a misspelt key without a word. It does not list the keys of delta, nor all of a
# filter's. A setting for one URL has the name of the setting for every URL.
test_git_knows_every_key() {
  local key pattern
  local -a known keys
  known=(${(fL)"$(git help --config)"})
  keys=(${(fL)"$(tracked --name-only --list)"})
  assert_greater_than $#known 100 "git help --config lists too little"
  known=(${${known:#*'.<url>.*'}//<[^>]##>/*})
  known=("${(M)known[@]:#[a-z]##.*}" 'delta.*' 'filter.*.process' 'filter.*.required')
  for key in ${(u)keys}; do
    [[ "$key" == (credential|http).*.* ]] && key="${key%%.*}.${key##*.}"
    for pattern in $known; do [[ "$key" == ${~pattern} ]] && continue 2; done
    fail "git has no setting $key"
  done
}

test_packing_is_left_to_git() {
  assert_empty "$(tracked pack.packSizeLimit)" "several packs are slower than one"
  assert_empty "$(tracked pack.threads)" "git already uses every core"
}

test_transfers_reject_malformed_objects() {
  local bad repo="$WORK/malformed" zeros="${(l:40::0:)}"
  git init -q "$repo"
  git init -q "$WORK/fetched"
  git init -q --bare "$WORK/pushed.git"
  bad="$(print -rl -- "tree $(git -C "$repo" mktree </dev/null)" 'author nobody' \
    'committer nobody' '' bad | git -C "$repo" hash-object -t commit -w --literally --stdin)"
  assert_match "$bad" '^[0-9a-f]{40}$' "the malformed commit was not made"
  print -r -- "$bad" >"$repo/.git/refs/heads/main"

  assert_contains "$(git -C "$WORK/fetched" fetch "file://$repo" main 2>&1)" "missingEmail"
  assert_contains "$(git -C "$repo" push "file://$WORK/pushed.git" main 2>&1)" "missingEmail"
  assert_empty "$(git -C "$WORK/pushed.git" for-each-ref)" "the malformed commit was accepted"
}

test_the_readme_lists_aliases_as_they_are() {
  local readme="$DOTFILES_DIR/src/git/README.md" line name
  local -a aliases documented
  aliases=(${(f)"$(tracked --name-only --get-regexp '^alias\.')"})
  assert_contains "$(<$readme)" "Minimal Aliases ($#aliases git-native)"
  documented=(${(f)"$(grep -E '^git [a-z]+ +# ' "$readme")"})
  assert_greater_than $#documented 0 "the README shows no alias"
  for line in $documented; do
    name="${${line#git }%% *}"
    assert_equals "${"$(tracked "alias.$name")"//(#s)!git /}" "${line#*\# }" "git $name"
  done
}

test_every_alias_starts_with_a_git_command() {
  local line name first
  local -a commands aliases
  commands=(${(f)"$(git --list-cmds=main)"})
  aliases=(${(f)"$(tracked --get-regexp '^alias\.')"})
  assert_greater_than $#aliases 0 "the config defines no alias"
  for line in $aliases; do
    name="${${line%% *}#alias.}"
    first="${${line#* }#!git }"
    first="${first%% *}"
    (( ${commands[(Ie)$first]} )) || fail "git $name runs '$first', which is not a git command"
  done
}

test_a_missing_local_file_is_not_an_error() {
  local output rc=0
  output="$(git config --global --includes --list 2>&1)" || rc=$?
  assert_success $rc "$output"
}

test_the_local_file_overrides_every_section() {
  local key
  local -A override=(
    user.email work@machine.invalid
    user.signingkey /machine/key.pub
    core.pager cat
    commit.gpgsign false
    gpg.format openpgp
    filter.lfs.required false
  )
  for key in ${(k)override}; do
    git config --file "$HOME/.gitconfig.local" "$key" "$override[$key]"
  done
  for key in ${(k)override}; do
    assert_equals "$(git config "$key")" "$override[$key]" "$key"
  done
  rm "$HOME/.gitconfig.local"
}

# Usage: log_on_a_terminal <PATH>   Runs `git log -1` on a pty, because git starts no pager
# otherwise. Sets SCREEN and RC. An unanswered pager prompt ends as RC=hung.
log_on_a_terminal() {
  local chunk rc_file="$WORK/rc"
  local -F deadline=$(( SECONDS + 10 ))
  rm -f "$rc_file"
  SCREEN="" RC=hung
  zpty -b pager "env PATH=${(q)1} TERM=xterm LESS=FRX git -C ${(q)WORK}/repo log -1 --format=%s;
    print \$? >${(q)rc_file}.new; mv ${(q)rc_file}.new ${(q)rc_file}"
  while (( SECONDS < deadline )); do
    [[ -f "$rc_file" ]] && RC="$(<$rc_file)"
    while zpty -r -t pager chunk 2>/dev/null; do SCREEN+="$chunk"; done
    [[ "$RC" == hung ]] || break
    sleep 0.05
  done
  zpty -d pager
}

test_log_works_with_and_without_delta() {
  zmodload zsh/zpty 2>/dev/null || { skip "zsh has no zpty module"; return; }
  command -v less >/dev/null || { skip "less is not installed"; return; }
  local -F SECONDS
  local SCREEN RC tool bin="$WORK/bin"
  mkdir -p "$bin"
  for tool in git less sh; do ln -s "$(whence -p $tool)" "$bin/$tool"; done
  git init -q "$WORK/repo"
  git -C "$WORK/repo" -c commit.gpgsign=false commit -q --allow-empty -m "the subject"

  log_on_a_terminal "$bin"
  assert_equals "$RC" 0 "without delta: $SCREEN"
  assert_contains "$SCREEN" "the subject"

  print -rl -- '#!/bin/sh' 'while read -r line; do echo "delta got: $line"; done' >"$bin/delta"
  chmod +x "$bin/delta"
  log_on_a_terminal "$bin"
  assert_equals "$RC" 0 "with delta: $SCREEN"
  assert_contains "$SCREEN" "delta got: the subject"
}

test_patch_mode_works_with_and_without_delta() {
  local output tool with_delta rc bin="$WORK/patch-bin" repo="$WORK/patch"
  mkdir -p "$bin"
  for tool in git sh cat; do ln -s "$(whence -p $tool)" "$bin/$tool"; done
  git init -q "$repo"
  print before >"$repo/file"
  git -C "$repo" add file
  git -C "$repo" -c commit.gpgsign=false commit -q -m start
  print after >"$repo/file"

  for with_delta in no yes; do
    if [[ $with_delta == yes ]]; then
      print -rl -- '#!/bin/sh' '[ "$*" = --color-only ] || exit 1' \
        'while IFS= read -r line; do echo "$line~"; done' >"$bin/delta"
      chmod +x "$bin/delta"
    fi
    rc=0
    output="$(print n | PATH="$bin" git -C "$repo" -c color.ui=always add -p 2>&1)" || rc=$?
    assert_success $rc "delta installed: $with_delta: $output"
    assert_contains "$output" after
    assert_not_contains "$output" "mismatched output"
    [[ $with_delta == no ]] || assert_match "$output" 'after[^~]*~' "delta did not filter the hunk"
  done
}

# The stub above accepts anything; this is delta itself, with the options the config sets for it.
test_patch_mode_accepts_the_output_of_delta() {
  command -v delta >/dev/null || { skip "delta is not installed"; return; }
  local plain filtered repo="$WORK/patch-delta"
  git init -q "$repo"
  print -rl -- one two three >"$repo/file"
  git -C "$repo" add file
  git -C "$repo" -c commit.gpgsign=false commit -q -m start
  print -rl -- one "${(l:300::x:)}" three four >"$repo/file"
  plain="$(print n | git -C "$repo" -c color.ui=always -c interactive.diffFilter=cat add -p 2>&1)"
  filtered="$(print n | git -C "$repo" -c color.ui=always add -p 2>&1)"
  assert_contains "$filtered" "Stage this hunk"
  assert_not_contains "$filtered" "mismatched output"
  [[ "$filtered" != "$plain" ]] || fail "delta did not filter the hunk"
}

# The cursor starts on the first line, so that line has to be free for the subject.
test_the_editor_opens_on_an_empty_subject_line() {
  local -a buffer
  git init -q "$WORK/buffer"
  buffer=("${(@f)$(GIT_EDITOR=cat git -C "$WORK/buffer" -c commit.gpgsign=false \
    commit --allow-empty 2>/dev/null)}")
  assert_greater_than $#buffer 10 "the editor did not get the template"
  assert_empty "$buffer[1]"
  assert_match "$buffer[2]" '^#'
  assert_empty "$buffer[${buffer[(i)\# Please enter*]}-1]" \
    "the template runs into git's own instructions"
}

test_the_commit_template_is_guidance_only() {
  local -a lines
  lines=(${(f)"$(<$DOTFILES_DIR/src/git/gitmessage)"})
  assert_greater_than $#lines 0 "the template is empty"
  assert_empty "${(F)lines:#\#*}" "these lines would end up in every commit message"
}

test_an_unedited_template_commits_nothing() {
  local rc=0
  git init -q "$WORK/template"
  GIT_EDITOR=true git -C "$WORK/template" -c commit.gpgsign=false \
    commit -q --allow-empty >/dev/null 2>&1 || rc=$?
  assert_failure $rc
  git -C "$WORK/template" rev-parse -q --verify HEAD >/dev/null && fail "a commit was made"
  return 0
}

run_test_functions
cd /
rm -rf "$WORK"
run_tests
exit $?
