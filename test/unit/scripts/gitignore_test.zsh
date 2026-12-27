#!/usr/bin/env zsh
# Tests for src/git/gitignore. It applies to every repository on the machine, and ripgrep and fd
# hide what it matches, so it must never match a file that a project would commit.

export DOTFILES_DIR="${DOTFILES_DIR:-${0:A:h:h:h:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-${TMPDIR:-/tmp}/gitignore-test-$$}"
mkdir -p "$TEST_TMP_DIR"
source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

readonly WORK="$(mktemp -d "${TEST_TMP_DIR:A}/gitignore.XXXXXX")"
readonly GITIGNORE="$DOTFILES_DIR/src/git/gitignore"
export HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config" GIT_CONFIG_NOSYSTEM=1
unset GIT_CONFIG_GLOBAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
mkdir -p "$HOME"
git init -q "$WORK/repo"

# Prints those of the given paths that the global ignore file matches.
ignored() {
  git -C "$WORK/repo" -c core.excludesFile="$GITIGNORE" check-ignore --no-index -- "$@"
}

test_project_files_stay_visible() {
  assert_empty "$(ignored \
    go.mod src/app.module.ts src/Button.module.css foo.model.ts \
    Cargo.lock yarn.lock uv.lock poetry.lock Gemfile.lock flake.lock .ruby-version \
    lib/x.rb src/lib/util.ts bin/tool scripts/build/gen.py build/x dist/x target/x \
    env/prod.yaml var/x logs/README.md obj/x arm64/boot.s x86/boot.s testing/x \
    content/tags/index.md docs/tags site/index.html downloads/index.html instance/x \
    .vscode/settings.json .vim/vimrc app.sln app.vcxproj app.spec web.manifest MANIFEST \
    conf.d/x.d bundle.js.map figure.eps locale/de.mo build.cmd compile_commands.json)"
}

test_machine_noise_and_secrets_stay_ignored() {
  local name
  for name in .DS_Store a.swp a.txt~ .idea/x.xml \
    __pycache__/x.pyc x.pyc .venv/x venv/x node_modules/x/index.js .ruff_cache/x .pytest_cache/x \
    x.o x.so x.dylib paper.aux paper.synctex.gz x.log x.bak \
    .env .env.local id_rsa id_ed25519 id_ed25519.pub k.pem k.key k.p12 server.crt \
    secrets/x credentials/x .dotfiles.private/x .claude/settings.local.json; do
    assert_equals "$(ignored "$name")" "$name" "not ignored: $name"
  done
}

test_no_tracked_file_of_this_repo_is_ignored() {
  git -C "$DOTFILES_DIR" rev-parse --git-dir >/dev/null 2>&1 \
    || { skip "the dotfiles are not a git checkout here"; return; }
  assert_empty "$(git -C "$DOTFILES_DIR" ls-files -ci --exclude-from="$GITIGNORE")"
}

test_ripgrep_finds_source_in_common_directories() {
  command -v rg >/dev/null || { skip "ripgrep is not installed"; return; }
  local repo="$WORK/search"
  git init -q "$repo"
  mkdir -p "$repo/src/lib" "$repo/bin" "$repo/node_modules"
  print needle | tee "$repo/src/lib/a.ts" "$repo/bin/tool" "$repo/node_modules/b.js" >/dev/null
  git config --global core.excludesFile "$GITIGNORE"
  assert_equals "$(cd "$repo" && rg --no-config -l --sort path needle .)" \
    $'./bin/tool\n./src/lib/a.ts'
}

run_test_functions
rm -rf "$WORK"
run_tests
exit $?
