#!/usr/bin/env zsh
# Tests of test/e2e/docker-e2e-test.zsh, the script that checks a new system in a container.
#
# It runs here with a home directory like the one in the images and a small stand-in for the
# repository, whose setup and configuration work or are broken in one way.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

readonly E2E_SCRIPT="$DOTFILES_DIR/test/e2e/docker-e2e-test.zsh"
readonly LAZY_NVIM="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy/lazy.nvim"

readonly TIMEOUT="$(whence -p timeout || whence -p gtimeout)"
[[ -n "$TIMEOUT" ]] || skip_file "timeout is not installed"

# What the real installer does, as far as the script checks it
readonly LINKS='
ln -sfn "$DOTFILES_DIR/src/zsh/zshrc" "$HOME/.zshrc"
ln -sfn "$DOTFILES_DIR/src/git/gitconfig" "$HOME/.gitconfig"
ln -sfn "$DOTFILES_DIR/src/tmux.conf" "$HOME/.tmux.conf"
rm -rf "$HOME/.config/nvim"
ln -sfn "$DOTFILES_DIR/src/neovim" "$HOME/.config/nvim"'

# What Neovim prints when it starts without plugins
readonly WITHOUT_PLUGINS='printf "%s\r\n" "Error in $HOME/.dotfiles/src/neovim/init.lua:" \
  "Plugin blink.cmp is not installed" >&2
printf "Plugin tokyonight.nvim is not installed" >&2'

# Every fake command is a link to this one, which runs the code in ~/fake/<name of the command>.
# One file for all, because macOS takes its time to check each new executable.
readonly FAKE="${TEST_TMP_DIR:A}/fake"
print -r -- '#!/bin/sh
[ ! -f "$HOME/fake/${0##*/}" ] || . "$HOME/fake/${0##*/}"' >"$FAKE"
chmod +x "$FAKE"

# Set what a fake command does. Usage: behave <name> <sh code>
behave() {
  print -r -- "$2" >"$BOX_HOME/fake/$1"
}

# Create a system on which every phase passes. Sets BOX, BOX_HOME and REPO.
new_container() {
  local name
  local -a tools=(tmux nvim starship lazygit gitleaks ssh less fd bat)
  BOX="$(mktemp -d "${TEST_TMP_DIR:A}/box.XXXX")"
  BOX_HOME="$BOX/home"
  REPO="$BOX_HOME/.dotfiles"
  mkdir -p "$BOX/bin" "$BOX_HOME"/{fake,.config/nvim} \
    "$REPO"/{src/{setup,zsh,git,neovim},test/e2e}
  cp "$E2E_SCRIPT" "$REPO/test/e2e/"
  # zinit ends a shell without TERM after it installs a plugin.
  print "[[ -n \$TERM ]] || exit 0
alias gs='git status'" >"$REPO/src/zsh/zshrc"
  touch "$REPO/src/git/gitconfig" "$REPO/src/tmux.conf"
  ln -s "$TIMEOUT" "$BOX/bin/timeout"
  for name in "$REPO/src/setup/install.sh" "$REPO/test/runner.zsh" "$BOX/bin/"$^tools; do
    ln -s "$FAKE" "$name"
  done
  behave install.sh "$LINKS"
  behave nvim "$WITHOUT_PLUGINS"
  commit_repository
}

commit_repository() {
  (
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    cd "${REPO:?}" && git init -q && git add -A \
      && git -c user.name=test -c user.email=test@example.com commit -qm image
  ) || fail "could not commit the stand-in for the repository"
}

# Run the script. Sets OUT and RC. Usage: run_container [VAR=value]... [command that starts it]
run_container() {
  RC=0
  OUT="$(cd "$BOX_HOME" && env -i HOME="$BOX_HOME" DOTFILES_DIR="$REPO" USER=testuser \
    SHELL=/bin/zsh LANG=en_US.UTF-8 PATH="$BOX/bin:$PATH" CI=true E2E_TEST=true \
    "$@" zsh "$REPO/test/e2e/docker-e2e-test.zsh" 2>&1 </dev/null)" || RC=$?
}

# Usage: expect_failed_phase <name of the phase> <text in the output> <what is broken>
expect_failed_phase() {
  run_container
  assert_not_equals "$RC" 0 "$3"
  assert_contains "$OUT" "$1 failed" "$3"
  assert_contains "$OUT" "$2" "$3"
}

test_a_working_setup_passes_every_phase() {
  local phase
  local -a phases
  new_container
  run_container
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "Phases Failed: 0"

  # The README describes the phases in this order.
  phases=("${(@f)$(grep -oE 'Phase [0-9]+: [A-Za-z ]+' <<<"$OUT")}")
  assert_greater_than "${#phases}" 5
  for phase in "${phases[@]}"; do
    phase="${${phase#Phase }/: /. **}**" # 1. **Name**
    assert_contains "$(<"$DOTFILES_DIR/test/e2e/README.md")" "$phase"
  done
}

