#!/usr/bin/env zsh
# install.sh, executed in a sandbox where every command that could change the machine is a
# fake. See test/lib/install_sandbox.zsh.

source "${0:A:h:h:h}/lib/install_sandbox.zsh"

# ── Arguments ───────────────────────────────────────────────────────────────

test_unknown_or_unsupported_options_change_nothing() {
  local -a words
  local line offender before
  new_sandbox
  fake_brew
  before="$(tree_listing "$SB_HOME")"
  # Arguments, then the one the message must name
  for line in \
    '--core --dry-run|--dry-run' \
    '--dry-run --core|--dry-run' \
    '--dry-run|--dry-run' \
    '--skip-bew --core|--skip-bew' \
    '--core --skip-bew|--skip-bew' \
    'ful|ful'; do
    words=(${=line%%|*})
    offender="${line##*|}"
    run_install "${words[@]}"
    assert_equals "$RC" 2 "exit status of: $words"
    assert_contains "$OUT" "$offender" "message of: $words"
    assert_empty "$(calls)" "commands run by: $words"
    assert_equals "$(tree_listing "$SB_HOME")" "$before" "files in HOME after: $words"
  done
}

test_full_mode_has_a_flag() {
  new_sandbox
  in_sandbox zsh -f -c 'source "$1" --full; print -r -- "mode=$INSTALL_MODE"' \
    install "$SB_REPO/src/setup/install.sh"
  assert_contains "$OUT" "mode=full"
}

test_symlinks_dry_run_creates_no_links() {
  new_sandbox
  run_install --dry-run --symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "[DRY RUN] Would link"
  assert_not_contains "$OUT" "Setup complete"
  local -a links=("$SB_HOME"/*(DN@) "$SB_HOME"/.config/**/*(DN@) "$SB_HOME"/.local/**/*(DN@))
  assert_empty "$links" "a dry run created links"
  [[ ! -e "$SB_HOME/.local/state" ]] || fail "a dry run left a log"
}

# ── Log files ───────────────────────────────────────────────────────────────

test_the_log_is_not_in_the_home_directory() {
  local -a logs
  new_sandbox
  run_install --symlinks
  assert_equals "$RC" 0 "$OUT_END"
  logs=("$SB_HOME"/.local/state/dotfiles/setup-*.log(N))
  assert_equals "${#logs}" 1 "logs in the state directory"
  assert_contains "$OUT" "Log file: ${logs[1]}"
  assert_contains "$(install_log)" "Setup mode: symlinks"
  logs=("$SB_HOME"/*.log(DN))
  assert_empty "$logs" "logs in the home directory"

  in_sandbox env XDG_STATE_HOME="$SANDBOX/state" \
    zsh -f "$SB_REPO/src/setup/install.sh" --symlinks
  assert_equals "$RC" 0 "$OUT_END"
  logs=("$SANDBOX"/state/dotfiles/setup-*.log(N))
  assert_equals "${#logs}" 1 "logs in XDG_STATE_HOME"
}

test_only_the_last_ten_logs_are_kept() {
  local existing oldest dir
  local -a logs
  for existing oldest in 9 01 12 04; do
    new_sandbox
    dir="$SB_HOME/.local/state/dotfiles"
    mkdir -p "$dir"
    touch "$dir/other.log" "$dir"/setup-20200101_0000{01..$existing}.log
    # Loading the script is enough: main would only take longer
    in_sandbox zsh -f -c 'source "$1" --core; info "this run"' \
      install "$SB_REPO/src/setup/install.sh"
    assert_equals "$RC" 0 "$OUT_END"
    logs=("$dir"/setup-*.log(N:t))
    assert_equals "${#logs}" 10 "logs after a run with $existing older ones"
    assert_equals "${logs[1]}" "setup-20200101_0000$oldest.log" "the oldest log"
    assert_contains "$(cat "$dir/${logs[10]}")" "this run"
    assert_file_exists "$dir/other.log"
  done
}

# ── System detection ────────────────────────────────────────────────────────

test_a_system_without_hostname_gets_its_links() {
  new_sandbox
  rm "$SANDBOX/bin/hostname"
  run_install symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_equals "$(readlink "$SB_HOME/.zshrc")" "$SB_REPO/src/zsh/zshrc"
}

# ── Shell ───────────────────────────────────────────────────────────────────

# Decide what /etc/shells lists. Usage: fake_login_shells <grep exit status>
fake_login_shells() {
  fake grep "case \"\$*\" in */etc/shells) exit $1 ;; esac
    exec '$SANDBOX/tools/grep' \"\$@\""
}

