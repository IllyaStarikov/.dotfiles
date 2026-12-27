#!/usr/bin/env zsh
# Tests for src/setup/uninstall.sh, which deletes links and, with --full, the repo.
#
# Every test runs a copy of the repo's scripts from TEST_TMP_DIR in a private
# HOME. uninstall.sh takes the repo path from its own location and ignores the
# DOTFILES_DIR variable, so running the checkout's own script with --full would
# delete the checkout. run_uninstall refuses any path outside TEST_TMP_DIR.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

# A test that forgets new_home must not reach the caller's home.
export HOME="$TEST_TMP_DIR/home"
mkdir -p "$HOME"

readonly WORK="$TEST_TMP_DIR/uninstall"
readonly REPO="$WORK/dotfiles"
readonly PRISTINE_PATH="$PATH"
rm -rf "$WORK"
mkdir -p "$REPO"
cp -R "$DOTFILES_DIR/src" "$DOTFILES_DIR/config" "$REPO/"

# The scripts must load the copied library, not the checkout's.
unset DOTFILES XDG_CONFIG_HOME XDG_CACHE_HOME XDG_STATE_HOME
export DOTFILES_SKIP_THEME_CACHE=1
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

# Start with an empty private HOME.
new_home() {
  export HOME="$WORK/home"
  export PATH="$PRISTINE_PATH"
  rm -rf "$HOME"
  mkdir -p "$HOME"
}

# Usage: write_file <path> <content>
write_file() {
  mkdir -p "${1:h}"
  print -r -- "$2" >"$1"
}

# With -f zsh does not read the ~/.zshenv that symlinks.sh links, which would do
# work of its own in HOME.
run_symlinks() {
  zsh -f "$REPO/src/setup/symlinks.sh" "$@" 2>&1 </dev/null
}

