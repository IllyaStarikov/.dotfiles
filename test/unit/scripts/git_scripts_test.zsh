#!/usr/bin/env zsh
# Tests for the scripts in src/git: the hook installer, the secret scan and the signing setup.
# They run from a copy of the repo, in throwaway repositories and a private HOME.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
zmodload -F zsh/files b:ln b:mkdir # as commands, these would be hundreds of processes

readonly WORK="$(mktemp -d "${TEST_TMP_DIR:A}/gitscripts.XXXXXX")"
# Assembled here, because the repo's own secret scan would stop on the whole string.
readonly FAKE_SECRET="ghp_""aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY1zC3"

# TEST_TMP_DIR may lie in a checkout, which must not get the hooks and commits of the tests.
export GIT_CEILING_DIRECTORIES="$WORK"
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Tester GIT_AUTHOR_EMAIL=tester@example.invalid
export GIT_COMMITTER_NAME=Tester GIT_COMMITTER_EMAIL=tester@example.invalid
unset GIT_CONFIG_GLOBAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE SSH_AUTH_SOCK DOTFILES
unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML

typeset ROOT CHECKOUT OUT
typeset -i RC CASES=0

# The files of every checkout below. They are copied once and hard-linked from here, because
# macOS checks a script before its first run, which takes about a second on a busy machine: a
# link is the file that was checked, a copy is a new one. A test may replace or remove such a
# file, but not write into it, because the other tests share it.
readonly TEMPLATE="$WORK/template"
mkdir -p "$TEMPLATE/src/scripts"
cp -R "$DOTFILES_DIR/src/git" "$DOTFILES_DIR/src/lib" "$TEMPLATE/src/"
cp "$DOTFILES_DIR/src/scripts/common.sh" "$TEMPLATE/src/scripts/"

# git signs with ssh-keygen. Arch, for one, installs git without it. setup-git-signing only looks
# whether it is there, so its tests can do with a stand-in, except where git makes a signature.
readonly SSH_KEYGEN="$(whence -p ssh-keygen)"
if [[ -z "$SSH_KEYGEN" ]]; then
  mkdir "$WORK/bin"
  stand_in "$WORK/bin/ssh-keygen" <<<'exit 1'
  path+=("$WORK/bin")
fi

# Start over with an empty HOME and a checkout that is not at ~/.dotfiles.
fresh() {
  local file
  ROOT="$WORK/case.$((++CASES))"
  CHECKOUT="$ROOT/checkout"
  export HOME="$ROOT/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$HOME"
  for file in "$TEMPLATE"/**/*(.D); do
    file="${file#$TEMPLATE/}"
    mkdir -p "$CHECKOUT/${file:h}"
    ln "$TEMPLATE/$file" "$CHECKOUT/$file"
  done
  git init -q "$CHECKOUT"
}

# Usage: run <command>...   Sets OUT and RC. The limits end a script that loops for ever.
run() {
  RC=0
  OUT="$(ulimit -t 5; setopt pipefail; "$@" 2>&1 </dev/null | head -c 100000)" || RC=$?
}

# Usage: try_commit <repo> <file> <text>
try_commit() {
  mkdir -p "$1/${2:h}"
  print -r -- "$3" >"$1/$2"
  git -C "$1" add -f -- "$2"
  run git -C "$1" commit -m change
}

# Usage: assert_hook_links_to_checkout <hooks directory>
assert_hook_links_to_checkout() {
  assert_symlink_exists "$1/pre-commit" \
    && assert_equals "$(readlink "$1/pre-commit")" "$CHECKOUT/src/git/pre-commit-hook"
}

# A private repo as it is on a real machine: nested, its .git a file, with an old copied hook.
nested_private_repo() {
  PRIVATE="$CHECKOUT/.dotfiles.private"
  PRIVATE_HOOKS="$CHECKOUT/.git/modules/private/hooks"
  mkdir -p "$CHECKOUT/.git/modules"
  git init -q --separate-git-dir "$CHECKOUT/.git/modules/private" "$PRIVATE"
  mkdir -p "$PRIVATE_HOOKS"
  print -rl -- '#!/bin/sh' 'exit 0' >"$PRIVATE_HOOKS/pre-commit"
  chmod +x "$PRIVATE_HOOKS/pre-commit"
}

