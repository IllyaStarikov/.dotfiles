#!/usr/bin/env zsh
# Tests for src/setup/symlinks.sh, which links the configs into the home directory.
#
# The script moves and replaces files in HOME, so every test starts with
# fresh_home, which points HOME at an empty directory below TEST_TMP_DIR.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

# A test that forgets fresh_home must not reach the caller's home.
export HOME="$TEST_TMP_DIR/home"
mkdir -p "$HOME"

readonly PRISTINE_PATH="$PATH"

# The script writes below $HOME/.config and $HOME/.cache, and git reads
# $HOME/.gitconfig, whatever the caller's environment says.
unset XDG_CONFIG_HOME XDG_CACHE_HOME GIT_CONFIG_GLOBAL SSH_AUTH_SOCK
export GIT_CONFIG_NOSYSTEM=1

# Generating every colorscheme is slow. Tests of that step turn it on again.
export DOTFILES_SKIP_THEME_CACHE=1

# With -f zsh does not read the ~/.zshenv that a first run has linked, which would
# do work of its own in HOME.
run_symlinks() {
  zsh -f "$DOTFILES_DIR/src/setup/symlinks.sh" "$@" 2>&1 </dev/null
}

# Copy the parts of the repo that symlinks.sh uses, for a test that changes them.
# The path is left in REPLY.
copy_repo() {
  REPLY="$TEST_TMP_DIR/symlinks/repo"
  rm -rf "$REPLY"
  mkdir -p "$REPLY"
  cp -R "$DOTFILES_DIR/src" "$DOTFILES_DIR/config" "$REPLY/"
}

# One line for each entry below a directory: links with their target, files with
# a checksum.
snapshot_dir() {
  local entry
  for entry in "$1"/**/*(DN); do
    if [[ -L "$entry" ]]; then
      print -r -- "$entry -> $(readlink "$entry")"
    elif [[ -f "$entry" ]]; then
      print -r -- "$entry $(cksum <"$entry")"
    else
      print -r -- "$entry"
    fi
  done
}

# Start a test in an empty private HOME.
fresh_home() {
  export HOME="$TEST_TMP_DIR/symlinks/$1"
  export PATH="$PRISTINE_PATH"
  rm -rf "$HOME"
  mkdir -p "$HOME"
}

# Make `uname` report the given system.
fake_system() {
  local bin="$TEST_TMP_DIR/symlinks/bin-$1"
  mkdir -p "$bin"
  print -r -- '#!/bin/sh'$'\n'"echo $1" >"$bin/uname"
  chmod +x "$bin/uname"
  export PATH="$bin:$PRISTINE_PATH"
}

# Every link the script must make on the given system, as "path -> source", with
# the path relative to HOME and the source relative to the repo. The list is
# written out here and not read from symlinks.sh, so that a line deleted there
# shows up as a missing link.
expected_links() {
  local -a links=(
    ".zshrc -> src/zsh/zshrc"
    ".zshenv -> src/zsh/zshenv"
    ".tmux.conf -> src/tmux.conf"
    ".gitconfig -> src/git/gitconfig"
    ".gitignore -> src/git/gitignore"
    ".gitmessage -> src/git/gitmessage"
    ".config/alacritty/alacritty.toml -> src/alacritty.toml"
    ".config/nvim -> src/neovim"
    ".config/wezterm -> src/wezterm"
    ".config/kitty -> src/kitty"
    ".ripgreprc -> src/ripgreprc"
    ".editorconfig -> src/editorconfig"
    ".latexmkrc -> src/language/latexmkrc"
    ".clang-format -> src/language/.clang-format"
    ".markdownlintrc -> src/language/markdownlint.json"
    ".ruff.toml -> src/language/ruff.toml"
    ".isort.cfg -> src/language/isort.cfg"
    ".config/black -> src/language/pyproject.toml"
  )
  if [[ "$1" == Linux ]]; then
    links+=(".config/i3/config -> src/i3_config")
    links+=(".config/clangd/config.yaml -> src/language/clangd_config.yaml")
  else
    links+=("Library/Preferences/clangd/config.yaml -> src/language/clangd_config.yaml")
  fi
  local script
  for script in "$DOTFILES_DIR/src/scripts"/*(N*); do
    [[ "$script" == *.md ]] || links+=(".local/bin/${script:t} -> src/scripts/${script:t}")
  done
  print -rl -- "${(@o)links}"
}

# Every link below HOME in the same form. A source outside the repo stays absolute.
actual_links() {
  local link source
  local -a links=()
  for link in "$HOME"/**/*(DN@); do
    source="$(readlink "$link")"
    links+=("${link#$HOME/} -> ${source#$DOTFILES_DIR/}")
  done
  print -rl -- "${(@o)links}"
}

