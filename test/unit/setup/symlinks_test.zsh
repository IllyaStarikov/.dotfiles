#!/usr/bin/env zsh
# Tests for src/setup/symlinks.sh, which links the configs into the home directory.
#
# The script moves and replaces files in HOME, so every test starts with
# fresh_home, which points HOME at an empty directory below TEST_TMP_DIR.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"

source "$TEST_DIR/lib/test_helpers.zsh"

readonly PRISTINE_PATH="$PATH"

# The links under test go to $HOME/.config, whatever the caller's environment says.
unset XDG_CONFIG_HOME

# With -f zsh does not read the ~/.zshenv that a first run has linked, which would
# do work of its own in HOME.
run_symlinks() {
  DOTFILES_SKIP_THEME_CACHE=1 zsh -f "$DOTFILES_DIR/src/setup/symlinks.sh" "$@" 2>&1 </dev/null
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
    ".config/clangd/config.yaml -> src/language/clangd_config.yaml"
    ".markdownlint.json -> src/language/markdownlint.json"
    ".ruff.toml -> src/language/ruff.toml"
    ".isort.cfg -> src/language/isort.cfg"
    ".config/black -> src/language/pyproject.toml"
  )
  [[ "$1" == Linux ]] && links+=(".config/i3/config -> src/i3_config")
  [[ -d "$DOTFILES_DIR/src/tmuxinator" ]] && links+=(".config/tmuxinator -> src/tmuxinator")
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
  output=$(run_symlinks --dry-run)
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
  mkdir -p "$HOME/.config" "$HOME/.local/bin"
  echo "mine" >"$HOME/.zshrc"
  ln -s /elsewhere/nvim "$HOME/.config/nvim"
  ln -s "$DOTFILES_DIR/src/git/gitconfig" "$HOME/.gitconfig"
  ln -s "$DOTFILES_DIR/src/language/pyproject.toml" "$HOME/pyproject.toml"
  ln -s "$DOTFILES_DIR/src/scripts/retired-script" "$HOME/.local/bin/retired-script"
  local before output
  before=$(snapshot_dir "$HOME")
  output=$(run_symlinks --dry-run)
  assert_success $?
  assert_contains "$output" "Would backup and replace: $HOME/.config/nvim"
  assert_not_contains "$output" "Would backup and replace: $HOME/.gitconfig"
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
  local copy="$TEST_TMP_DIR/symlinks/repo" output
  rm -rf "$copy"
  mkdir -p "$copy"
  cp -R "$DOTFILES_DIR/src" "$DOTFILES_DIR/config" "$copy/"
  rm "$copy/src/ripgreprc"
  output=$(DOTFILES_DIR="$copy" run_symlinks)
  assert_failure $?
  assert_contains "$output" "Source not found: $copy/src/ripgreprc"
  assert_contains "$output" "Failed: 1"
  # Linked after ripgreprc.
  assert_equals "$(readlink "$HOME/.editorconfig")" "$copy/src/editorconfig"
  rm -rf "$copy"
}

# =============================================================================
# HOME must not look like a Python project
# =============================================================================

test_old_pyproject_link_is_removed() {
  fresh_home old_pyproject
  ln -s "$DOTFILES_DIR/src/language/pyproject.toml" "$HOME/pyproject.toml"
  run_symlinks >/dev/null
  assert_success $?
  [[ ! -L "$HOME/pyproject.toml" ]] || fail "the old link is still there"

  if command -v uv >/dev/null 2>&1; then
    mkdir -p "$HOME/project/deep"
    (cd "$HOME/project/deep" && uv run --offline --no-config python -c pass) >/dev/null 2>&1
    [[ ! -e "$HOME/.venv" && ! -e "$HOME/uv.lock" ]] || fail "uv treated HOME as a project"
  fi
}

test_other_pyproject_files_are_left_alone() {
  fresh_home own_pyproject
  echo "mine" >"$HOME/pyproject.toml"
  run_symlinks >/dev/null
  assert_equals "$(<"$HOME/pyproject.toml")" "mine"

  fresh_home foreign_pyproject
  ln -s /elsewhere/pyproject.toml "$HOME/pyproject.toml"
  run_symlinks >/dev/null
  assert_equals "$(readlink "$HOME/pyproject.toml")" "/elsewhere/pyproject.toml"
}

run_test_functions
rm -rf "$TEST_TMP_DIR/symlinks"
run_tests