# Usage: run_uninstall <repo copy> [options]
run_uninstall() {
  local repo="$1"
  shift
  if [[ "$repo" != "$WORK"/* || "${repo:A}" == "${DOTFILES_DIR:A}" ]]; then
    print -r -- "refusing to run uninstall.sh from $repo"
    return 99
  fi
  zsh -f "$repo/src/setup/uninstall.sh" "$@" 2>&1 </dev/null
}

# One line for each entry under HOME: links with their target, files with a checksum.
snapshot_home() {
  local entry
  for entry in "$HOME"/**/*(DN); do
    if [[ -L "$entry" ]]; then
      print -r -- "$entry -> $(readlink "$entry")"
    elif [[ -f "$entry" ]]; then
      print -r -- "$entry $(cksum <"$entry")"
    else
      print -r -- "$entry"
    fi
  done
}

# Every link under HOME that points into a repo copy.
repo_links() {
  local entry
  for entry in "$HOME"/**/*(DN@); do
    [[ "$(readlink "$entry")" == "$REPO"/* ]] && print -r -- "$entry"
  done
  return 0
}

# Make a clean git repo at $WORK/<name>, with every commit pushed to a local
# bare remote. The path is left in REPLY.
new_pushed_repo() {
  REPLY="$WORK/$1"
  rm -rf "$REPLY" "$REPLY.git"
  mkdir -p "$REPLY/src"
  cp -R "$REPO/src/setup" "$REPO/src/lib" "$REPLY/src/"
  print -r -- ".dotfiles.private" >"$REPLY/.gitignore"
  git init -q --bare "$REPLY.git"
  git -C "$REPLY" init -q
  git -C "$REPLY" add -A
  git -C "$REPLY" commit -qm initial
  git -C "$REPLY" remote add origin "$REPLY.git"
  git -C "$REPLY" push -q origin HEAD
  ln -s "$REPLY/src/setup" "$HOME/.zshrc"
}

# =============================================================================
# Options
# =============================================================================

test_help_lists_every_option() {
  new_home
  local output option
  output=$(run_uninstall "$REPO" --help)
  assert_success $? || return
  for option in --dry-run --restore --purge --full --yes --force --help; do
    assert_contains "$output" "$option"
  done
  assert_not_contains "$output" "set -uo"
}

test_unknown_option_changes_nothing() {
  new_home
  run_symlinks >/dev/null
  local before output
  before=$(snapshot_home)
  output=$(run_uninstall "$REPO" --no-such-option)
  assert_failure $?
  assert_equals "$(snapshot_home)" "$before"
}

# =============================================================================
# Removing links
# =============================================================================

test_dry_run_changes_nothing() {
  new_home
  write_file "$HOME/.zshrc" "original"
  run_symlinks >/dev/null
  local before output
  before=$(snapshot_home)
  output=$(run_uninstall "$REPO" --dry-run --restore)
  assert_success $?
  assert_contains "$output" "Would remove: $HOME/.zshrc"
  assert_contains "$output" "Would remove: $HOME/.config/nvim"
  assert_contains "$output" "Would restore: $HOME/.zshrc"
  assert_equals "$(snapshot_home)" "$before" "a dry run changed HOME"
}

test_removes_only_links_into_the_repo() {
  new_home
  run_symlinks >/dev/null
  write_file "$HOME/.keepme" "keep"
  rm "$HOME/.gitconfig" "$HOME/.config/kitty" "$HOME/.config/wezterm"
  write_file "$HOME/.gitconfig" "my own"
  ln -s /elsewhere/kitty "$HOME/.config/kitty"
  # A sibling directory whose name starts with the repo's name.
  ln -s "$REPO-other/wezterm" "$HOME/.config/wezterm"
  ln -s "$REPO-other/tool" "$HOME/.local/bin/other-tool"
  assert_not_empty "$(repo_links)" "symlinks.sh made no links"

  local output
  output=$(run_uninstall "$REPO")
  assert_success $?
  assert_empty "$(repo_links)" "links left behind"
  assert_equals "$(<"$HOME/.keepme")" "keep"
  assert_equals "$(<"$HOME/.gitconfig")" "my own"
  assert_equals "$(readlink "$HOME/.config/kitty")" "/elsewhere/kitty"
  assert_equals "$(readlink "$HOME/.config/wezterm")" "$REPO-other/wezterm"
  assert_equals "$(readlink "$HOME/.local/bin/other-tool")" "$REPO-other/tool"
  assert_contains "$output" "Not a symlink (skipping): $HOME/.gitconfig"
  assert_not_contains "$output" "Failed to"
  assert_directory_exists "$REPO/src/setup"
}

# A variable declared again inside a loop makes zsh print its value.
assert_no_debug_lines() {
  setopt local_options extended_glob
  local -a lines=(${(f)1})
  lines=(${(M)lines:#[a-z_]##=*})
  assert_empty "${(j:; :)lines}" "variables printed by zsh"
}

test_round_trip_leaves_no_links() {
  setopt local_options extended_glob
  local system output
  for system in Darwin Linux; do
    new_home
    mkdir -p "$WORK/bin-$system"
    print -r -- '#!/bin/sh'$'\n'"echo $system" >"$WORK/bin-$system/uname"
    chmod +x "$WORK/bin-$system/uname"
    export PATH="$WORK/bin-$system:$PRISTINE_PATH"
    run_symlinks >/dev/null
    [[ "$system" == Linux ]] && assert_symlink_exists "$HOME/.config/i3/config"
    output=$(run_uninstall "$REPO")
    assert_success $?
    assert_empty "$(repo_links)" "links left behind on $system"
    assert_not_contains "$output" "Failed to"
    assert_no_debug_lines "$output"
  done
  export PATH="$PRISTINE_PATH"
}

test_empty_bin_directory_does_not_stop_the_run() {
  new_home
  mkdir -p "$HOME/.local/bin" "$HOME/.config"
  # Found by the same search as the links in ~/.local/bin.
  ln -s "$REPO/src/tmuxinator" "$HOME/.config/tmuxinator"
  local output
  output=$(run_uninstall "$REPO" --dry-run)
  assert_success $?
  assert_contains "$output" "Would remove: $HOME/.config/tmuxinator"
  assert_contains "$output" "Uninstall Summary"
}

# Links that symlinks.sh no longer makes, whether they still resolve or not.
test_links_made_by_older_versions_are_removed() {
  new_home
  run_symlinks >/dev/null
  mkdir -p "$HOME/.config/nvim.bak"
  local -a old=(.scripts .shortcuts pyproject.toml .markdownlint.json .config/starship.toml
    .config/alacritty/alacritty.yml .config/nvim.bak/init.lua .local/bin/retired)
  local link output dry_output
  for link in "$old[@]"; do ln -s "$REPO/src/retired" "$HOME/$link"; done
  ln -sfn "$REPO/src/scripts" "$HOME/.scripts"
  ln -s /elsewhere/tool "$HOME/.foreign"
  # A link inside the repository, which ~/.config/nvim leads to.
  ln -s "$REPO/src/retired" "$REPO/src/neovim/planted"

  dry_output=$(run_uninstall "$REPO" --dry-run)
  output=$(run_uninstall "$REPO")
  assert_success $? "$output"
  assert_empty "$(repo_links)" "links left behind"
  assert_equals "$(readlink "$HOME/.foreign")" "/elsewhere/tool"
  assert_symlink_exists "$REPO/src/neovim/planted"
  rm "$REPO/src/neovim/planted"

  # The dry run announces the same links, each of them once.
  local announced removed
  announced="$(print -r -- "$dry_output" | sed -n 's/.*Would remove: \(.*\) -> .*/\1/p' | sort)"
  removed="$(print -r -- "$output" | sed -n 's/.*\] *Removed: //p; s/.*m Removed: //p' | sort)"
  assert_not_empty "$removed"
  assert_equals "$announced" "$removed" "links announced by --dry-run"
  assert_equals "$(grep -o 'Removed: [0-9]* symlinks' <<<"$dry_output")" \
    "Removed: $(print -r -- "$removed" | wc -l | tr -d ' ') symlinks"
}

test_failed_removal_is_reported() {
  (( EUID == 0 )) && { skip "root can write to a read-only directory"; return }
  new_home
  run_symlinks >/dev/null
  chmod 555 "$HOME"
  local output rc
  output=$(run_uninstall "$REPO")
  rc=$?
  chmod 755 "$HOME"
  assert_failure $rc
  assert_contains "$output" "Failed to remove: $HOME/.zshrc"
}

# =============================================================================
# Restoring backups
# =============================================================================

test_restore_round_trip() {
  setopt local_options extended_glob
  new_home
  local clangd_config="$HOME/.config/clangd/config.yaml"
  is_macos && clangd_config="$HOME/Library/Preferences/clangd/config.yaml"
  write_file "$HOME/.zshrc" "zsh"
  write_file "$HOME/.gitconfig" "git"
  write_file "$clangd_config" "clangd"
  write_file "$HOME/.config/nvim/init.lua" "nvim"
  write_file "$HOME/.local/bin/theme" "script"
  ln -s /elsewhere/kitty "$HOME/.config/kitty"
  run_symlinks >/dev/null
  assert_symlink_exists "$HOME/.zshrc"

  local output
  output=$(run_uninstall "$REPO" --restore)
  assert_success $?
  assert_equals "$(<"$HOME/.zshrc")" "zsh"
  assert_equals "$(<"$HOME/.gitconfig")" "git"
  assert_equals "$(<"$clangd_config")" "clangd"
  assert_equals "$(<"$HOME/.config/nvim/init.lua")" "nvim"
  assert_equals "$(<"$HOME/.local/bin/theme")" "script"
  assert_equals "$(readlink "$HOME/.config/kitty")" "/elsewhere/kitty"
  assert_empty "$(repo_links)"
  assert_contains "$output" "Restored: 6"
  assert_not_contains "$output" "Failed to"
  assert_no_debug_lines "$output"

  # On macOS the clangd config is in ~/Library.
  local -a stray=("$HOME"/^(.*|Library)(N) "$HOME"/.manifest(N))
  assert_empty "${stray[*]}" "restored to the wrong place"
}

test_restore_with_only_one_dotfile_backed_up() {
  new_home
  write_file "$HOME/.zshrc" "zsh"
  run_symlinks >/dev/null
  local output
  output=$(run_uninstall "$REPO" --restore)
  assert_success $?
  assert_equals "$(<"$HOME/.zshrc")" "zsh"
  assert_contains "$output" "Restored: 1"
}

test_restore_outside_home() {
  new_home
  export XDG_CONFIG_HOME="$WORK/xdg"
  write_file "$XDG_CONFIG_HOME/black" "black"
  run_symlinks >/dev/null
  assert_equals "$(readlink "$XDG_CONFIG_HOME/black")" "$REPO/src/language/pyproject.toml"
  run_uninstall "$REPO" --restore >/dev/null
  assert_success $?
  assert_equals "$(<"$XDG_CONFIG_HOME/black")" "black"
  rm -rf "$XDG_CONFIG_HOME"
  unset XDG_CONFIG_HOME
}

# Two runs back up different files, so no single backup directory is complete.
test_restore_combines_backups_and_prefers_the_newest() {
  new_home
  write_file "$HOME/.zshrc" "old zsh"
  write_file "$HOME/.tmux.conf" "tmux"
  run_symlinks >/dev/null
  rm "$HOME/.zshrc"
  write_file "$HOME/.zshrc" "new zsh"
  run_symlinks >/dev/null
  run_uninstall "$REPO" --restore >/dev/null
  assert_success $?
  assert_equals "$(<"$HOME/.zshrc")" "new zsh"
  assert_equals "$(<"$HOME/.tmux.conf")" "tmux"
}

# Backups made before paths were recorded hold every entry under its base name.
test_restore_reads_flat_backups() {
  new_home
  local old="$HOME/.dotfiles.backups/20250101_000000"
  local new="$HOME/.dotfiles.backups/20250102_000000"
  write_file "$old/.zshrc" "zsh"
  write_file "$old/nvim/init.lua" "nvim"
  write_file "$old/alacritty.toml" "alacritty"
  write_file "$old/config.yaml" "clangd"
  write_file "$old/config" "i3"
  write_file "$old/fixy" "script"
  write_file "$old/mystery" "unknown"
  write_file "$new/nvim-symlink-target-20250102_000000.txt" "/elsewhere/nvim"
  # A link into the repo is no original: the older .zshrc is the one to restore.
  ln -s "$REPO/src/zsh/zshrc" "$new/.zshrc"

  local output
  output=$(run_uninstall "$REPO" --restore)
  assert_success $?
  assert_equals "$(<"$HOME/.zshrc")" "zsh"
  assert_equals "$(<"$HOME/.config/nvim/init.lua")" "nvim"
  assert_equals "$(<"$HOME/.config/alacritty/alacritty.toml")" "alacritty"
  assert_equals "$(<"$HOME/.config/clangd/config.yaml")" "clangd"
  assert_equals "$(<"$HOME/.config/i3/config")" "i3"
  assert_equals "$(<"$HOME/.local/bin/fixy")" "script"
  assert_contains "$output" "$old/mystery" "an entry it cannot place must be named"
  local -a stray=("$HOME"/*(N))
  assert_empty "${stray[*]}" "restored to the wrong place"
}

test_restore_never_overwrites() {
  new_home
  write_file "$HOME/.config/nvim/init.lua" "backed up"
  run_symlinks >/dev/null
  rm "$HOME/.config/nvim"
  write_file "$HOME/.config/nvim/init.lua" "newer"
  local output
  output=$(run_uninstall "$REPO" --restore)
  assert_success $?
  assert_equals "$(<"$HOME/.config/nvim/init.lua")" "newer"
  [[ ! -e "$HOME/.config/nvim/nvim" ]] || fail "the backup was nested into the existing directory"
  assert_contains "$output" "Already exists, not restored: $HOME/.config/nvim"
}

test_failed_restore_is_reported() {
  (( EUID == 0 )) && { skip "root can read any file"; return }
  new_home
  write_file "$HOME/.zshrc" "zsh"
  run_symlinks >/dev/null
  local -a saved=("$HOME"/.dotfiles.backups/*/.zshrc)
  chmod 000 "$saved[1]"
  local output rc
  output=$(run_uninstall "$REPO" --restore)
  rc=$?
  chmod 600 "$saved[1]"
  assert_failure $rc
  assert_contains "$output" "Failed to restore: $HOME/.zshrc"
}

# =============================================================================
# Generated files
# =============================================================================

# Create what the theme switcher, the shell and the setup scripts generate. The
# paths are left in the array GENERATED.
write_generated_files() {
  local file
  GENERATED=("$HOME"/.config/{starship.toml,alacritty/theme.toml,tmux/theme.conf}
    "$HOME/.config/theme/current-theme.sh" "$HOME"/.cache/{theme,zsh,nvim/colors}
    "$HOME/.local/state/dotfiles"
    "$HOME"/.dotfiles-{cleanup,theme}-backups "$HOME/.dotfiles-setup-20260101_000000.log")
  for file in "$GENERATED[@]"; do
    case "$file" in
      *.cache/* | *-backups | */state/dotfiles) write_file "$file/content" "generated" ;;
      */current-theme.sh) write_file "$file" 'export MACOS_THEME="tokyonight_moon"' ;;
      *) write_file "$file" $'# Colors\n# Generated from template - do not edit directly' ;;
    esac
  done
}

test_generated_files_are_named_and_kept() {
  new_home
  write_generated_files
  local file output before
  before=$(snapshot_home)
  output=$(run_uninstall "$REPO")
  assert_success $?
  assert_contains "$output" "Left in place"
  for file in "$GENERATED[@]"; do
    assert_contains "${output#*Left in place}" "$file"
  done
  assert_contains "$output" "--purge"
  assert_equals "$(snapshot_home)" "$before"
}

test_nothing_is_said_when_nothing_was_generated() {
  new_home
  assert_not_contains "$(run_uninstall "$REPO")" "Left in place"
}

# Older versions of install.sh left one log in the home directory for each run.
test_many_setup_logs_take_one_line() {
  new_home
  write_file "$HOME/.dotfiles-setup-20260101_000000.log" "log"
  write_file "$HOME/.dotfiles-setup-20260102_000000.log" "log"
  local output
  output=$(run_uninstall "$REPO")
  assert_contains "$output" "$HOME/.dotfiles-setup-*.log (2 files)"
  assert_not_contains "$output" "20260101"
  output=$(run_uninstall "$REPO" --purge)
  assert_empty "$(snapshot_home)"
}

test_purge_deletes_only_generated_files() {
  new_home
  write_generated_files
  local -a kept=("$HOME/.dotfiles.backups/20260101_000000/.zshrc" "$HOME/.config/tmux/mine.conf"
    "$HOME/.config/alacritty/alacritty.toml" "$HOME/.cache/nvim/luac/x" "$HOME/.zcompdump"
    "$HOME/.local/state/nvim/shada/main.shada")
  local file output before
  for file in "$kept[@]"; do write_file "$file" "mine"; done

  before=$(snapshot_home)
  output=$(run_uninstall "$REPO" --purge --dry-run)
  assert_success $?
  for file in "$GENERATED[@]"; do assert_contains "$output" "Would delete: $file"; done
  assert_equals "$(snapshot_home)" "$before" "a dry run changed HOME"

  output=$(run_uninstall "$REPO" --purge)
  assert_success $?
  for file in "$GENERATED[@]"; do
    [[ ! -e "$file" ]] || fail "$file still exists"
  done
  for file in "$kept[@]"; do assert_file_exists "$file"; done
  assert_not_contains "$output" "Left in place"
}

test_purge_follows_xdg_state_home() {
  new_home
  local -x XDG_STATE_HOME="$HOME/state"
  local log="$XDG_STATE_HOME/dotfiles/setup-20260101_000000.log"
  write_file "$log" "log"
  assert_contains "$(run_uninstall "$REPO")" "$XDG_STATE_HOME/dotfiles"
  assert_file_exists "$log"
  run_uninstall "$REPO" --purge >/dev/null
  [[ ! -e "$XDG_STATE_HOME/dotfiles" ]] || fail "the logs are still there"
}

# The directory of the logs has a name that people also give to the repository, and --purge
# does not look for unsaved work.
test_purge_keeps_a_repo_in_the_place_of_the_logs() {
  local place
  for place in dotfiles dotfiles/checkout; do
    new_home
    local repo="$HOME/.local/state/$place"
    mkdir -p "$repo/src"
    cp -R "$REPO/src/setup" "$REPO/src/lib" "$repo/src/"
    assert_not_contains "$(run_uninstall "$repo" --purge --dry-run)" "Would delete" "$place"
    run_uninstall "$repo" --purge >/dev/null
    assert_success $? "$place"
    assert_file_exists "$repo/src/setup/uninstall.sh" "$place was deleted"
  done
}

# Files with the same names that the theme switcher did not write.
test_purge_keeps_hand_written_configs() {
  new_home
  local file output
  local -a mine=("$HOME"/.config/{starship.toml,alacritty/theme.toml,tmux/theme.conf})
  for file in "$mine[@]"; do write_file "$file" "mine"; done
  output=$(run_uninstall "$REPO" --purge)
  assert_success $?
  for file in "$mine[@]"; do
    assert_equals "$(cat "$file" 2>&1)" "mine"
    assert_not_contains "$output" "$file"
  done
}

# What a link into the repository leads to is part of the repository.
test_purge_deletes_nothing_in_the_repo() {
  new_home
  mkdir -p "$HOME/.config" "$REPO/src/alacritty"
  write_file "$REPO/src/alacritty/theme.toml" "# Generated from template"
  ln -s "$REPO/src/alacritty" "$HOME/.config/alacritty"
  assert_not_contains "$(run_uninstall "$REPO" --purge --dry-run)" "Would delete"
  run_uninstall "$REPO" --purge >/dev/null
  assert_file_exists "$REPO/src/alacritty/theme.toml"
  rm -r "$REPO/src/alacritty"
}

# The generated starship.toml is in the way of the one that was backed up.
test_purge_makes_room_for_restore() {
  new_home
  write_generated_files
  write_file "$HOME/.dotfiles.backups/20260101_000000/starship.toml" "original"
  assert_contains "$(run_uninstall "$REPO" --purge --restore --dry-run)" \
    "Would restore: $HOME/.config/starship.toml"
  run_uninstall "$REPO" --purge --restore >/dev/null
  assert_success $?
  assert_equals "$(<"$HOME/.config/starship.toml")" "original"
}

# =============================================================================
# --full
# =============================================================================

# Usage: assert_full_refused <repo copy> <text the refusal must contain> [options]
assert_full_refused() {
  local repo="$1" reason="$2" output
  shift 2
  output=$(run_uninstall "$repo" --full "$@")
  assert_failure $? "--full $* should have refused"
  assert_contains "$output" "$reason"
  assert_directory_exists "$repo/src/setup"
  assert_symlink_exists "$HOME/.zshrc" "a refusal must leave the links alone"
}

test_full_refuses_when_work_would_be_lost() {
  new_home
  new_pushed_repo full
  local repo="$REPLY"

  print change >"$repo/untracked-file"
  assert_full_refused "$repo" "untracked-file" --yes
  git -C "$repo" add untracked-file
  git -C "$repo" stash -q
  assert_full_refused "$repo" "stash@{0}" --yes
  git -C "$repo" stash drop -q
  git -C "$repo" commit -q --allow-empty -m "never pushed"
  assert_full_refused "$repo" "never pushed" --yes
}

test_full_refuses_when_another_branch_was_never_pushed() {
  new_home
  new_pushed_repo full
  git -C "$REPLY" checkout -q -b side
  git -C "$REPLY" commit -q --allow-empty -m "only on side"
  git -C "$REPLY" checkout -q -
  assert_full_refused "$REPLY" "only on side" --yes
}

test_full_refuses_when_a_detached_commit_would_be_lost() {
  new_home
  new_pushed_repo full
  git -C "$REPLY" checkout -q --detach
  git -C "$REPLY" commit -q --allow-empty -m "on no branch"
  assert_full_refused "$REPLY" "on no branch" --yes
}

test_full_checks_the_nested_private_repo() {
  new_home
  new_pushed_repo full
  local repo="$REPLY"
  git init -q "$repo/.dotfiles.private"
  git -C "$repo/.dotfiles.private" commit -q --allow-empty -m "private work"
  assert_full_refused "$repo" "private work" --yes
}

test_full_refuses_when_git_cannot_check() {
  new_home
  new_pushed_repo full
  rm -rf "$REPLY/.git"
  assert_full_refused "$REPLY" "not a git checkout" --yes
}

test_full_needs_confirmation() {
  new_home
  new_pushed_repo full
  assert_full_refused "$REPLY" "--yes"
}

test_full_dry_run_reports_and_keeps_everything() {
  new_home
  new_pushed_repo full
  print change >"$REPLY/untracked-file"
  local before output
  before=$(snapshot_home)
  output=$(run_uninstall "$REPLY" --full --dry-run)
  assert_success $?
  assert_contains "$output" "untracked-file"
  assert_contains "$output" "Would remove directory: $REPLY"
  assert_file_exists "$REPLY/untracked-file"
  assert_equals "$(snapshot_home)" "$before"
}

test_full_removes_only_the_repo() {
  new_home
  new_pushed_repo full
  mkdir -p "$REPLY-other"
  run_uninstall "$REPLY" --full --yes >/dev/null
  assert_success $?
  [[ ! -e "$REPLY" ]] || fail "$REPLY still exists"
  [[ ! -L "$HOME/.zshrc" ]] || fail "the link into the removed repo is still there"
  assert_directory_exists "$REPLY-other"
  assert_directory_exists "$REPLY.git"
}

# The link would be left pointing at nothing.
test_full_keeps_the_repo_when_a_link_cannot_be_removed() {
  (( EUID == 0 )) && { skip "root can write to a read-only directory"; return }
  new_home
  new_pushed_repo full
  chmod 555 "$HOME"
  local output rc
  output=$(run_uninstall "$REPLY" --full --yes)
  rc=$?
  chmod 755 "$HOME"
  assert_failure "$rc"
  assert_contains "$output" "Failed to remove: $HOME/.zshrc"
  assert_file_exists "$REPLY/src/setup/uninstall.sh" "the repository was deleted"
}

test_full_force_accepts_the_loss() {
  new_home
  new_pushed_repo full
  print change >"$REPLY/untracked-file"
  run_uninstall "$REPLY" --full --force --yes >/dev/null
  assert_success $?
  [[ ! -e "$REPLY" ]] || fail "$REPLY still exists"
}

# Run --full in a pseudo-terminal and type <answer> at its prompt.
# Usage: full_with_answer <repo copy> <answer>   (output is left in REPLY)
full_with_answer() {
  local repo="$1" answer="$2" chunk
  local deadline=$((SECONDS + 20)) sent=false
  REPLY=""
  [[ "$repo" == "$WORK"/* ]] || return 99
  zpty -b full "zsh -f ${(q)repo}/src/setup/uninstall.sh --full"
  while (( SECONDS < deadline )); do
    if zpty -r -t full chunk; then
      REPLY+="$chunk"
    elif ! zpty -t full; then
      break
    else
      zselect -t 2
    fi
    if ! $sent && [[ "$REPLY" == *"Type "*": "* ]]; then
      zpty -w full "$answer"
      sent=true
    fi
  done
  zpty -d full
  $sent
}

test_full_asks_for_the_directory_name_at_a_terminal() {
  if ! zmodload zsh/zpty 2>/dev/null || ! zmodload zsh/zselect 2>/dev/null; then
    skip "zsh was built without the zpty or zselect module"
    return
  fi
  new_home
  new_pushed_repo full
  local repo="$REPLY"
  full_with_answer "$repo" "y"
  assert_success $? "no prompt appeared"
  assert_directory_exists "$repo/src/setup" "an answer other than the name must not delete"
  assert_symlink_exists "$HOME/.zshrc"
  full_with_answer "$repo" "full"
  assert_success $? "no prompt appeared"
  [[ ! -e "$repo" ]] || fail "$repo still exists after the name was typed"
}

run_test_functions
rm -rf "$WORK"
run_tests