# Usage: expect_no_links <what is broken>
expect_no_links() {
  local link
  expect_failed_phase "Verify Symlinks" "is not a link" "$1"
  for link in .zshrc .gitconfig .tmux.conf .config/nvim; do
    assert_contains "$OUT" "~/$link is not a link to $REPO/src/" "$1"
  done
}

test_setup_has_to_link_the_files_of_the_repository() {
  new_container
  behave install.sh 'touch "$HOME/.zshrc" "$HOME/.gitconfig" "$HOME/.tmux.conf"'
  expect_no_links "nothing is linked"

  new_container
  behave install.sh 'rmdir "$HOME/.config/nvim"
for link in .zshrc .gitconfig .tmux.conf .config/nvim; do
  ln -s /dev/null "$HOME/$link"
done'
  expect_no_links "the links lead elsewhere"
}

test_a_failed_setup_ends_the_run_with_a_summary() {
  new_container
  behave install.sh 'exit 1'
  expect_failed_phase "Run Setup Script" "Phases Failed: 1" "install.sh"
  assert_not_contains "$OUT" "Verify Installations" "nothing else can work"
}

# install.sh only warns when it could not install one of these.
test_every_tool_of_the_setup_has_to_run() {
  local tool
  for tool in tmux nvim starship lazygit gitleaks ssh less; do
    new_container
    behave $tool 'echo "it is broken" >&2; exit 127'
    expect_failed_phase "Verify Installations" "$tool does not run" "$tool"
    assert_contains "$OUT" "it is broken" "$tool: the reason"
  done

  # What an older gitleaks says to the command of the pre-commit hook
  new_container
  behave gitleaks 'case "$1" in git) echo "unknown command"; exit 1 ;; esac'
  expect_failed_phase "Verify Installations" "gitleaks does not run" "an old gitleaks"
}

test_failed_unit_tests_do_not_stop_the_later_phases() {
  new_container
  behave runner.zsh 'echo "runner $*"
case "$*" in *--unit*) exit 1 ;; esac'
  expect_failed_phase "Run Unit Tests" "Phases Failed: 1" "a unit test"
  assert_equals "$RC" 1
  assert_contains "$OUT" "runner --functional"
  assert_contains "$OUT" "Run Functional Tests completed"
}

# CI sets DEBUG, a run on a Mac does not. Both run the same tests, which need the same time.
test_the_time_limit_of_the_tests_does_not_depend_on_debug() {
  local category debug limit
  local -a limits
  for debug in false true; do
    new_container
    ln -sf "$FAKE" "$BOX/bin/timeout"
    behave timeout "printf '%s\n' \"\$*\" >>\"\$HOME/fake/timeout.log\"
exec '$TIMEOUT' \"\$@\""
    run_container DEBUG=$debug
    assert_equals "$RC" 0 "$OUT"

    for category in unit functional; do
      limit=""
      [[ "$(<"$BOX_HOME/fake/timeout.log")" =~ "([0-9]+) \./runner\.zsh --$category" ]] \
        && limit="$match[1]"
      # The runner stops a single file after up to 300 s and says which one it was.
      assert_greater_than "$limit" 300 "$category tests, DEBUG=$debug"
      limits+=("$category: $limit")
    done
  done
  assert_equals "${(j:, :)limits[1,2]}" "${(j:, :)limits[3,4]}" "without and with DEBUG"
}

# fixy formats the scripts with shfmt, which takes some valid zsh for a syntax error.
test_shfmt_can_read_the_scripts() {
  shfmt -ln zsh </dev/null &>/dev/null || { skip "there is no shfmt that reads zsh"; return }
  local output
  output="$(shfmt "$DOTFILES_DIR"/test/e2e/*.zsh 2>&1 >/dev/null)"
  assert_success $? "$output"
}

test_debug_mode_works_without_the_variables_of_ci() {
  new_container
  run_container DEBUG=true env -u CI -u E2E_TEST
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "Debug mode enabled"
}

test_a_changed_repository_fails() {
  new_container
  # An image that is built from a checkout with uncommitted changes contains them.
  print "# not committed" >>"$REPO/src/zsh/zshrc"
  print "[diff]\nnoprefix = true" >"$REPO/src/git/gitconfig"
  touch "$REPO/new-file"
  run_container
  assert_equals "$RC" 0 "$OUT"

  # Programs that change their own configuration reach the repository through the links.
  behave install.sh "$LINKS
echo '# added by an installer' >>\"\$HOME/.zshrc\""
  expect_failed_phase "Verify Repository" "+# added by an installer" "a changed file"
  assert_not_contains "$OUT" "not committed" "these changes are older"

  new_container
  behave nvim "$WITHOUT_PLUGINS
touch \"\$HOME/.config/nvim/lazy-lock.json\""
  expect_failed_phase "Verify Repository" "?? src/neovim/" "a new file"

  new_container
  rm -rf "$REPO/.git"
  expect_failed_phase "Verify Repository" "not a git repository" "nothing to compare with"
}