# =============================================================================
# Options
# =============================================================================

test_help_describes_the_options() {
  fresh_home help
  local output option
  output=$(run_symlinks --help)
  assert_success $?
  for option in USAGE --dry-run --force --verbose; do
    assert_contains "$output" "$option"
  done
  assert_not_contains "$output" "Unknown option"
  assert_empty "$(snapshot_dir "$HOME")" "--help changed HOME"
}

test_unknown_option_changes_nothing() {
  fresh_home unknown_option
  local output
  output=$(run_symlinks --no-such-option)
  assert_failure $?
  assert_contains "$output" "Unknown option: --no-such-option"
  assert_empty "$(snapshot_dir "$HOME")"
}

test_dry_run_creates_nothing_in_an_empty_home() {
  fresh_home dry_run_empty
  local output
  output=$(DOTFILES_SKIP_THEME_CACHE=0 run_symlinks --dry-run)
  assert_success $?
  assert_contains "$output" "Would link"
  assert_match "$output" "Would create: [1-9]"
  assert_not_contains "$output" "Created:"
  assert_empty "$(snapshot_dir "$HOME")"
}

# A link to the Neovim config that is replaced by a dry run would take the
# editor's config away, so the foreign link here is that one.
test_dry_run_changes_nothing_in_a_used_home() {
  fresh_home dry_run
  fake_system Darwin
  mkdir -p "$HOME/.config/alacritty" "$HOME/.config/clangd" "$HOME/.local/bin"
  echo "mine" >"$HOME/.zshrc"
  ln -s /elsewhere/nvim "$HOME/.config/nvim"
  ln -s "$DOTFILES_DIR/src/git/gitconfig" "$HOME/.gitconfig"
  ln -s "$DOTFILES_DIR/src/retired.conf" "$HOME/.tmux.conf"
  local -a stale=("$HOME/pyproject.toml" "$HOME/.config/alacritty/alacritty.yml"
    "$HOME/.local/bin/retired-script" "$HOME/.config/clangd/config.yaml")
  ln -s "$DOTFILES_DIR/src/language/pyproject.toml" "$stale[1]"
  ln -s "$DOTFILES_DIR/src/alacritty.yml" "$stale[2]"
  ln -s "$DOTFILES_DIR/src/scripts/retired-script" "$stale[3]"
  ln -s "$DOTFILES_DIR/src/language/clangd_config.yaml" "$stale[4]"
  local before output
  before=$(snapshot_dir "$HOME")
  output=$(run_symlinks --dry-run)
  assert_success $?
  assert_contains "$output" "Would backup and replace: $HOME/.config/nvim"
  assert_not_contains "$output" "Would backup and replace: $HOME/.gitconfig"
  # The dead link is in the way of a new one, which is announced already.
  assert_contains "$output" "Would backup and replace: $HOME/.tmux.conf"
  assert_not_contains "$output" "Would remove stale link: $HOME/.tmux.conf"
  local link
  for link in "$stale[@]"; do
    assert_contains "$output" "Would remove stale link: $link"
  done
  assert_contains "$output" "Would remove: 4"
  assert_equals "$(snapshot_dir "$HOME")" "$before" "a dry run changed HOME"
}

# =============================================================================
# Creating links
# =============================================================================

test_makes_exactly_the_expected_links() {
  local system output differences
  for system in Darwin Linux; do
    fresh_home "manifest_$system"
    fake_system "$system"
    output=$(run_symlinks)
    assert_success $? "symlinks.sh failed on $system"
    assert_contains "$output" "Failed: 0"
    differences=$(diff <(expected_links "$system") <(actual_links))
    assert_empty "$differences" \
      "wrong links on $system (< missing, > unexpected):"$'\n'"$differences"
  done
  export PATH="$PRISTINE_PATH"
}

