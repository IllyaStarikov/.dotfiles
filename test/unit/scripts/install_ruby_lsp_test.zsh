#!/usr/bin/env zsh
# Behavioral tests for install-ruby-lsp. The real gem is never reached: the
# script runs with stand-ins for ruby and gem, a private HOME (so ~/.zshenv
# cannot change PATH) and a PATH that holds nothing else but system tools.

export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"
source "$TEST_DIR/lib/test_helpers.zsh"

INSTALL_RUBY_LSP="$DOTFILES_DIR/src/scripts/install-ruby-lsp"
WORK="$(mktemp -d "$TEST_TMP_DIR/ruby_lsp.XXXXXX")"
STUBS="$WORK/stubs"
GEM_BIN="$WORK/gems/bin"
USER_GEMS="$WORK/user-gems"
SYSTEM_PATH="/usr/bin:/bin"

# Usage: write_command <path> <sh code>
write_command() {
  mkdir -p "${1:h}"
  print -r -- "#!/bin/sh
$2" >"$1"
  chmod +x "$1"
}

# Usage: fake_ruby <version> <sh code that `gem install` runs>
# Starts a new scenario, with no gem installed and an empty log.
fake_ruby() {
  rm -rf "$STUBS" "$GEM_BIN" "$USER_GEMS" "$WORK/gem.log"
  mkdir -p "$STUBS" "$WORK/home"
  : >"$WORK/gem.log"
  write_command "$STUBS/ruby" "case \"\$*\" in
  -v) echo 'ruby $1 (2025-01-01 revision 0) [arm64]' ;;
  *Gem.bindir*) printf %s '$GEM_BIN' ;;
  *Gem.user_dir*) printf %s '$USER_GEMS' ;;
esac"
  write_command "$STUBS/gem" "echo \"\$*\" >>'$WORK/gem.log'
$2"
}

# Run the script without a controlling terminal: its prompt reads from the
# terminal, so a run from one would wait for a key.
# Sets OUT, ERR, RC and GEM_LOG.
install_lsp() {
  env -i HOME="$WORK/home" ZDOTDIR="$WORK/home" TMPDIR="$WORK" PATH="$STUBS:$SYSTEM_PATH" \
    perl -MPOSIX -e '
      my $pid = fork;
      if ($pid) { waitpid $pid, 0; exit($? >> 8) }
      POSIX::setsid();
      exec @ARGV' \
    "$INSTALL_RUBY_LSP" "$@" >"$WORK/out" 2>"$WORK/err" </dev/null
  RC=$?
  OUT="$(<$WORK/out)"
  ERR="$(<$WORK/err)"
  GEM_LOG="$(<$WORK/gem.log)"
}

test_help_installs_nothing() {
  local flag
  for flag in -h --help; do
    fake_ruby 3.4.0 "exit 0"
    install_lsp "$flag"
    assert_equals "$RC" 0 "$ERR"
    assert_contains "$OUT" "Usage:"
    assert_empty "$GEM_LOG" "$flag should not run gem"
  done
}

test_unknown_argument_installs_nothing() {
  local argument
  for argument in --no-such-option typo; do
    fake_ruby 3.4.0 "exit 0"
    install_lsp "$argument"
    assert_equals "$RC" 2
    assert_contains "$ERR" "$argument"
    assert_empty "$GEM_LOG" "$argument should not run gem"
  done
}

test_success() {
  fake_ruby 3.4.0 "cp /bin/echo '$STUBS/'\"\$2\""
  install_lsp
  assert_equals "$RC" 0 "$ERR"
  assert_contains "$OUT" "setup complete"
  assert_equals "$GEM_LOG" $'install solargraph\ninstall rubocop\ninstall rufo'
}

test_failed_install_is_a_failure() {
  fake_ruby 3.4.0 "exit 1"
  install_lsp
  assert_failure "$RC"
  assert_not_contains "$OUT$ERR" "complete"
  assert_contains "$ERR" "gem install solargraph --user-install"
}

test_optional_tools_may_fail() {
  fake_ruby 3.4.0 "[ \"\$2\" = solargraph ] || exit 1
cp /bin/echo '$STUBS/solargraph'"
  install_lsp
  assert_equals "$RC" 0 "$ERR"
  assert_contains "$OUT" "setup complete"
  assert_contains "$OUT" "Failed to install rubocop (optional)"
}

test_names_the_gem_directory_missing_from_path() {
  local dir
  for dir in "$GEM_BIN" "$USER_GEMS/bin"; do
    fake_ruby 3.4.0 "mkdir -p '$dir' && cp /bin/echo '$dir/'\"\$2\""
    install_lsp
    assert_failure "$RC" "solargraph is not in PATH"
    assert_not_contains "$OUT$ERR" "complete"
    assert_contains "$ERR" "export PATH=\"$dir:\$PATH\""
  done
}

test_missing_gem_is_explained() {
  # macOS has a gem of its own, so use a copy of the system PATH without it.
  local SYSTEM_PATH="$WORK/no-gem"
  mkdir -p "$SYSTEM_PATH"
  ln -sf /bin/*(N) /usr/bin/*(N) "$SYSTEM_PATH/"
  rm -f "$SYSTEM_PATH/gem"

  fake_ruby 3.4.0 "exit 0"
  rm "$STUBS/gem"
  install_lsp
  assert_failure "$RC"
  assert_contains "$ERR" "gem is not installed"
}

test_old_ruby_without_confirmation_installs_nothing() {
  fake_ruby 2.6.10 "exit 0"
  install_lsp
  assert_failure "$RC"
  assert_contains "$OUT" "Ruby 3.0+ is recommended"
  assert_contains "$OUT" "Continue anyway?"
  assert_empty "$GEM_LOG"
}

run_test_functions
rm -rf "$WORK"
run_tests