test_errors_in_zshrc_fail() {
  new_container
  # After each of these, zsh carries on and exits with 0.
  print "no-such-command\nsource /no/such/file\nfi" >>"$REPO/src/zsh/zshrc"
  expect_failed_phase "Test Shell Configuration" "command not found: no-such-command" "zshrc"
  assert_contains "$OUT" "no such file or directory: /no/such/file"
  assert_contains "$OUT" "parse error near"
}

test_zshrc_that_ends_the_shell_fails() {
  new_container
  print 'exit 0' >>"$REPO/src/zsh/zshrc"
  expect_failed_phase "Test Shell Configuration" "ends before it runs a command" "exit in zshrc"
}

test_messages_that_are_no_errors_pass() {
  new_container
  print "print -u2 \"Cloning into '/home/testuser/.local/share/zinit/zinit.git'...\"
print -u2 \"(eval):1: can't change option: zle\"" >>"$REPO/src/zsh/zshrc"
  run_container
  assert_equals "$RC" 0 "$OUT"
}

test_missing_alias_fails() {
  new_container
  # Names that contain gs are not enough
  print "alias gsx='git status'" >"$REPO/src/zsh/zshrc"
  expect_failed_phase "Test Shell Configuration" "not have the alias gs" "no gs"
}

test_tools_with_another_name_on_debian_have_to_work() {
  new_container
  behave fd 'exit 127'
  behave bat 'exit 127'
  expect_failed_phase "Test Shell Configuration" "does not have fd" "no fd"
  assert_contains "$OUT" "does not have bat"
}

test_neovim_errors_fail_whatever_the_exit_status() {
  local message
  # As printed by Neovim 0.13, which exits with 0 after each of them
  for message in \
    'E5113: Lua chunk: /home/testuser/.dotfiles/src/neovim/init.lua:1: boom' \
    'Failed to load keymaps.core: keymaps/core.lua:112: boom' \
    'Error in /home/testuser/.dotfiles/src/neovim/ui.lua:'; do
    new_container
    behave nvim "$WITHOUT_PLUGINS
printf '\r\n%s' '$message' >&2"
    expect_failed_phase "Test Neovim" "$message" "$message"
  done

  new_container
  behave nvim '[ "$1" = --version ]'
  expect_failed_phase "Test Neovim" "does not start" "exit status 1"
}

# The rest uses the real configuration, which shows that the script accepts what zsh and Neovim
# really print on a new system: only lazy.nvim is there, because nothing installs the plugins.
# The prompt comes from the real starship where there is one.
# Neovim creates files in its data directory, so it gets a copy of lazy.nvim.
use_real_config() {
  new_container
  rm -rf "$REPO/src" "$BOX/bin/nvim"
  mkdir -p "$REPO/src/setup" "$BOX_HOME/.local/share/nvim/lazy"
  cp -R "$DOTFILES_DIR"/src/{zsh,git,neovim,lib,tmux.conf} "$REPO/src/"
  cp -RL "$LAZY_NVIM" "$BOX_HOME/.local/share/nvim/lazy/"
  (( ! ${+commands[starship]} )) || ln -sf "${commands[starship]}" "$BOX/bin/starship"
  ln -s "$FAKE" "$REPO/src/setup/install.sh"
  behave install.sh "$LINKS
ln -sfn \"\$DOTFILES_DIR/src/zsh/zshenv\" \"\$HOME/.zshenv\""
  commit_repository
}

# With DOTFILES_SKIP_ZINIT_INSTALL, zshrc does not download zinit.
run_real_config() {
  run_container DOTFILES_SKIP_ZINIT_INSTALL=1
}

test_the_real_config_passes_without_plugins() {
  command -v nvim >/dev/null || { skip "nvim is not installed"; return }
  [[ -d "$LAZY_NVIM" ]] || { skip "lazy.nvim is not installed"; return }
  use_real_config
  run_real_config
  assert_equals "$RC" 0 "$OUT"

  print 'error("boom")' >>"$REPO/src/neovim/keymaps/core.lua"
  run_real_config
  assert_not_equals "$RC" 0
  assert_contains "$OUT" "Test Neovim failed"
  assert_contains "$OUT" "boom"
}

test_an_incomplete_neovim_config_fails() {
  command -v nvim >/dev/null || { skip "nvim is not installed"; return }
  new_container
  rm "$BOX/bin/nvim"
  # It starts silently, but nothing is loaded.
  print 'return' >"$REPO/src/neovim/init.lua"
  expect_failed_phase "Test Neovim" "init.lua did not reach its end" "empty config"
}

run_test_functions
run_tests