# A PATH that has what the scripts need except gitleaks and ssh-keygen.
minimal_path() {
  local tool bin="$ROOT/bin"
  mkdir -p "$bin"
  for tool in git zsh env grep cat dirname mkdir tail; do
    ln -sf "$(whence -p $tool)" "$bin/$tool"
  done
  print -r -- "$bin"
}

needs_gitleaks() {
  command -v gitleaks >/dev/null || { skip "gitleaks is not installed"; return 1; }
}

test_installer_links_the_hook_into_its_own_checkout() {
  fresh
  run "$CHECKOUT/src/git/install-git-hooks"
  assert_success $RC "$OUT"
  assert_hook_links_to_checkout "$CHECKOUT/.git/hooks"
}

test_installer_covers_the_private_repo() {
  local PRIVATE PRIVATE_HOOKS
  fresh
  nested_private_repo
  run "$CHECKOUT/src/git/install-git-hooks"
  assert_success $RC "$OUT"
  assert_hook_links_to_checkout "$CHECKOUT/.git/hooks"
  assert_hook_links_to_checkout "$PRIVATE_HOOKS"
  assert_equals "$(cat "$PRIVATE_HOOKS"/pre-commit.backup*(N) </dev/null)" $'#!/bin/sh\nexit 0' \
    "the hook that was there is kept"

  print hello >"$PRIVATE/notes.txt"
  git -C "$PRIVATE" add notes.txt
  run env PATH="$(minimal_path)" git -C "$PRIVATE" commit -m change
  assert_failure $RC "a commit without gitleaks must be refused"
  assert_contains "$OUT" "gitleaks is not installed"
}

test_private_repo_commits_are_scanned() {
  needs_gitleaks || return 0
  local PRIVATE PRIVATE_HOOKS
  fresh
  nested_private_repo
  run "$CHECKOUT/src/git/install-git-hooks"
  try_commit "$PRIVATE" notes.txt "$FAKE_SECRET"
  assert_failure $RC "$OUT"
}

test_installer_ignores_a_private_directory_that_is_no_repo() {
  fresh
  mkdir "$CHECKOUT/.dotfiles.private"
  run "$CHECKOUT/src/git/install-git-hooks"
  assert_success $RC "$OUT"
  assert_hook_links_to_checkout "$CHECKOUT/.git/hooks"
}

test_installer_runs_twice() {
  fresh
  run "$CHECKOUT/src/git/install-git-hooks"
  run "$CHECKOUT/src/git/install-git-hooks"
  assert_success $RC "$OUT"
  assert_hook_links_to_checkout "$CHECKOUT/.git/hooks"
  assert_empty "$(print -rl -- "$CHECKOUT"/.git/hooks/pre-commit.backup*(N))"
}

test_dir_option_selects_the_target_repos() {
  fresh
  git init -q "$ROOT/one"
  git init -q "$ROOT/two"
  run "$CHECKOUT/src/git/install-git-hooks" -d "$ROOT/one" --dir "$ROOT/two"
  assert_success $RC "$OUT"
  assert_hook_links_to_checkout "$ROOT/one/.git/hooks"
  assert_hook_links_to_checkout "$ROOT/two/.git/hooks"
  [[ ! -e "$CHECKOUT/.git/hooks/pre-commit" ]] || fail "-d must not touch the checkout itself"
}

test_dir_option_without_a_value_is_a_usage_error() {
  fresh
  run "$CHECKOUT/src/git/install-git-hooks" -d
  assert_equals $RC 2 "${OUT[1,300]}"
  assert_contains "$OUT" "Usage:"
}

test_installer_fails_outside_a_repo() {
  fresh
  mkdir "$ROOT/plain"
  git init -q "$WORK" # as when TEST_TMP_DIR lies in a checkout
  run "$CHECKOUT/src/git/install-git-hooks" -d "$ROOT/plain"
  assert_failure $RC
  assert_contains "$OUT" "not a git repository"
  [[ ! -L "$WORK/.git/hooks/pre-commit" ]] || fail "a hook went into the repo around the test"
}