test_second_run_leaves_correct_links_alone() {
  fresh_home rerun
  local output inode before
  output=$(run_symlinks)
  assert_success $?
  inode=$(ls -di "$HOME/.config/nvim" | awk '{print $1}')
  before=$(snapshot_dir "$HOME")
  output=$(run_symlinks)
  assert_success $?
  assert_contains "$output" "Created: 0"
  assert_contains "$output" "Backed up: 0"
  assert_contains "$output" "Failed: 0"
  assert_equals "$(ls -di "$HOME/.config/nvim" | awk '{print $1}')" "$inode" \
    "the Neovim link was replaced"
  assert_equals "$(snapshot_dir "$HOME")" "$before"
}

test_replaces_a_broken_link() {
  fresh_home broken_link
  ln -s /nonexistent/path "$HOME/.zshrc"
  run_symlinks >/dev/null
  assert_success $?
  assert_equals "$(readlink "$HOME/.zshrc")" "$DOTFILES_DIR/src/zsh/zshrc"
}

test_prunes_only_its_own_stale_script_links() {
  fresh_home stale_scripts
  local bin="$HOME/.local/bin"
  mkdir -p "$bin"
  echo "keep" >"$HOME/tool"
  ln -s "$DOTFILES_DIR/src/scripts/retired-script" "$bin/retired-script"
  # In the repository, but not a command
  ln -s "$DOTFILES_DIR/src/scripts/README.md" "$bin/README.md"
  ln -s /nonexistent/tool "$bin/foreign-broken"
  ln -s "$HOME/tool" "$bin/foreign-valid"
  run_symlinks >/dev/null
  assert_success $?
  [[ ! -L "$bin/retired-script" ]] || fail "the stale link is still there"
  [[ ! -L "$bin/README.md" ]] || fail "the link to README.md is still there"
  assert_equals "$(readlink "$bin/foreign-broken")" "/nonexistent/tool"
  assert_equals "$(readlink "$bin/foreign-valid")" "$HOME/tool"
}

test_prunes_only_its_own_dead_links() {
  fresh_home dead_links
  copy_repo
  local repo="$REPLY" link output
  local -a dead=("$HOME/.shortcuts" "$HOME/.config/old-tool"
    "$HOME/.config/alacritty/alacritty.yml")
  mkdir -p "$HOME/.config/alacritty" "$HOME/.config/nvim.bak"
  for link in "$dead[@]"; do ln -s "$repo/src/retired" "$link"; done

  # Not dead, not ours, or not where the script makes links.
  local -A kept=(
    "$HOME/.scripts" "$repo/src/scripts"
    "$HOME/.foreign" /nonexistent/tool
    "$HOME/.sibling" "$repo.old/zshrc"
    "$HOME/.config/tmuxinator" "$repo/.dotfiles.private/tmux"
    "$HOME/.config/nvim.bak/init.lua" "$repo/src/retired"
    "$repo/src/neovim/planted" "$repo/src/retired"
  )
  for link in "${(@k)kept}"; do ln -s "$kept[$link]" "$link"; done

  output=$(DOTFILES_DIR="$repo" run_symlinks)
  assert_success $? "$output"
  for link in "$dead[@]"; do
    [[ ! -L "$link" ]] || fail "the dead link is still there: $link"
    assert_contains "$output" "Removed stale link: $link"
  done
  assert_contains "$output" "Removed: 3"
  for link in "${(@k)kept}"; do
    assert_equals "$(readlink "$link")" "$kept[$link]" "$link was removed"
  done
}

# Several scripts source common.sh from the directory they are called in.
test_scripts_run_through_their_links() {
  fresh_home run_scripts
  run_symlinks >/dev/null
  assert_success $?
  local script output
  for script in fetch-quotes fixy install-ruby-lsp scratchpad; do
    output=$(zsh -f "$HOME/.local/bin/$script" --help 2>&1 </dev/null)
    assert_success $? "$script --help: $output"
    assert_not_contains "$output" "no such file" "$script"
  done
}

# =============================================================================
# Backups
# =============================================================================

