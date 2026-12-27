#!/usr/bin/env zsh
# Unit tests for the kitty configuration. kitty's own parser loads the file, because
# kitty accepts lines that do not do what they say.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

KITTY_CONF="$DOTFILES_DIR/src/kitty/kitty.conf"

# What kitty made of the config, one fact per line, and what it printed on stderr.
KITTY_LOADED=""
KITTY_STDERR=""

load_kitty_config() {
  local home="$TEST_TMP_DIR/kitty_home"
  mkdir -p "$home/.config/kitty"
  print 'background #123456' >"$home/.config/kitty/theme.conf"

  KITTY_LOADED="$(
    unset KITTY_LISTEN_ON KITTY_CONFIG_DIRECTORY
    HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_CACHE_HOME="$home/.cache" \
      KITTY_CONF="$KITTY_CONF" kitty +runpy '
import os
from kitty.actions import get_all_actions
from kitty.config import load_config
from kitty.types import Shortcut

bad = []
opts = load_config(os.environ["KITTY_CONF"], accumulate_bad_lines=bad)
for line in bad:
    print("bad:", line.number, line.line)
print("background:", opts.background.as_sharp)
print("font_size:", opts.font_size)
print("scrollback_lines:", opts.scrollback_lines)
print("copy_on_select:", opts.copy_on_select)
print("startup_layout:", opts.enabled_layouts[0])
print("layout_count:", len(opts.enabled_layouts))
known = {action.name for group in get_all_actions().values() for action in group}
for mode in opts.keyboard_modes.values():
    for definitions in mode.keymap.values():
        for definition in definitions:
            if definition.definition.split()[0] not in known:
                print("unknown action:", definition.definition)
for key, definitions in opts.keyboard_modes[""].keymap.items():
    action = definitions[-1].definition  # the last mapping of a key wins
    if key.mods == 5:
        print("ctrl+shift:", chr(key.key), action)
    elif key.mods == 8:
        print("cmd:", Shortcut((key,)).human_repr().split("+", 1)[1], action)
    elif key.mods == 9:
        print("cmd+shift:", chr(key.key), action)
' 2>"$TEST_TMP_DIR/kitty_stderr"
  )"
  KITTY_STDERR="$(<"$TEST_TMP_DIR/kitty_stderr")"
}

# Skip the calling test when there is no kitty to ask.
require_kitty() {
  [[ -n "$KITTY_LOADED" ]] && return 0
  if command -v kitty >/dev/null 2>&1; then
    fail "kitty could not load the config: $KITTY_STDERR"
  else
    skip "kitty is not installed"
  fi
  return 1
}

test_kitty_accepts_every_line() {
  require_kitty || return 0
  assert_not_contains "$KITTY_LOADED" "bad:" "kitty should parse every line"
  assert_not_contains "$KITTY_STDERR" "unknown config key" "kitty should know every option"
}

# kitty loads a shortcut with an action that it does not have, and gives no warning.
test_every_shortcut_runs_a_known_action() {
  require_kitty || return 0
  assert_not_contains "$KITTY_LOADED" "unknown action:"
}

# kitty has no trailing comments: the comment becomes part of the value, and a boolean
# option such as clear_all_shortcuts then reads as "no" without a warning.
test_no_option_has_a_trailing_comment() {
  local commented
  commented="$(grep -nE '^[^#].*[[:space:]]#[[:space:]]' "$KITTY_CONF")"
  assert_empty "$commented"
}

test_only_chosen_default_shortcuts_are_bound() {
  require_kitty || return 0
  local bound
  bound="$(print -r -- "$KITTY_LOADED" | grep '^ctrl+shift:' | sort)"
  assert_equals "$bound" \
    $'ctrl+shift: c copy_to_clipboard\nctrl+shift: v paste_from_clipboard'
  assert_not_contains "$KITTY_LOADED" "start_resizing_window"
}

test_scrolling_shortcuts_are_bound() {
  require_kitty || return 0
  assert_contains "$KITTY_LOADED" "cmd: up scroll_line_up"
  assert_contains "$KITTY_LOADED" "cmd: down scroll_line_down"
  assert_contains "$KITTY_LOADED" "cmd: page_up scroll_page_up"
  assert_contains "$KITTY_LOADED" "cmd: page_down scroll_page_down"
}

# goto_tab counts back through the recently used tabs when its number is negative, and goes
# to the last tab when there are fewer tabs than its number.
test_cmd_9_goes_to_the_last_tab() {
  require_kitty || return 0
  local tab
  tab="$(print -r -- "$KITTY_LOADED" | sed -n 's/^cmd: 9 goto_tab //p')"
  assert_greater_than "$tab" 9
}

# kitty honours --location=vsplit and hsplit only in the splits layout.
test_split_shortcuts_work_in_a_new_tab() {
  require_kitty || return 0
  assert_contains "$KITTY_LOADED" "cmd: d launch --location=vsplit"
  assert_contains "$KITTY_LOADED" "cmd+shift: d launch --location=hsplit"
  assert_contains "$KITTY_LOADED" "startup_layout: splits"
  assert_contains "$KITTY_LOADED" "layout_count: 7" "cmd+l should still reach every layout"
}

test_search_shortcut_opens_kittys_search() {
  require_kitty || return 0
  if ! kitty +runpy 'from kitty.window import Window; Window.search_scrollback' 2>/dev/null; then
    skip "this kitty has no search_scrollback action"
    return
  fi
  assert_contains "$KITTY_LOADED" "cmd: f search_scrollback"
}

test_theme_file_is_included() {
  require_kitty || return 0
  assert_contains "$KITTY_LOADED" "background: #123456"
}

test_basic_options() {
  require_kitty || return 0
  assert_contains "$KITTY_LOADED" "font_size: 18.0"
  assert_contains "$KITTY_LOADED" "scrollback_lines: 50000"
  assert_contains "$KITTY_LOADED" "copy_on_select: clipboard" \
    "Selecting should copy to the system clipboard, as in WezTerm and Alacritty"
}

command -v kitty >/dev/null 2>&1 && load_kitty_config
run_test_functions
run_tests