test_installer_leaves_a_shared_hooks_directory_alone() {
  fresh
  mkdir "$ROOT/shared"
  git -C "$CHECKOUT" config core.hooksPath "$ROOT/shared"
  run "$CHECKOUT/src/git/install-git-hooks"
  assert_contains "$OUT" "core.hooksPath"
  assert_empty "$(ls -A "$ROOT/shared")"
}

test_installer_refuses_to_link_into_a_linked_worktree() {
  fresh
  git -C "$CHECKOUT" add src
  git -C "$CHECKOUT" commit -qm start
  git -C "$CHECKOUT" worktree add -q "$ROOT/worktree"
  run "$ROOT/worktree/src/git/install-git-hooks"
  assert_failure $RC "removing the worktree would leave a dangling hook, which git skips"
  assert_contains "$OUT" "linked worktree"
  [[ ! -L "$CHECKOUT/.git/hooks/pre-commit" ]] || fail "a hook was installed"
}

test_installer_fails_when_there_is_no_hook_to_install() {
  fresh
  rm "$CHECKOUT/src/git/pre-commit-hook"
  run "$CHECKOUT/src/git/install-git-hooks"
  assert_failure $RC
  assert_contains "$OUT" "No hooks found"
}

# A repo whose only hook is the tracked secret scan.
scanned_repo() {
  fresh
  REPO="$ROOT/repo"
  git init -q "$REPO"
  mkdir -p "$REPO/.git/hooks"
  ln -s "$CHECKOUT/src/git/pre-commit-hook" "$REPO/.git/hooks/pre-commit"
}

# The hook runs from the top of the repo and by a relative path, as git runs it. zsh sets OSTYPE
# when it starts, so another platform has to be set in the shell that runs the hook.
test_missing_scanner_hint_fits_the_platform() {
  local REPO bin as_platform='cd "$1" && OSTYPE="$2" && source .git/hooks/pre-commit'
  scanned_repo
  bin="$(minimal_path)"

  run env PATH="$bin" zsh -fc "$as_platform" zsh "$REPO" darwin25.5.0
  assert_failure $RC "$OUT"
  assert_contains "$OUT" "brew install gitleaks"

  run env PATH="$bin" zsh -fc "$as_platform" zsh "$REPO" linux-gnu
  assert_failure $RC "$OUT"
  assert_not_contains "$OUT" "brew install"
  assert_contains "$OUT" "$CHECKOUT/src/setup/install.sh"
  assert_contains "$OUT" "https://github.com/gitleaks/gitleaks/releases (8.19 or newer)"
  assert_executable "$DOTFILES_DIR/src/setup/install.sh"
}

# Where gitleaks is not installed the scans below are skipped; this covers the hook's own part.
test_scan_result_decides_whether_the_commit_is_made() {
  local REPO stub_path
  scanned_repo
  stub_path="$(minimal_path)"
  print -rl -- '#!/bin/sh' '[ "$STUB" = clean ] && exit 0' '[ "$STUB" = broken ] && exit 1' \
    'while [ "$1" != --exit-code ]; do shift; done' 'exit "$2"' >"$stub_path/gitleaks"
  chmod +x "$stub_path/gitleaks"

  STUB=leaks PATH="$stub_path:/usr/bin:/bin" try_commit "$REPO" notes.txt hello
  assert_failure $RC "$OUT"
  assert_contains "$OUT" "secrets detected"
  # .gitleaks.toml exempts nothing on purpose, and .gitleaksignore is for old commits.
  assert_equals "$(print -r -- "$OUT" | sed -n 's/^[0-9]\. //p')" \
    "Add a 'gitleaks:allow' comment to the line
Use 'git commit --no-verify' to skip this check (NOT RECOMMENDED)"
  STUB=broken PATH="$stub_path:/usr/bin:/bin" try_commit "$REPO" notes.txt hello
  assert_failure $RC "$OUT"
  assert_contains "$OUT" "could not scan"
  git -C "$REPO" rev-parse -q --verify HEAD >/dev/null && fail "a refused commit was made"
  STUB=clean PATH="$stub_path:/usr/bin:/bin" try_commit "$REPO" notes.txt hello
  assert_success $RC "$OUT"
}