test_backs_up_an_existing_file() {
  local option
  for option in "" --force; do
    fresh_home "backup$option"
    echo "original content" >"$HOME/.zshrc"
    run_symlinks ${option:+"$option"} >/dev/null
    assert_success $?
    local -a saved=("$HOME"/.dotfiles.backups/*/.zshrc(N))
    assert_equals "${#saved[@]}" 1 "the file should be in the backup"
    assert_equals "$(<"${saved[1]:-/dev/null}")" "original content"
    assert_equals "$(readlink "$HOME/.zshrc")" "$DOTFILES_DIR/src/zsh/zshrc"
  done
}

test_backs_up_an_existing_neovim_directory() {
  fresh_home nvim_directory
  mkdir -p "$HOME/.config/nvim"
  echo "mine" >"$HOME/.config/nvim/init.lua"
  local output
  output=$(run_symlinks)
  assert_contains "$output" "Backed up: 1"
  assert_contains "$output" "Backups saved to:"
  local -a saved=("$HOME"/.dotfiles.backups/*/.config/nvim/init.lua(N))
  assert_equals "${#saved[@]}" 1 "the directory should be in the backup"
  assert_equals "$(<"${saved[1]:-/dev/null}")" "mine"
  assert_equals "$(readlink "$HOME/.config/nvim")" "$DOTFILES_DIR/src/neovim"
}

