#!/usr/bin/env zsh
# Unit tests for src/tmux.conf: a private tmux server loads it, and the tests ask that
# server what it understood.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

if ! command -v tmux >/dev/null 2>&1; then
  skip "tmux is not installed"
  exit 77
fi

# A socket path may be at most about 100 characters, which TEST_TMP_DIR can exceed.
TMUX_SANDBOX="$(mktemp -d /tmp/tmux_test.XXXXXX)" || exit 1

# Without EDITOR and VISUAL, tmux defaults to emacs keys, so vi keys can only come from
# the config.
tm() {
  env -u TMUX -u TMUX_PANE -u EDITOR -u VISUAL HOME="$TMUX_SANDBOX" \
    XDG_CONFIG_HOME="$TMUX_SANDBOX/.config" TMUX_TMPDIR="$TMUX_SANDBOX" \
    tmux -u -S "$TMUX_SANDBOX/socket" "$@"
}

# The binding of a key, with the runs of blanks that align list-keys squeezed.
# Usage: binding <key table> <key>
binding() {
  tm list-keys -T "$1" "$2" 2>&1 | tr -s ' '
}

test_config_loads_without_errors() {
  assert_equals "$CONFIG_STATUS" 0 "source-file should succeed"
  assert_empty "$CONFIG_OUTPUT" "source-file should print nothing"
}

test_prefix_is_ctrl_a() {
  assert_equals "$(tm show -gv prefix)" "C-a"
  assert_contains "$(binding prefix C-a)" "send-prefix"
}

test_basic_options() {
  assert_equals "$(tm show -gv base-index)" 1
  assert_equals "$(tm show -gwv pane-base-index)" 1
  assert_equals "$(tm show -gv history-limit)" 50000
  assert_equals "$(tm show -gwv mode-keys)" vi
  assert_equals "$(tm show -gv status-position)" top
  assert_equals "$(tm show -gv allow-passthrough)" on
}

test_pane_keys() {
  assert_contains "$(binding prefix h)" "select-pane -L"
  assert_contains "$(binding prefix j)" "select-pane -D"
  assert_contains "$(binding prefix k)" "select-pane -U"
  assert_contains "$(binding prefix l)" "select-pane -R"
  assert_contains "$(binding prefix '|')" "split-window -h"
  assert_contains "$(binding prefix -)" "split-window -v"
}

test_undercurl_and_colored_underline_reach_the_terminal() {
  local overrides="$(tm show -sv terminal-overrides)"
  assert_contains "$overrides" '*:Smulx=\E[4::%p1%dm'
  assert_contains "$overrides" '*:Setulc=\E[58::2::'
}

test_osc52_clipboard_is_enabled() {
  assert_equals "$(tm show -sv set-clipboard)" on
  assert_contains "$(tm show -sv terminal-features)" '*:clipboard'
}

# Without a command of their own, the keys use copy-command.
test_copy_keys_use_the_copy_command() {
  local key
  for key in y Enter MouseDragEnd1Pane; do
    assert_equals "$(binding copy-mode-vi $key)" \
      "bind-key -T copy-mode-vi $key send-keys -X copy-pipe-and-cancel"
  done
}

# Run the copy command with only the named clipboard tools installed. Each of them prints
# its name, its arguments and what it was given.
# Usage: copy_with "<tool>..." [VARIABLE=value...]
copy_with() {
  local tool bin="$TMUX_SANDBOX/bin"
  rm -rf "$bin"
  mkdir "$bin"
  ln -s "$(whence -p cat)" "$bin/cat"
  for tool in ${=1}; do
    print -l '#!/bin/sh' 'echo "${0##*/} $*: $(cat)"' >"$bin/$tool"
    chmod +x "$bin/$tool"
  done
  # With a file size limit of 0, a command that saves the text in a file fails.
  print -n secret | env -i PATH="$bin" "${@[2,-1]}" \
    /bin/sh -c "ulimit -f 0; $(tm show -sv copy-command)" 2>&1
}

test_copy_command_picks_the_clipboard_of_the_machine() {
  local x11="xclip -i -selection clipboard: secret"
  assert_equals "$(copy_with pbcopy)" "pbcopy : secret"
  assert_equals "$(copy_with 'wl-copy xclip' WAYLAND_DISPLAY=w DISPLAY=:0)" "wl-copy : secret"
  assert_equals "$(copy_with xclip WAYLAND_DISPLAY=w DISPLAY=:0)" "$x11" "XWayland"
  assert_equals "$(copy_with 'wl-copy xclip xsel' DISPLAY=:0)" "$x11" "X11"
  assert_equals "$(copy_with xsel DISPLAY=:0)" "xsel -i -b: secret"
}

# Over SSH there is no clipboard here: OSC 52 carries the text to the terminal.
test_copy_command_discards_the_text_without_a_display() {
  local output
  output="$(copy_with 'wl-copy xclip xsel')"
  assert_equals "$?" 0
  assert_empty "$output"
}

test_extended_keys_are_enabled() {
  assert_equals "$(tm show -sv extended-keys)" on
  if tm show -sv extended-keys-format >/dev/null 2>&1; then
    assert_equals "$(tm show -sv extended-keys-format)" csi-u
  fi
}

# mouse_any_flag leaves clicks to programs that handle the mouse themselves.
test_multi_click_copies_only_outside_mouse_programs() {
  local key
  for key in DoubleClick1Pane TripleClick1Pane; do
    assert_contains "$(binding root $key)" mouse_any_flag
    assert_contains "$(binding root $key)" copy-pipe-and-cancel
    assert_contains "$(binding copy-mode-vi $key)" copy-pipe-and-cancel
  done
}

# The status bar runs its scripts from here as soon as the config is loaded, so the path has to
# be right by the next command. The shell of the status bar expands a tilde.
test_dotfiles_path_is_set_when_the_config_is_loaded() {
  local config="$DOTFILES_DIR/src/tmux.conf" dir
  dir="$(tm set-environment -g DOTFILES /opt/elsewhere \; source-file "$config" \; \
    show -gv @dotfiles)"
  assert_equals "$dir" /opt/elsewhere "a DOTFILES of the environment should be used"
  dir="$(tm set-environment -gu DOTFILES \; source-file "$config" \; show -gv @dotfiles)"
  assert_equals "${dir/#\~/$TMUX_SANDBOX}" "$TMUX_SANDBOX/.dotfiles" "without DOTFILES"
}

# prefix r loads the file again into a running server.
test_reloading_the_config_changes_no_option() {
  local before="$(tm show -s)"
  assert_contains "$before" terminal-features
  tm source-file "$DOTFILES_DIR/src/tmux.conf"
  assert_empty "$(diff <(print -r -- "$before") <(tm show -s))"
}

test_every_theme_loads() {
  local theme output
  local -a themes=("$DOTFILES_DIR"/src/theme/*/*/tmux.conf(N))
  assert_greater_than ${#themes} 0 "there should be themes to load"
  for theme in $themes; do
    output="$(tm source-file "$theme" 2>&1)" || fail "$theme: $output"
  done
}

{
  tm -f /dev/null new-session -d -x 200 -y 50 cat
  CONFIG_OUTPUT="$(tm source-file "$DOTFILES_DIR/src/tmux.conf" 2>&1)"
  CONFIG_STATUS=$?
  run_test_functions
} always {
  tm kill-server 2>/dev/null
  rm -rf "$TMUX_SANDBOX"
}
run_tests