test_scan_passes_a_clean_commit() {
  needs_gitleaks || return 0
  local REPO
  scanned_repo
  try_commit "$REPO" notes.txt hello
  assert_success $RC "$OUT"
}

test_scan_blocks_a_secret_without_printing_it() {
  needs_gitleaks || return 0
  local REPO
  scanned_repo
  try_commit "$REPO" notes.txt "$FAKE_SECRET"
  assert_failure $RC "$OUT"
  git -C "$REPO" rev-parse -q --verify HEAD >/dev/null && fail "the commit was made"
  assert_not_contains "$OUT" "$FAKE_SECRET"
  assert_contains "$OUT" REDACTED
  assert_contains "$OUT" Fingerprint:
  assert_contains "$OUT" notes.txt
}

test_scan_accepts_a_line_marked_as_the_hook_advises() {
  needs_gitleaks || return 0
  local REPO
  scanned_repo
  try_commit "$REPO" notes.txt "$FAKE_SECRET"
  assert_failure $RC "$OUT"
  assert_contains "$OUT" "gitleaks:allow"
  try_commit "$REPO" notes.txt "$FAKE_SECRET # gitleaks:allow"
  assert_success $RC "$OUT"
}

test_scan_uses_the_config_of_the_repo_it_runs_in() {
  needs_gitleaks || return 0
  local REPO
  scanned_repo
  print -rl -- '[extend]' 'useDefault = true' >"$ROOT/other.toml"
  print -rl -- '[extend]' 'useDefault = true' '[allowlist]' "paths = ['''fixtures/''']" \
    >"$REPO/.gitleaks.toml"
  GITLEAKS_CONFIG="$ROOT/other.toml" try_commit "$REPO" fixtures/a.txt "$FAKE_SECRET"
  assert_success $RC "$OUT"
}

test_scan_that_cannot_run_blocks_the_commit_and_says_so() {
  needs_gitleaks || return 0
  local REPO
  scanned_repo
  print -r -- 'not toml [' >"$REPO/.gitleaks.toml"
  try_commit "$REPO" notes.txt hello
  assert_failure $RC "$OUT"
  assert_not_contains "$OUT" "secrets detected"
}

# HOME with the git config linked the way symlinks.sh does it.
signing_home() {
  fresh
  ln -s "$CHECKOUT/src/git/gitconfig" "$HOME/.gitconfig"
  mkdir -m 700 "$HOME/.ssh"
  unset GIT_{AUTHOR,COMMITTER}_{NAME,EMAIL}
}

restore_identity() {
  export GIT_AUTHOR_NAME=Tester GIT_AUTHOR_EMAIL=tester@example.invalid
  export GIT_COMMITTER_NAME=Tester GIT_COMMITTER_EMAIL=tester@example.invalid
}

# Usage: make_key <file name>   Writes files that look like a key pair. They cannot sign.
make_key() {
  print -r -- "ssh-ed25519 AAAAexample$1 $1" >"$HOME/.ssh/$1.pub"
  print -rl -- '-----BEGIN' b3BlbnNzaC1rZXktdjE= '-----END' >"$HOME/.ssh/$1"
}

# Usage: run_signing [answer]...   Types the answers, one per line, and then ends the input.
run_signing() {
  RC=0
  OUT="$(ulimit -t 5; print -rl -- "$@" | "$CHECKOUT/src/git/setup-git-signing" 2>&1)" || RC=$?
}