test_backs_up_a_foreign_neovim_link() {
  fresh_home nvim_foreign_link
  mkdir -p "$HOME/.config"
  ln -s /elsewhere/nvim "$HOME/.config/nvim"
  local output
  output=$(run_symlinks)
  assert_contains "$output" "Backed up: 1"
  local -a saved=("$HOME"/.dotfiles.backups/*/.config/nvim(N@))
  assert_equals "${#saved[@]}" 1 "the link itself should be in the backup"
  assert_equals "$(readlink "${saved[1]:-/nonexistent}")" "/elsewhere/nvim"
  assert_equals "$(readlink "$HOME/.config/nvim")" "$DOTFILES_DIR/src/neovim"
}

# The name of a backup is the time in seconds.
test_runs_in_the_same_second_keep_their_own_backups() {
  fresh_home same_second
  local bin="$TEST_TMP_DIR/symlinks/bin-date" content file
  local -a contents=()
  mkdir -p "$bin"
  stand_in "$bin/date" <<<'echo 20260101_000000'
  export PATH="$bin:$PRISTINE_PATH"
  for content in first second third; do
    # Without the rm this would write through the link, into the checkout.
    rm -f "$HOME/.zshrc"
    print -r -- "$content" >"$HOME/.zshrc"
    run_symlinks >/dev/null
    assert_success $?
  done
  export PATH="$PRISTINE_PATH"
  for file in "$HOME"/.dotfiles.backups/20260101_000000*/.zshrc(N); do
    contents+=("$(<"$file")")
  done
  assert_equals "${(j: :)${(@o)contents}}" "first second third" "a backup was overwritten"
}

# =============================================================================
# Failures
# =============================================================================

test_exits_non_zero_when_links_cannot_be_created() {
  (( EUID == 0 )) && { skip "root can write to a read-only directory"; return }
  fresh_home read_only
  chmod 555 "$HOME"
  local output rc
  output=$(run_symlinks)
  rc=$?
  chmod 755 "$HOME"
  assert_failure "$rc"
  assert_match "$output" "Failed: [1-9]"
}

test_missing_source_is_a_failure_but_the_rest_is_linked() {
  fresh_home missing_source
  copy_repo
  local copy="$REPLY" output
  rm "$copy/src/ripgreprc"
  output=$(DOTFILES_DIR="$copy" run_symlinks)
  assert_failure $?
  assert_contains "$output" "Source not found: $copy/src/ripgreprc"
  assert_contains "$output" "Failed: 1"
  # Linked after ripgreprc.
  assert_equals "$(readlink "$HOME/.editorconfig")" "$copy/src/editorconfig"
}

# =============================================================================
# Links that moved
# =============================================================================

test_superseded_links_are_removed() {
  fresh_home superseded
  local link
  ln -s "$DOTFILES_DIR/src/language/pyproject.toml" "$HOME/pyproject.toml"
  ln -s "$DOTFILES_DIR/src/language/markdownlint.json" "$HOME/.markdownlint.json"
  run_symlinks >/dev/null
  assert_success $?
  for link in "$HOME/pyproject.toml" "$HOME/.markdownlint.json"; do
    [[ ! -L "$link" ]] || fail "the old link is still there: $link"
  done

  # With a pyproject.toml, HOME would be a Python project.
  if command -v uv >/dev/null 2>&1; then
    mkdir -p "$HOME/project/deep"
    (cd "$HOME/project/deep" && uv run --offline --no-config python -c pass) >/dev/null 2>&1
    [[ ! -e "$HOME/.venv" && ! -e "$HOME/uv.lock" ]] || fail "uv treated HOME as a project"
  fi
}

test_own_files_at_the_old_paths_are_left_alone() {
  fresh_home own_files
  echo "mine" >"$HOME/pyproject.toml"
  ln -s /elsewhere/markdownlint.json "$HOME/.markdownlint.json"
  run_symlinks >/dev/null
  assert_equals "$(<"$HOME/pyproject.toml")" "mine"
  assert_equals "$(readlink "$HOME/.markdownlint.json")" "/elsewhere/markdownlint.json"
}

# clangd reads ~/.config/clangd only on Linux.
test_the_clangd_link_moves_on_macos_only() {
  local old new source="$DOTFILES_DIR/src/language/clangd_config.yaml"
  fresh_home clangd_macos
  old="$HOME/.config/clangd/config.yaml"
  new="$HOME/Library/Preferences/clangd/config.yaml"
  mkdir -p "${old:h}"
  ln -s "$source" "$old"
  fake_system Darwin
  run_symlinks >/dev/null
  assert_success $?
  [[ ! -L "$old" ]] || fail "the link that clangd does not read is still there"
  assert_equals "$(readlink "$new")" "$source"

  # A file of the user's own is not in the way of the new link. Never write through a link
  # that should be gone: it leads into the checkout.
  rm -f "$old"
  echo "mine" >"$old"
  run_symlinks >/dev/null
  assert_equals "$(<"$old")" "mine"

  fresh_home clangd_linux
  old="$HOME/.config/clangd/config.yaml"
  mkdir -p "${old:h}"
  ln -s "$source" "$old"
  fake_system Linux
  run_symlinks >/dev/null
  assert_success $?
  assert_equals "$(readlink "$old")" "$source"
}

test_clangd_reads_its_linked_config() {
  clangd --version >/dev/null 2>&1 || { skip "clangd is not installed"; return }
  fresh_home clangd
  run_symlinks >/dev/null
  print -r -- 'int main(void) { return 0; }' >"$HOME/main.c"
  local output loaded
  output=$(clangd --log=verbose "--check=$HOME/main.c" 2>&1)
  loaded=$(print -r -- "$output" | sed -n 's/.*Loading config file at //p' | head -1)
  assert_equals "${loaded:A}" "$DOTFILES_DIR/src/language/clangd_config.yaml"
}

# markdownlint looks for this one file name above the current directory.
test_markdownlint_reads_its_config_from_any_directory() {
  command -v markdownlint >/dev/null 2>&1 || { skip "markdownlint is not installed"; return }
  fresh_home markdownlint
  run_symlinks >/dev/null
  mkdir -p "$HOME/project/docs"
  # A bare URL is an error unless the config is read.
  print -r -- $'# Title\n\nhttp://example.com' >"$HOME/project/docs/page.md"
  local output
  output=$(cd "$HOME/project/docs" && markdownlint page.md 2>&1)
  assert_success $? "$output"
}

# =============================================================================
# Commit signing
# =============================================================================

readonly SIGNING_WARNING="Git will refuse to commit"

# Commit to a new repository with the global config that symlinks.sh has linked.
try_commit() {
  rm -rf "$HOME/project"
  git init -q "$HOME/project" && git -C "$HOME/project" commit -q --allow-empty -m test
}

# The linked config signs every commit with a key that a new machine does not have.
test_warns_when_commits_cannot_be_signed() {
  fresh_home no_signing_key
  local output advice
  assert_contains "$(run_symlinks --dry-run)" "$SIGNING_WARNING" "before the config is linked"
  output=$(run_symlinks)
  assert_success $? "a missing key is not a failed link"
  assert_contains "$output" "$SIGNING_WARNING"
  assert_contains "$output" "$HOME/.ssh/id_rsa.pub"
  assert_failure "$(try_commit >/dev/null 2>&1; echo $?)" "the warning should be true"

  # Both ways out are commands that work.
  advice=$(print -r -- "$output" | sed -n 's/.*: *\(.*setup-git-signing\)$/\1/p')
  assert_file_executable "$advice"
  advice=$(print -r -- "$output" | grep -oE 'git config --file ~/\.gitconfig\.local .*$')
  eval "$advice"
  assert_success $? "the command in the warning: $advice"
  assert_empty "$(try_commit 2>&1)"
  assert_not_contains "$(run_symlinks)" "$SIGNING_WARNING" "after following the advice"
}

test_no_warning_when_commits_can_be_signed() {
  command -v ssh-keygen >/dev/null 2>&1 || { skip "ssh-keygen is not installed"; return }
  fresh_home signing_key
  mkdir -p "$HOME/.ssh"
  ssh-keygen -q -t ed25519 -N '' -f "$HOME/.ssh/id_rsa"
  assert_not_contains "$(run_symlinks)" "$SIGNING_WARNING" "with the key that the config names"
  assert_empty "$(try_commit 2>&1)"

  # Settings under which git does not look for a key file.
  rm "$HOME"/.ssh/id_rsa*
  local format key
  for format key in \
    ssh "key::ssh-ed25519 AAAA" ssh "ssh-ed25519 AAAA" openpgp 0123456789ABCDEF; do
    git config --file "$HOME/.gitconfig.local" gpg.format "$format"
    git config --file "$HOME/.gitconfig.local" user.signingkey "$key"
    assert_not_contains "$(run_symlinks --dry-run)" "$SIGNING_WARNING" "$format, $key"
  done
}

# =============================================================================
# Colorscheme cache
# =============================================================================

# Run with the cache step on, in a copy of the repo that has two colorschemes. The
# copy is left in REPLY. Without jq, symlinks.sh leaves the step out.
two_colorschemes() {
  copy_repo
  print -r -- '{"families": {
    "ayu": {"variants": {"dark": {}}}, "nord": {"variants": {"default": {}}}}}' \
    >"$REPLY/config/themes.json"
}

