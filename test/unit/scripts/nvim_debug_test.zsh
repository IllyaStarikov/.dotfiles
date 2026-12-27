#!/usr/bin/env zsh
# Behavioral tests for nvim-debug: run it with a private HOME and look at its
# output, its exit status and the files it leaves.

# Set up test environment
source "${0:A:h:h:h}/lib/test_helpers.zsh"

describe "nvim-debug script behavioral tests"

setup_test
NVIM_DEBUG="$DOTFILES_DIR/src/scripts/nvim-debug"
WORK="$TEST_TMP_DIR/nvim-debug"
STATE="$WORK/state"
PRIVATE="$WORK/home/.dotfiles/.dotfiles.private"
mkdir -p "$WORK/home" "$WORK/bin" "$WORK/tmp" "$STATE"

# Run nvim-debug with nothing from the user's environment. $WORK/bin holds the
# stand-in for nvim; the rest of PATH has no timeout command on macOS, and is
# NVIM_DEBUG_PATH when that is set.
# Sets OUT (stdout and stderr) and RC.
nvim_debug() {
  env -i HOME="$WORK/home" ZDOTDIR="$WORK/home" TMPDIR="$WORK/tmp" \
    XDG_STATE_HOME="$STATE" XDG_CACHE_HOME="$WORK/cache" XDG_DATA_HOME="$WORK/share" \
    PATH="$WORK/bin:${NVIM_DEBUG_PATH:-/usr/bin:/bin}" \
    "$NVIM_DEBUG" "$@" >"$WORK/out" 2>&1 </dev/null
  RC=$?
  OUT="$(<$WORK/out)"
}