test_signing_setup_adds_the_key_to_the_allowed_signers_once() {
  local old='someone@example.invalid ssh-ed25519 AAAAexample'
  local -a signers
  {
    signing_home
    make_key id_ed25519
    print -rn -- "$old" >"$HOME/.ssh/allowed_signers"
    run_signing
    assert_success $RC "$OUT"
    run_signing
    assert_success $RC "$OUT"

    assert_equals "$(git config user.signingkey)" "$HOME/.ssh/id_ed25519.pub"
    signers=(${(f)"$(<$HOME/.ssh/allowed_signers)"})
    assert_equals $#signers 2 "one line per key, however often the script runs"
    assert_equals "$signers[1]" "$old"
    assert_contains "$signers[2]" "$(<$HOME/.ssh/id_ed25519.pub)"
  } always {
    restore_identity
  }
}

test_signing_setup_gives_verifiable_commits() {
  [[ -n "$SSH_KEYGEN" ]] || { skip "ssh-keygen is not installed"; return 0; }
  {
    signing_home
    "$SSH_KEYGEN" -q -t ed25519 -N '' -f "$HOME/.ssh/id_ed25519"
    run_signing
    assert_success $RC "$OUT"

    git init -q "$ROOT/signed"
    run git -C "$ROOT/signed" commit -q --allow-empty -m signed
    assert_success $RC "$OUT"
    run git -C "$ROOT/signed" log -1 '--format=%G?'
    assert_equals "$OUT" G
  } always {
    restore_identity
  }
}

# git refuses every commit when it is set up to sign and the program for it is missing.
test_signing_setup_changes_nothing_without_the_program_that_signs() {
  local setup option advice
  {
    signing_home
    setup="$CHECKOUT/src/git/setup-git-signing"
    make_key id_ed25519
    for option in '' "--key $HOME/.ssh/id_ed25519.pub"; do
      run env PATH="$(minimal_path)" "$setup" ${=option}
      assert_failure $RC "$OUT"
      assert_contains "$OUT" "ssh-keygen is not installed"
      assert_contains "$OUT" openssh "the package to install"
      assert_not_contains "$OUT" "will now be automatically signed"
      [[ ! -e "$HOME/.gitconfig.local" ]] || fail "the git config was changed"
      [[ ! -e "$HOME/.ssh/allowed_signers" ]] || fail "a signer was added"
    done

    git init -q "$ROOT/unsigned"
    advice="$(print -r -- "$OUT" | grep 'git config --file')"
    assert_not_empty "$advice" "$OUT"
    eval "$advice"
    run env PATH="$(minimal_path)" git -C "$ROOT/unsigned" commit -q --allow-empty -m unsigned
    assert_success $RC "$OUT"
  } always {
    restore_identity
  }
}

# A password manager can sign in place of ssh-keygen.
test_signing_setup_accepts_another_program_that_signs() {
  {
    signing_home
    make_key id_ed25519
    git config --file "$HOME/.gitconfig.local" gpg.ssh.program "$ROOT/signer"
    run_signing
    assert_failure $RC "a program that does not exist"
    assert_contains "$OUT" "$ROOT/signer is not installed"

    stand_in "$ROOT/signer" <<<'exit 1'
    run env PATH="$(minimal_path)" "$CHECKOUT/src/git/setup-git-signing"
    assert_success $RC "$OUT"
  } always {
    restore_identity
  }
}

test_signing_setup_leaves_the_tracked_config_alone() {
  {
    signing_home
    make_key id_ed25519
    run_signing
    cmp -s "$CHECKOUT/src/git/gitconfig" "$DOTFILES_DIR/src/git/gitconfig" \
      || fail "setup-git-signing rewrote the tracked gitconfig"
    assert_equals "$(git config --file "$HOME/.gitconfig.local" user.signingkey)" \
      "$HOME/.ssh/id_ed25519.pub"
  } always {
    restore_identity
  }
}

test_signing_setup_uses_the_email_of_this_machine() {
  {
    signing_home
    make_key id_ed25519
    git config --file "$HOME/.gitconfig.local" user.email work@machine.invalid
    run_signing
    assert_success $RC "$OUT"
    assert_match "$(<$HOME/.ssh/allowed_signers)" '^work@machine\.invalid '
  } always {
    restore_identity
  }
}