test_login_shell_is_set_to_a_zsh_that_exists() {
  local os shell_path
  for os in macos apt; do
    new_sandbox
    fake chsh
    fake dscl
    fake_login_shells 0
    run_install_code $os full 'SHELL=/bin/bash; : >"'$SB_CALLS'"; setup_shell'
    assert_equals "$RC" 0 "$OUT_END"
    shell_path="$(calls | sed -n 's/^chsh -s //p')"
    assert_file_executable "${shell_path:-none}" "$os"
    assert_not_contains "$(calls)" "dscl" "$os"
    assert_not_contains "$(calls)" "sudo" "$os"
  done
}

test_login_shell_problems_do_not_stop_the_setup() {
  local shell_setup
  for shell_setup in 'SHELL=/bin/bash' 'unset SHELL'; do
    new_sandbox
    fake chsh 'exit 1'
    fake_login_shells 0
    run_install_code apt full "$shell_setup; setup_shell; echo still-running"
    assert_contains "$OUT" "still-running" "$shell_setup"
    assert_contains "$OUT" "chsh -s $SANDBOX/tools/zsh" "$shell_setup"
  done
}

test_unlisted_zsh_is_not_made_the_login_shell() {
  new_sandbox
  fake chsh
  fake_login_shells 1
  run_install_code apt full 'SHELL=/bin/bash; setup_shell; echo still-running'
  assert_contains "$OUT" "still-running"
  assert_contains "$OUT" "not listed in /etc/shells"
  assert_not_contains "$(calls)" "chsh"
}

test_zinit_is_left_to_zshrc() {
  new_sandbox
  run_install_code macos full '
    export ZINIT_HOME="$HOME/.local/share/zinit/zinit.git"
    setup_shell'
  assert_equals "$RC" 0 "$OUT_END"
  assert_not_contains "$(calls)" "curl"
  [[ ! -e "$SB_HOME/.zshrc" ]] || fail "setup_shell wrote ~/.zshrc"
  [[ ! -e "$SB_HOME/.local/share/zinit" ]] || fail "setup_shell created Zinit's directory"
}

# ── Symlinks ────────────────────────────────────────────────────────────────

# The other steps do not need every link, but a setup without one has not done its job.
test_a_link_that_cannot_be_made_fails_the_setup_at_its_end() {
  local mode
  for mode in full core symlinks; do
    new_sandbox
    rm "$SB_REPO/src/tmux.conf"
    run_install_code macos $mode 'setup_macos() { :; }; setup_shell() { :; }
      setup_python() { :; }; setup_go_tools() { :; }; setup_ruby_tools() { :; }
      setup_node() { :; }; setup_neovim() { echo later-step; }
      SKIP_BREW_PACKAGES=true; main'
    assert_equals "$RC" 1 "$mode: $OUT_END"
    assert_contains "$OUT" "Source not found: $SB_REPO/src/tmux.conf" "$mode"
    assert_contains "$OUT" "Setup finished with failures (1): symlinks" "$mode"
    assert_not_contains "$OUT" "Symlinks created" "$mode"
    assert_equals "$(readlink "$SB_HOME/.zshrc")" "$SB_REPO/src/zsh/zshrc" "$mode"
    [[ $mode != full ]] || assert_contains "$OUT" "later-step"
  done
}

# Linking installs nothing, so it also works on a distribution whose packages install.sh cannot
# install, with or without glibc.
test_links_need_no_package_manager() {
  local system
  for system in linux-gnu linux-musl; do
    new_sandbox
    in_sandbox zsh -f -c \
      "OSTYPE=$system; source '$SB_REPO/src/setup/install.sh' --symlinks; main"
    assert_equals "$RC" 0 "$system: $OUT_END"
    assert_contains "$OUT" "Setup complete" "$system"
    assert_equals "$(readlink "$SB_HOME/.zshrc")" "$SB_REPO/src/zsh/zshrc" "$system"
  done
}

test_a_dry_run_fails_when_a_link_could_not_be_made() {
  new_sandbox
  rm "$SB_REPO/src/tmux.conf"
  run_install --symlinks --dry-run
  assert_equals "$RC" 1 "$OUT_END"
  assert_contains "$OUT" "Source not found: $SB_REPO/src/tmux.conf"
  assert_contains "$OUT" "Dry run: no links were created"
}

# ── Neovim plugins ──────────────────────────────────────────────────────────

test_neovim_plugins_come_from_the_lockfile() {
  new_sandbox
  fake nvim
  run_install_code macos full setup_neovim
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$(calls)" "Lazy! restore"
  assert_not_contains "$(calls)" "sync"
  assert_contains "$OUT" "Neovim configured"
}

test_neovim_plugin_failures_are_reported() {
  local problem body
  for problem body in \
    restore 'case "$*" in *restore*) exit 1 ;; esac' \
    missing 'case "$*" in *cquit*) echo "missing plugins: x" >&2; exit 1 ;; esac'; do
    new_sandbox
    fake nvim "$body"
    run_install_code macos full 'setup_neovim; echo still-running'
    assert_contains "$OUT" "Some Neovim plugins were not installed" "$problem"
    assert_not_contains "$OUT" "Neovim configured" "$problem"
    assert_contains "$OUT" "still-running" "$problem"
  done
  assert_contains "$(install_log)" "missing plugins: x"
}