run_with_cache() {
  DOTFILES_SKIP_THEME_CACHE=0 DOTFILES_DIR="$REPLY" run_symlinks
}

test_only_outdated_colorschemes_are_generated() {
  command -v jq >/dev/null 2>&1 || { skip "jq is not installed"; return }
  fresh_home colorschemes
  two_colorschemes
  local theme="$REPLY/src/theme" colors="$HOME/.cache/nvim/colors" source expected
  assert_contains "$(run_with_cache)" "Generated: 2, up to date: 0, failed: 0"
  assert_file_contains "$colors/ayu_dark.lua" "colorscheme for Neovim"
  assert_file_contains "$colors/nord_default.lua" "colorscheme for Neovim"
  assert_contains "$(run_with_cache)" "Generated: 0, up to date: 2, failed: 0"

  for source expected in \
    templates/neovim.lua "Generated: 2, up to date: 0" \
    generate-theme.sh "Generated: 2, up to date: 0" \
    ayu/dark/colors.json "Generated: 1, up to date: 1"; do
    touch -t 202001010000 "$theme"/{templates/neovim.lua,generate-theme.sh} \
      "$theme"/*/*/colors.json
    touch -t 202101010000 "$colors"/*.lua
    touch -t 202201010000 "$theme/$source"
    assert_contains "$(run_with_cache)" "$expected" "after a change of $source"
  done

  # Neovim does not use an empty file either.
  : >"$colors/ayu_dark.lua"
  assert_contains "$(run_with_cache)" "Generated: 1, up to date: 1"
}

# Neovim falls back to generating the file itself, so this does not fail the run.
test_a_colorscheme_that_cannot_be_generated_is_named() {
  command -v jq >/dev/null 2>&1 || { skip "jq is not installed"; return }
  fresh_home broken_colorscheme
  two_colorschemes
  rm "$REPLY/src/theme/ayu/dark/colors.json"
  local output
  output=$(run_with_cache)
  assert_success $?
  assert_contains "$output" "Generated: 1, up to date: 0, failed: 1"
  assert_contains "$output" "ayu dark"
  assert_contains "$output" "colors.json not found"
}

run_test_functions
rm -rf "$TEST_TMP_DIR/symlinks"
run_tests