test_signing_setup_offers_every_public_key() {
  {
    signing_home
    make_key id_ed25519
    make_key github_work
    print "not a key" >"$HOME/.ssh/notes.pub"
    run_signing 2
    assert_success $RC "$OUT"
    assert_equals "$(git config user.signingkey)" "$HOME/.ssh/github_work.pub"
    assert_not_contains "$OUT" notes.pub

    run_signing 7
    assert_failure $RC "a number that is not in the list"
    assert_equals "$(git config user.signingkey)" "$HOME/.ssh/github_work.pub"
  } always {
    restore_identity
  }
}

test_signing_setup_asks_again_after_an_invalid_selection() {
  local answer
  local -a invalid=('' 0 3 -1 abc 1x)
  {
    signing_home
    make_key id_ed25519
    make_key github_work
    run_signing "${invalid[@]}"
    assert_failure $RC "invalid answers and then the end of the input"
    for answer in "${invalid[@]}"; do
      assert_contains "$OUT" "Invalid selection: '$answer'"
    done
    [[ ! -e "$HOME/.gitconfig.local" ]] || fail "an invalid answer changed the git config"

    run_signing abc 2
    assert_success $RC "$OUT"
    assert_equals "$(git config user.signingkey)" "$HOME/.ssh/github_work.pub"
  } always {
    restore_identity
  }
}

test_signing_setup_asks_for_a_missing_email_before_it_changes_anything() {
  {
    signing_home
    make_key id_ed25519
    git config --file "$CHECKOUT/src/git/gitconfig" --unset user.email

    run_signing ''
    assert_failure $RC "no email was given"
    [[ ! -e "$HOME/.gitconfig.local" ]] || fail "the git config was changed without an email"
    [[ ! -e "$HOME/.ssh/allowed_signers" ]] || fail "a signer without an email was added"

    run_signing '' typed@machine.invalid
    assert_success $RC "$OUT"
    assert_match "$(<$HOME/.ssh/allowed_signers)" '^typed@machine\.invalid '
  } always {
    restore_identity
  }
}

test_signing_setup_lists_the_key_in_use_first() {
  {
    signing_home
    make_key id_ed25519
    make_key github_work
    git config --file "$HOME/.gitconfig.local" user.signingkey '~/.ssh/github_work.pub'
    run_signing 1
    assert_success $RC "$OUT"
    assert_equals "$(git config user.signingkey)" "$HOME/.ssh/github_work.pub"
    assert_equals "$(print -r -- "$OUT" | grep -c '^  [0-9]*\. ')" 2 "each key is listed once"
  } always {
    restore_identity
  }
}

test_signing_setup_takes_the_key_as_an_option() {
  local script
  {
    signing_home
    script="$CHECKOUT/src/git/setup-git-signing"
    make_key id_ed25519
    make_key github_work
    cd "$HOME/.ssh"
    run "$script" --key github_work.pub
    cd "$WORK"
    assert_success $RC "$OUT"
    assert_equals "$(git config user.signingkey)" "$HOME/.ssh/github_work.pub"

    rm "$HOME/.gitconfig.local"
    run "$script" --key "$HOME/.ssh/id_ed25519"
    assert_failure $RC "a private key is not a public key"
    assert_contains "$OUT" "Not a public key"
    run "$script" --key
    assert_equals $RC 2 "$OUT"
    run "$script" --nonsense
    assert_equals $RC 2 "$OUT"
    run "$script" --help
    assert_success $RC "$OUT"
    assert_contains "$OUT" "--key"
    [[ ! -e "$HOME/.gitconfig.local" ]] || fail "the git config was changed"
  } always {
    cd "$WORK"
    restore_identity
  }
}

test_a_machine_without_a_key_is_told_how_to_commit() {
  local advice
  {
    signing_home
    run_signing
    assert_failure $RC
    advice="$(print -r -- "$OUT" | grep 'git config --file')"
    assert_not_empty "$advice" "$OUT"

    git init -q "$ROOT/unsigned"
    eval "$advice"
    run git -C "$ROOT/unsigned" commit -q --allow-empty -m unsigned
    assert_success $RC "$OUT"
  } always {
    restore_identity
  }
}

run_test_functions
cd /
rm -rf "$WORK"
run_tests
exit $?