# Make `nvim` a real Neovim without the user's config, which would try to
# install its plugins in this empty HOME. It gets the arguments of nvim-debug
# except for "-u <init file>", and the options given here.
# Usage: use_clean_nvim [option]...
use_clean_nvim() {
  print -r -- "#!/usr/bin/env zsh
local i=\${@[(ie)-u]}
(( i <= \$# )) && argv[i,i+1]=()
exec ${(q)commands[nvim]} --clean -i NONE ${(j: :)${(@qq)@}} \"\$@\"" >"$WORK/bin/nvim"
  chmod +x "$WORK/bin/nvim"
}

# Make `nvim` a script. Usage: use_fake_nvim <shell code>
use_fake_nvim() {
  print -r -- "#!/bin/sh
$1" >"$WORK/bin/nvim"
  chmod +x "$WORK/bin/nvim"
}

need_nvim() {
  (( $+commands[nvim] )) && return
  skip "nvim is not installed"
  return 77
}

test_check_reads_the_private_repo() {
  mkdir -p "$PRIVATE"/{bin,lib,neovim}
  print -r -- '#!/bin/sh
echo some-machine' >"$PRIVATE/bin/check-machine"
  chmod +x "$PRIVATE/bin/check-machine"
  touch "$PRIVATE"/lib/{machine-detection,lsp-override}.lua "$PRIVATE/neovim/init.lua"

  nvim_debug --check
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "Detected machine type:"
  assert_contains "$OUT" "some-machine"
  assert_not_contains "$OUT" "not found"

  rm -r "$PRIVATE"/*
  nvim_debug --check
  assert_equals "$(grep -c "not found" "$WORK/out")" 4 "Every missing file should be reported"
}

# Arch Linux does not install a hostname command.
test_check_names_the_computer_without_a_hostname_command() {
  local tools="$WORK/no-hostname"
  mkdir -p "$tools"
  ln -sf /usr/bin/* /bin/* "$tools/" 2>/dev/null
  ln -sf "$(whence -p zsh)" "$tools/zsh"
  rm -f "$tools/hostname"

  local NVIM_DEBUG_PATH="$tools"
  nvim_debug --check
  assert_equals "$RC" 0 "$OUT"
  assert_not_contains "$OUT" "command not found"
  assert_match "$OUT" "Hostname:[^ ]* $(uname -n)"$'\n'
  assert_match "$OUT" "Domain:[^ ]* unknown"$'\n'
}

test_startup_report() {
  need_nvim || return
  use_clean_nvim
  nvim_debug --test
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "Global variables:"
  assert_contains "$OUT" "work_profile: nil" "Variables that are not set should be listed too"
  assert_contains "$OUT" "Active LSP clients: 0"
  assert_not_contains "$OUT" "E492"
}

test_startup_report_loads_the_detection_module() {
  need_nvim || return
  mkdir -p "$PRIVATE/lib"
  print 'return { get_machine_type = function() return "some-machine" end }' \
    >"$PRIVATE/lib/machine-detection.lua"
  use_clean_nvim
  nvim_debug --test
  assert_contains "$OUT" "Machine type: some-machine"
}

test_lsp_report_lists_the_enabled_servers() {
  need_nvim || return
  use_clean_nvim --cmd 'lua vim.lsp.config("probe_on", { cmd = { "x" }, filetypes = { "x" } })' \
    --cmd 'lua vim.lsp.config("probe_off", { cmd = { "x" }, filetypes = { "x" } })' \
    --cmd 'lua vim.lsp.enable("probe_on")'
  nvim_debug --lsp
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "Active LSP clients"
  assert_contains "$OUT" "  - probe_on"
  assert_not_contains "$OUT" "probe_off"
  assert_not_contains "$OUT" "E492"
}

test_error_in_a_report_ends_neovim() {
  need_nvim || return
  use_clean_nvim --cmd 'lua vim.lsp.get_clients = function() error("probe failed") end'
  local flag
  for flag in --test --lsp; do
    nvim_debug "$flag"
    assert_failure "$RC" "$flag"
    assert_contains "$OUT" "probe failed" "$flag"
    assert_not_contains "$OUT" "did not finish" "$flag should not wait for the time limit"
  done
}

test_neovim_status_is_returned() {
  use_fake_nvim 'exit 3'
  local flag
  for flag in --test --lsp; do
    nvim_debug "$flag"
    assert_equals "$RC" 3 "$flag"
  done
}

test_reports_leave_no_temporary_files() {
  use_fake_nvim 'exit 0'
  rm -rf "$WORK/tmp"/*(N)
  nvim_debug --test
  nvim_debug --lsp
  assert_empty "$(ls -A "$WORK/tmp")"
}

test_logs_prefers_the_current_location() {
  rm -rf "$STATE/nvim"  # other tests start Neovim, which writes logs
  mkdir -p "$STATE/nvim/logs"
  print old-nvim >"$STATE/nvim/log"
  print old-lsp >"$STATE/nvim/lsp.log"
  nvim_debug --logs
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" old-nvim "The older location should be used when it is the only one"
  assert_contains "$OUT" old-lsp "The older location should be used when it is the only one"

  print new-nvim >"$STATE/nvim/logs/nvim.log"
  print new-lsp >"$STATE/nvim/logs/lsp.log"
  nvim_debug --logs
  assert_contains "$OUT" new-nvim
  assert_contains "$OUT" new-lsp
  assert_not_contains "$OUT" old-
}

test_logs_reports_missing_files() {
  rm -rf "$STATE/nvim"
  nvim_debug --logs
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "No Neovim log found"
  assert_contains "$OUT" "No LSP log found"
}

test_files_open_with_verbose_logging() {
  use_fake_nvim 'printf "%s\n" "$@"'
  nvim_debug a.lua "b c.lua"
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "-V9$STATE/nvim-debug.log
a.lua
b c.lua"
}

test_the_summary_is_printed_when_neovim_fails() {
  use_fake_nvim 'echo "log line" >"${1#-V9}"; exit 3'
  nvim_debug a.lua
  assert_equals "$RC" 3 "$OUT"
  assert_contains "$OUT" "Debug Session Ended"
  assert_contains "$OUT" "grep -i error $STATE/nvim-debug.log"
}

run_test_functions

it "should keep its log out of shared /tmp, at the path bugreport reads" && {
  # A fixed /tmp path is a symlink-clobber target (another local user can
  # plant it); the log lives in the per-user state dir, and bugreport must
  # collect it from that same place.
  local state_log='${XDG_STATE_HOME:-$HOME/.local/state}/nvim-debug.log'
  local bugreport="$DOTFILES_DIR/src/scripts/bugreport"
  if ! grep -q '/tmp/nvim-debug' "$NVIM_DEBUG" "$bugreport" \
    && grep -qF "$state_log" "$NVIM_DEBUG" \
    && grep -qF "$state_log" "$bugreport"; then
    pass
  else
    fail "nvim-debug log must use $state_log in both nvim-debug and bugreport"
  fi
}

it "should remove only the cache with --clean" && {
  # Shada holds marks, registers and history, swap files can be the only copy
  # of unsaved text, and plugins need the network to come back.
  local sandbox="$TEST_TMP_DIR/clean"
  local -a keep=(
    "$sandbox/state/nvim/swap/x.swp"
    "$sandbox/state/nvim/shada/main.shada"
    "$sandbox/share/nvim/lazy/plugin/file"
    "$sandbox/home/.local/state/nvim/shada/main.shada"
    "$sandbox/home/.local/share/nvim/lazy/plugin/file"
    "$sandbox/home/.cache/nvim/file"
    "$sandbox/cache/other/file"
  )
  local file rc failed_before=$FAILED
  for file in "$sandbox/cache/nvim/luac/file" $keep; do
    mkdir -p "${file:h}" && touch "$file"
  done

  HOME="$sandbox/home" ZDOTDIR="$sandbox/home" XDG_CACHE_HOME="$sandbox/cache" \
    XDG_STATE_HOME="$sandbox/state" XDG_DATA_HOME="$sandbox/share" \
    "$NVIM_DEBUG" --clean >/dev/null 2>&1
  rc=$?

  assert_equals "$rc" 0
  [[ ! -e "$sandbox/cache/nvim" ]] || fail "The cache should be gone"
  for file in $keep; do
    assert_file_exists "$file" "--clean should keep it"
  done
  (( FAILED > failed_before )) || pass
}

it "should clean ~/.cache/nvim when XDG_CACHE_HOME is not set" && {
  local home="$TEST_TMP_DIR/clean-default"
  mkdir -p "$home/.cache/nvim" "$home/.local/state/nvim/shada"
  (
    unset XDG_CACHE_HOME XDG_STATE_HOME XDG_DATA_HOME
    HOME="$home" ZDOTDIR="$home" "$NVIM_DEBUG" --clean >/dev/null 2>&1
  )
  if [[ ! -e "$home/.cache/nvim" && -d "$home/.local/state/nvim/shada" ]]; then
    pass
  else
    fail "Expected only .cache/nvim to be removed"
  fi
}

cleanup_test
run_tests