test_neovim_setup_without_nvim_is_a_warning() {
  new_sandbox
  run_install_code macos full 'setup_neovim; echo still-running'
  assert_contains "$OUT" "nvim is not on PATH"
  assert_not_contains "$OUT" "Neovim configured"
  assert_contains "$OUT" "still-running"
}

test_neovim_setup_leaves_the_lockfile_as_it_was() {
  new_sandbox
  local lockfile="$SB_REPO/src/neovim/lazy-lock.json"
  fake nvim "echo '{}' >'$lockfile'"
  run_install_code macos full setup_neovim
  cmp -s "$lockfile" "$DOTFILES_DIR/src/neovim/lazy-lock.json" \
    || fail "setup_neovim changed lazy-lock.json"
}

# The check that decides whether plugins are missing, run by a real Neovim with a stub
# lazy.nvim, because the fakes above only show what its exit status leads to.
test_missing_plugin_check_in_neovim() {
  if ! command -v nvim &>/dev/null; then
    skip "nvim is not installed"
    return
  fi
  local state expected real_nvim="$(whence -p nvim)"
  for state expected in true 0 false 1 none 1; do
    new_sandbox
    fake nvim 'for arg; do case "$arg" in *cquit*) printf %s "$arg" >"$HOME/check" ;; esac; done'
    run_install_code macos full setup_neovim
    mkdir -p "$SANDBOX/rtp/lua"
    [[ "$state" == none ]] || print -r -- "return { plugins = function() return {
      { name = 'local' , _ = { installed = false } },
      { name = 'remote', url = 'https://example.invalid', _ = { installed = $state } },
    } end }" >"$SANDBOX/rtp/lua/lazy.lua"
    RC=0
    OUT="$(env HOME="$SB_HOME" TMPDIR="$SANDBOX/tmp" XDG_STATE_HOME="$SANDBOX/tmp" \
      "$real_nvim" -i NONE --headless \
      --clean --cmd "set rtp^=$SANDBOX/rtp" "$(cat "$SB_HOME/check")" +qa 2>&1)" || RC=$?
    assert_equals "$RC" "$expected" "installed: $state; $OUT"
  done
  assert_contains "$OUT" "lazy"
}

# ── Git hook ────────────────────────────────────────────────────────────────

test_a_hook_without_a_usable_gitleaks_is_announced() {
  local present
  for present in usable too-old missing; do
    new_sandbox
    case $present in
      usable) fake gitleaks ;;
      too-old) fake gitleaks '[ "$1" != git ]' ;;
    esac
    # Only the steps from the hook on are of interest
    run_install_code macos full 'setup_macos() { :; }; setup_shell() { :; }
      create_symlinks() { :; }; setup_python() { :; }; setup_go_tools() { :; }
      setup_ruby_tools() { :; }; setup_node() { :; }; setup_neovim() { :; }; main'
    assert_equals "$RC" 0 "$present: $OUT_END"
    if [[ $present == usable ]]; then
      assert_not_contains "$OUT" "Commits here will be rejected" "$present"
    else
      assert_contains "$OUT" "Commits here will be rejected until gitleaks 8.19" "$present"
    fi
  done
}

# ── Next steps ──────────────────────────────────────────────────────────────

test_next_steps_mention_the_private_setup_only_if_present() {
  new_sandbox
  run_install symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "Setup complete"
  assert_not_contains "$OUT" ".dotfiles.private/bin/setup"

  mkdir -p "$SB_REPO/.dotfiles.private/bin"
  print -r -- $'#!/bin/sh\ntouch "$HOME/private-setup-ran"' \
    >"$SB_REPO/.dotfiles.private/bin/setup"
  chmod +x "$SB_REPO/.dotfiles.private/bin/setup"
  run_install symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" ".dotfiles.private/bin/setup"
  [[ ! -e "$SB_HOME/private-setup-ran" ]] || fail "install.sh ran the private setup"
}

test_next_steps_mention_the_theme_until_one_is_set() {
  new_sandbox
  run_install symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_contains "$OUT" "  2. Run: theme"
  assert_contains "$OUT" "  3. Run: nvim"

  mkdir -p "$SB_HOME/.config/theme"
  echo 'export MACOS_THEME=nord' >"$SB_HOME/.config/theme/current-theme.sh"
  run_install symlinks
  assert_equals "$RC" 0 "$OUT_END"
  assert_not_contains "$OUT" "Run: theme"
  assert_contains "$OUT" "  2. Run: nvim"
}

run_test_functions
run_tests
