#!/usr/bin/env zsh
# Unit tests for the theme switcher, the theme validator and the theme data.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
zmodload zsh/system

describe "Theme switching system"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq is not installed"
  exit 77
fi

setup_test
sandbox_theme

readonly SWITCHER="$DOTFILES_DIR/src/theme/switch-theme.sh"
readonly README="$DOTFILES_DIR/src/theme/README.md"
readonly STUBS="$TEST_TMP_DIR/stubs"

# fzf is not started by accident, and the OS appearance is whatever APPEARANCE says.
mkdir -p "$STUBS"
print -r -- $'#!/bin/sh\nexit 2' >"$STUBS/fzf"
print -r -- $'#!/bin/sh\n[ "$APPEARANCE" = dark ] && echo Dark' >"$STUBS/defaults"
print -r -- $'#!/bin/sh\necho "prefer-$APPEARANCE"' >"$STUBS/gsettings"
chmod +x "$STUBS"/*
path=("$STUBS" $path)

# Run the switcher. Sets REPLY to its output and STATUS to its exit code.
switch_theme() {
  STATUS=0
  REPLY="$("$SWITCHER" "$@" 2>&1 </dev/null)" || STATUS=$?
}

saved_theme() {
  (unset MACOS_THEME; source "$XDG_CONFIG_HOME/theme/current-theme.sh"; print -r -- "$MACOS_THEME")
}

config_state() {
  find "$XDG_CONFIG_HOME" -type f -exec cksum {} + | sort -k3
}

# Assert that the last switch succeeded and that every app has the given theme.
assert_switched_to() {
  local theme="$1" source_dir="$DOTFILES_DIR/src/theme/${1%%_*}/${1#*_}" pair
  assert_equals "$STATUS" 0 "Switch to $theme failed: $REPLY"
  assert_equals "$(saved_theme)" "$theme" "Saved theme"
  for pair in alacritty.toml:alacritty/theme.toml kitty.conf:kitty/theme.conf \
    tmux.conf:tmux/theme.conf wezterm.lua:wezterm/theme.lua starship.toml:starship.toml; do
    cmp -s "$source_dir/${pair%%:*}" "$XDG_CONFIG_HOME/${pair#*:}" \
      || fail "${pair#*:} is not the $theme file"
  done
}

test_switches_every_app() {
  switch_theme tokyonight_night
  assert_switched_to tokyonight_night
}

test_shortcut() {
  switch_theme day
  assert_switched_to tokyonight_day
}

test_two_word_name() {
  switch_theme catppuccin mocha
  assert_switched_to catppuccin_mocha
}

test_auto_follows_the_appearance() {
  local -x APPEARANCE
  APPEARANCE=light
  switch_theme auto
  assert_contains "$REPLY" "Auto-detected theme: tokyonight_day"
  assert_switched_to tokyonight_day
  APPEARANCE=dark
  switch_theme --auto
  assert_switched_to tokyonight_storm
}

test_default_themes_can_be_overridden() {
  local -x THEME_DARK=catppuccin_mocha THEME_LIGHT=github_light
  switch_theme dark
  assert_switched_to catppuccin_mocha
  switch_theme light
  assert_switched_to github_light
  # A shortcut works as a default as well.
  THEME_DARK=night
  switch_theme dark
  assert_switched_to tokyonight_night
}

test_default_themes_come_from_the_configuration() {
  local name
  for name in light dark; do
    switch_theme --shell "$name"
    assert_contains "$REPLY" \
      "MACOS_THEME=\"$(jq -r ".defaults.$name" "$DOTFILES_DIR/config/themes.json")\""
  done
}

test_auto_uses_the_configured_defaults() {
  local copy="$TEST_TMP_DIR/defaults" name
  local -x APPEARANCE
  mkdir -p "$copy/src/theme/nord" "$copy/src/theme/github" "$copy/config"
  cp "$SWITCHER" "$copy/src/theme/"
  cp -R "$DOTFILES_DIR/src/theme/nord/default" "$copy/src/theme/nord/"
  cp -R "$DOTFILES_DIR/src/theme/github/light" "$copy/src/theme/github/"
  jq '.defaults = {light: "github_light", dark: "nord_default"}' \
    "$DOTFILES_DIR/config/themes.json" >"$copy/config/themes.json"
  local option
  for option in --auto ""; do
    for APPEARANCE name in light github_light dark nord_default; do
      "$copy/src/theme/switch-theme.sh" $option >/dev/null 2>&1 </dev/null \
        || fail "'$option' failed for $APPEARANCE"
      assert_equals "$(saved_theme)" "$name" "'$option' with $APPEARANCE"
    done
  done
}

test_unknown_theme_changes_nothing() {
  switch_theme tokyonight_storm
  local before="$(config_state)"
  switch_theme no_such_theme
  assert_failure "$STATUS"
  assert_contains "$REPLY" "'no_such_theme' not found"
  assert_equals "$(config_state)" "$before" "Configs changed"
}

# Half a name, and a path, are names of directories too. A theme is what themes.json lists.
test_name_of_a_directory_is_not_a_theme() {
  switch_theme tokyonight_storm
  local before="$(config_state)" name option
  for name in tokyonight_ _ tokyonight_day/; do
    for option in "" --shell "--local --tmux"; do
      switch_theme ${=option} "$name"
      assert_equals "$STATUS" 1 "$option $name: $REPLY"
      assert_contains "$REPLY" "Theme '$name' not found" "$option $name"
    done
  done
  assert_equals "$(config_state)" "$before" "Configs changed"
}

# The mode is what somebody who adds a theme forgets. generate-theme.sh and Neovim take such a
# theme for a dark one, and validate-themes.sh reports it.
test_theme_without_a_mode_is_dark() {
  local copy="$TEST_TMP_DIR/no_mode"
  mkdir -p "$copy/src/theme/nord" "$copy/config"
  cp "$SWITCHER" "$copy/src/theme/"
  cp -R "$DOTFILES_DIR/src/theme/nord/default" "$copy/src/theme/nord/"
  jq 'del(.families.nord.variants.default.mode)' "$DOTFILES_DIR/config/themes.json" \
    >"$copy/config/themes.json"
  STATUS=0
  REPLY="$("$copy/src/theme/switch-theme.sh" --shell nord_default 2>&1 </dev/null)" || STATUS=$?
  assert_equals "$STATUS" 0 "$REPLY"
  assert_contains "$REPLY" 'MACOS_THEME="nord_default"'
  assert_contains "$REPLY" 'MACOS_VARIANT="dark"'
}

# An option in the wrong place must not be skipped: `theme day --dry-run` is not a
# request to switch.
test_unknown_option_is_an_error() {
  switch_theme tokyonight_storm
  local before="$(config_state)" arguments
  for arguments in --dry-run "day --dry-run" "github --dry-run dark" "-v --dry-run" \
    "auto --dry-run" "--pick --dry-run" "--list --dry-run" "--local --dry-run" \
    "--local day --dry-run" "--shell --dry-run" "--shell github dark --dry-run" \
    "--tmux day --dry-run"; do
    switch_theme ${=arguments}
    assert_equals "$STATUS" 2 "$arguments: $REPLY"
    assert_contains "$REPLY" "option: --dry-run" "$arguments"
  done
  assert_equals "$(config_state)" "$before" "Configs changed"
}

test_names_are_taken_literally() {
  local name
  for name in 'a"b' 'foo\' '.*' '[' 'a\tb'; do
    switch_theme "$name"
    assert_equals "$STATUS" 1 "$name: $REPLY"
    assert_contains "$REPLY" "'$name' not found"
    assert_not_contains "$REPLY" "Did you mean" "$name"
    switch_theme --list "$name"
    assert_equals "$STATUS" 1 "--list $name: $REPLY"
    assert_contains "$REPLY" "Unknown family '$name'"
  done
}

test_similar_names_are_suggested() {
  switch_theme STOR
  assert_equals "$STATUS" 1
  assert_equals "$REPLY" "Error: Theme 'STOR' not found
Did you mean:
  tokyonight_storm
  storm -> tokyonight_storm
Use 'switch-theme.sh --list' to see available themes"
  # Five of the many matches, and nothing else.
  switch_theme t
  assert_equals "${#${(f)REPLY}}" 8 "$REPLY"
}

test_local_colors_the_terminal_only() {
  local before="$(config_state)" fifo="$TEST_TMP_DIR/terminal" fd sent
  local -a arguments
  mkfifo "$fifo"
  exec {fd}<>"$fifo" # keeps the pipe open between the switcher's writes
  for arguments in tokyonight_night night "tokyonight night"; do
    THEME_TTY="$fifo" switch_theme --local ${=arguments}
    assert_equals "$STATUS" 0 "--local $arguments: $REPLY"
    sent=""
    sysread -i $fd -t 0 sent
    assert_contains "$sent" $'\e]11;rgb:1a/1b/26\a' "--local $arguments: background"
    assert_contains "$sent" $'\e]4;15;rgb:c0/ca/f5\a' "--local $arguments: last color"
  done
  exec {fd}>&-
  assert_equals "$(config_state)" "$before" "--local must not change the saved theme"
}

# A switch also colors the terminal that it runs in, tmux or not. Inside tmux the
# colors are for the terminal around it, so every escape character is doubled.
test_switch_colors_the_terminal() {
  local arguments
  local -x THEME_TTY="$TEST_TMP_DIR/colors" TMUX
  fake_tmux
  for arguments in tokyonight_night "--local tokyonight_night"; do
    TMUX=""
    PATH="$TEST_TMP_DIR/tmux:$PATH" switch_theme ${=arguments}
    assert_equals "$STATUS" 0 "$arguments: $REPLY"
    assert_contains "$(<"$THEME_TTY")" $'\e]10;rgb:c0/ca/f5\a\e]11;rgb:1a/1b/26\a' "$arguments"
    assert_contains "$(<"$THEME_TTY")" $'\e]4;15;rgb:c0/ca/f5\a' "$arguments"

    TMUX="$TEST_TMP_DIR/no-server,0,0"
    PATH="$TEST_TMP_DIR/tmux:$PATH" switch_theme ${=arguments}
    assert_equals "$STATUS" 0 "$arguments in tmux: $REPLY"
    assert_match "$(<"$THEME_TTY")" $'^\ePtmux;(\e\e\\][0-9;]+rgb:[0-9a-f/]{8}\a)+\e\\\\$' \
      "$arguments in tmux"
  done
}

test_two_word_name_after_an_option() {
  local option
  local -x THEME_TTY=/dev/null
  for option in --shell -s "--local --shell"; do
    switch_theme ${=option} github dark
    assert_equals "$STATUS" 0 "$option: $REPLY"
    assert_contains "$REPLY" 'MACOS_THEME="github_dark"' "$option"
  done
  for option in --terminal -t "--local --terminal"; do
    switch_theme ${=option} github dark
    assert_equals "$STATUS" 0 "$option: $REPLY"
  done
}

test_option_without_a_theme_is_an_error() {
  local option
  for option in --local --shell -s --terminal -t --tmux "--local --tmux"; do
    switch_theme ${=option}
    assert_equals "$STATUS" 1 "$option: $REPLY"
    assert_contains "$REPLY" "requires a theme name" "$option"
  done
}

# Put a tmux that records what it is told to load first in PATH.
fake_tmux() {
  TMUX_LOG="$TEST_TMP_DIR/tmux.log"
  : >"$TMUX_LOG"
  mkdir -p "$TEST_TMP_DIR/tmux"
  [[ -e "$TEST_TMP_DIR/tmux/tmux" ]] || print -r -- "#!/bin/sh
[ \"\$1\" != source-file ] || cat \"\$2\" >>${(q)TMUX_LOG}" >"$TEST_TMP_DIR/tmux/tmux"
  chmod +x "$TEST_TMP_DIR/tmux/tmux"
}

# --tmux changes the options of the server, --local --tmux those of one session.
test_tmux_only() {
  fake_tmux
  local before="$(config_state)" theme="$DOTFILES_DIR/src/theme/github/dark/tmux.conf" name
  for name in github_dark "github dark"; do
    PATH="$TEST_TMP_DIR/tmux:$PATH" switch_theme --tmux ${=name}
    assert_equals "$STATUS" 0 "--tmux $name: $REPLY"
    assert_equals "$(<"$TMUX_LOG")" "$(<"$theme")" "--tmux $name"
    : >"$TMUX_LOG"
    PATH="$TEST_TMP_DIR/tmux:$PATH" switch_theme --local --tmux ${=name}
    assert_equals "$STATUS" 0 "--local --tmux $name: $REPLY"
    assert_contains "$(<"$TMUX_LOG")" "set status-style" "--local --tmux $name"
    assert_equals "$(grep -E '^setw? -[a-z]*g' "$TMUX_LOG")" 'set -goq @dotfiles "~/.dotfiles"' \
      "--local --tmux $name: options of the server"
    : >"$TMUX_LOG"
  done
  assert_equals "$(config_state)" "$before" "The saved theme must not change"
}

# --- When something is in the way ---------------------------------------------

# Take the lock of the switcher in another process, until "release" exists.
hold_lock() {
  local lock="$XDG_CACHE_HOME/theme/theme-switch.lock"
  mkdir -p "${lock:h}"
  : >>"$lock"
  rm -f "$TEST_TMP_DIR"/{held,release}
  zsh -fc 'zmodload zsh/system && zsystem flock "$1" || exit 1
    : >"$2/held"
    until [[ -e "$2/release" ]]; do sleep 0.02; done' holder "$lock" "$TEST_TMP_DIR" &
  HOLDER=$!
  repeat 500; do
    [[ -e "$TEST_TMP_DIR/held" ]] && return
    sleep 0.02
  done
  fail "The lock was not taken"
}

# Put a sleep first in PATH that runs a command instead. The switcher sleeps only
# while it waits for the lock.
fake_sleep() {
  mkdir -p "$TEST_TMP_DIR/sleep"
  [[ -e "$TEST_TMP_DIR/sleep/sleep" ]] \
    || print -r -- $'#!/bin/sh\neval "$ON_SLEEP"' >"$TEST_TMP_DIR/sleep/sleep"
  chmod +x "$TEST_TMP_DIR/sleep/sleep"
  ON_SLEEP="$1"
}

test_waits_for_another_switch() {
  local -x ON_SLEEP
  local expected
  switch_theme tokyonight_night
  switch_theme tokyonight_moon
  expected="$REPLY"
  switch_theme tokyonight_night
  hold_lock
  fake_sleep ": >${(q)TEST_TMP_DIR}/release; exec /bin/sleep 0.05"
  PATH="$TEST_TMP_DIR/sleep:$PATH" switch_theme tokyonight_moon
  assert_file_exists "$TEST_TMP_DIR/release" "It did not wait"
  assert_switched_to tokyonight_moon
  assert_equals "$REPLY" "$expected" "Waiting changed the output"
  : >"$TEST_TMP_DIR/release"
  wait "$HOLDER"
}

test_gives_up_when_another_switch_does_not_end() {
  local -x ON_SLEEP
  local before
  switch_theme tokyonight_night
  before="$(config_state)"
  hold_lock
  fake_sleep "echo >>${(q)TEST_TMP_DIR}/naps"
  PATH="$TEST_TMP_DIR/sleep:$PATH" switch_theme tokyonight_moon
  assert_equals "$STATUS" 1 "$REPLY"
  assert_match "$REPLY" "^Error: Another theme switch is in progress[a-z ]*\$" "More than the error"
  assert_equals "$(config_state)" "$before" "Configs changed"
  assert_greater_than "$(wc -l <"$TEST_TMP_DIR/naps")" 50 "Times that it looked again"
  : >"$TEST_TMP_DIR/release"
  wait "$HOLDER"
}

# Only a running switch holds the lock. The file itself means nothing, whatever a
# switch that was killed or an earlier version has left in it.
test_lock_file_alone_blocks_nothing() {
  local -x ON_SLEEP
  local content
  fake_sleep "echo >>${(q)TEST_TMP_DIR}/waited"
  mkdir -p "$XDG_CACHE_HOME/theme"
  for content in "" "$$"; do
    print -rn -- "$content" >"$XDG_CACHE_HOME/theme/theme-switch.lock"
    PATH="$TEST_TMP_DIR/sleep:$PATH" switch_theme tokyonight_moon
    assert_switched_to tokyonight_moon
  done
  [[ ! -e "$TEST_TMP_DIR/waited" ]] || fail "It waited for the lock"
}

test_damaged_state_file_is_replaced() {
  switch_theme tokyonight_storm
  print -r -- 'export MACOS_THEME="oops' >"$XDG_CONFIG_HOME/theme/current-theme.sh"
  switch_theme tokyonight_storm
  assert_switched_to tokyonight_storm
  assert_not_contains "$REPLY" "Already using"
  switch_theme tokyonight_storm
  assert_switched_to tokyonight_storm
  assert_contains "$REPLY" "Already using theme: tokyonight_storm"
}

# One app that cannot be updated keeps the others as they are, and the terminal too.
test_failed_switch_changes_nothing() {
  (( EUID )) || { skip "root can write to every directory"; return; }
  local -x THEME_TTY="$TEST_TMP_DIR/colors"
  local previous before
  for previous in github_light ""; do
    rm -rf "$XDG_CONFIG_HOME"
    mkdir -p "$XDG_CONFIG_HOME/kitty"
    [[ -z "$previous" ]] || switch_theme "$previous"
    before="$(config_state)"
    : >"$THEME_TTY"
    chmod 500 "$XDG_CONFIG_HOME/kitty"
    switch_theme tokyonight_day
    chmod 700 "$XDG_CONFIG_HOME/kitty"
    assert_equals "$STATUS" 1 "$REPLY"
    assert_contains "$REPLY" "nothing was changed"
    assert_equals "$(config_state)" "$before" "Configs after '$previous'"
    assert_empty "$(<"$THEME_TTY")" "The terminal has the colors of the failed theme"
  done
  assert_empty "$(print -rl -- "$HOME"/.dotfiles*(N))" "Files left in the home directory"
}

# A damaged theme goes to no application, whichever of its files is missing.
test_theme_with_a_missing_file_changes_nothing() {
  local copy="$TEST_TMP_DIR/damaged" log="$XDG_CACHE_HOME/theme/theme-switch.log"
  local before file option
  mkdir -p "$copy/src/theme/nord" "$copy/config"
  cp "$SWITCHER" "$copy/src/theme/"
  cp "$DOTFILES_DIR/config/themes.json" "$copy/config/"
  switch_theme tokyonight_storm
  before="$(config_state)"
  for file in alacritty.toml kitty.conf starship.toml; do
    rm -rf "$copy/src/theme/nord/default"
    cp -R "$DOTFILES_DIR/src/theme/nord/default" "$copy/src/theme/nord/"
    rm "$copy/src/theme/nord/default/$file"
    STATUS=0
    REPLY="$("$copy/src/theme/switch-theme.sh" nord_default 2>&1 </dev/null)" || STATUS=$?
    assert_equals "$STATUS" 1 "$file: $REPLY"
    assert_contains "$REPLY" "nord/default/$file" "The missing file is not named"
    assert_contains "$REPLY" "nothing was changed" "$file"
    assert_contains "$(tail -n 2 "$log")" "nord/default/$file" "The log does not name the file"
    assert_equals "$(config_state)" "$before" "Configs without $file"
  done
  rm "$copy/src/theme/nord/default/tmux.conf"
  for option in --tmux "--local --tmux"; do
    STATUS=0
    REPLY="$("$copy/src/theme/switch-theme.sh" ${=option} nord_default 2>&1 </dev/null)" \
      || STATUS=$?
    assert_equals "$STATUS" 1 "$option: $REPLY"
    assert_contains "$REPLY" "tmux.conf not found" "$option"
  done
}

# The file commands of Linux and macOS have different options, so the size must not
# depend on them: this stat accepts none.
test_large_log_is_rotated() {
  local log="$XDG_CACHE_HOME/theme/theme-switch.log" stamp='\[[0-9-]{10} [0-9:]{8}\] \[INFO\]'
  mkdir -p "${log:h}" "$TEST_TMP_DIR/stat"
  print -r -- $'#!/bin/sh\nexit 1' >"$TEST_TMP_DIR/stat/stat"
  chmod +x "$TEST_TMP_DIR/stat/stat"
  head -c 1100000 /dev/zero | tr '\0' x >"$log"
  PATH="$TEST_TMP_DIR/stat:$PATH" switch_theme tokyonight_night
  assert_equals "$STATUS" 0 "$REPLY"
  assert_equals "$(($(wc -c <"$log.old")))" 1100000 "Size of the old log"
  assert_match "$(<"$log")" "^$stamp Switching to theme: tokyonight_night \(dark\)"

  PATH="$TEST_TMP_DIR/stat:$PATH" switch_theme tokyonight_day
  assert_equals "$(($(wc -c <"$log.old")))" 1100000 "A small log was rotated"
  assert_equals "$(grep -c 'Switching to theme' "$log")" 2 "Switches in the log"
}

test_verbose_names_every_file() {
  local option file
  switch_theme tokyonight_storm
  assert_not_contains "$REPLY" "$XDG_CONFIG_HOME" "Paths are printed without --verbose"
  for option in -v --verbose; do
    switch_theme "$option" tokyonight_storm
    assert_equals "$STATUS" 0 "$REPLY"
    for file in "$XDG_CONFIG_HOME"/**/*(.); do
      assert_contains "$REPLY"$'\n' "$file"$'\n' "$option"
    done
  done
}

# Other programs read DEBUG as well and give it other values, which a user may have exported.
test_only_1_turns_on_extra_output() {
  local name value quiet shown
  local -A extra=(DEBUG "DEBUG: Resolved alias -> tokyonight_storm" VERBOSE "$XDG_CONFIG_HOME")
  switch_theme storm
  switch_theme storm
  quiet="$REPLY"
  for name in DEBUG VERBOSE; do
    for value in 0 true knex:query '*'; do
      shown="$(export "$name=$value"; switch_theme storm; print -r -- "$STATUS $REPLY")"
      assert_equals "$shown" "0 $quiet" "$name='$value'"
    done
    shown="$(export "$name=1"; switch_theme storm; print -r -- "$STATUS $REPLY")"
    assert_contains "$shown" "$extra[$name]" "$name=1"
  done
}

# Run the picker with a stand-in for fzf: print one line and exit with a status.
# Usage: pick <exit status> <line>
pick() {
  mkdir -p "$TEST_TMP_DIR/fzf"
  [[ -e "$TEST_TMP_DIR/fzf/fzf" ]] || print -r -- '#!/bin/sh
cat >/dev/null
[ -z "$FZF_LINE" ] || printf "%s\n" "$FZF_LINE"
exit "$FZF_STATUS"' >"$TEST_TMP_DIR/fzf/fzf"
  chmod +x "$TEST_TMP_DIR/fzf/fzf"
  FZF_STATUS="$1" FZF_LINE="${2:-}" PATH="$TEST_TMP_DIR/fzf:$PATH" switch_theme --pick
}

test_picker_switches_to_the_selected_theme() {
  pick 0 $'nord_default\tNord\tdefault\tdark'
  assert_switched_to nord_default
}

# fzf exits with 130 after Escape, and with 1 after Enter when nothing matched.
test_cancelled_picker_restores_the_theme() {
  local fzf_status
  switch_theme tokyonight_day
  local before="$(config_state)"
  local -x THEME_TTY="$TEST_TMP_DIR/colors"
  for fzf_status in 130 1; do
    : >"$THEME_TTY"
    pick "$fzf_status"
    assert_equals "$STATUS" 0 "fzf status $fzf_status: $REPLY"
    assert_contains "$REPLY" "Cancelled - restored previous theme"
    assert_contains "$(<"$THEME_TTY")" $'\e]4;15;rgb:37/60/bf\a' "Colors sent to the terminal"
    assert_equals "$(config_state)" "$before" "The saved theme changed"
  done
}

# Without a saved theme, the terminal had the colors of its own configuration. The preview has
# changed all of them: the palette, the foreground, the background and the cursor. The colors of
# a saved theme that was removed since are not known any more, which comes to the same.
test_cancelled_picker_without_a_theme_resets_the_terminal() {
  local -x THEME_TTY="$TEST_TMP_DIR/colors"
  local saved before
  mkdir -p "$XDG_CONFIG_HOME/theme"
  for saved in "" 'export MACOS_THEME="nord_removed"'; do
    rm -f "$XDG_CONFIG_HOME/theme/current-theme.sh"
    [[ -z "$saved" ]] || print -r -- "$saved" >"$XDG_CONFIG_HOME/theme/current-theme.sh"
    before="$(config_state)"
    : >"$THEME_TTY"
    pick 130
    assert_equals "$STATUS" 0 "Saved '$saved': $REPLY"
    assert_equals "$REPLY" "Cancelled" "Saved '$saved'"
    assert_equals "${(V)$(<"$THEME_TTY")}" '^[]104^G^[]110^G^[]111^G^[]112^G' "Saved '$saved'"
    assert_equals "$(config_state)" "$before" "Saved '$saved': it saved a theme"
  done
}

test_failed_picker_is_an_error() {
  switch_theme tokyonight_day
  local before="$(config_state)"
  pick 2
  assert_equals "$STATUS" 1 "$REPLY"
  assert_not_contains "$REPLY" "Cancelled"
  assert_equals "$(config_state)" "$before" "The saved theme changed"
}

# Fill a directory with the basic tools and set REPLY to it. Used as PATH, it is
# a machine that lacks all others.
basic_tools() {
  REPLY="$TEST_TMP_DIR/basic"
  mkdir -p "$REPLY"
  local tool
  for tool in zsh env basename mkdir chmod cat date stat uname mktemp cp mv rm sed grep cut tr \
    touch; do
    ln -sf "$(whence -p "$tool")" "$REPLY/$tool"
  done
}

# Names, modes and shortcuts are all in themes.json, and jq is what reads it.
test_missing_jq_is_reported() {
  switch_theme tokyonight_day
  local before="$(config_state)" arguments bin
  basic_tools
  bin="$REPLY"
  for arguments in storm --list "--shell mocha" --auto --pick; do
    PATH="$bin" switch_theme ${=arguments}
    assert_equals "$STATUS" 1 "$arguments: $REPLY"
    assert_contains "$REPLY" "jq is required" "$arguments"
  done
  PATH="$bin" switch_theme -v storm
  assert_contains "$REPLY" "jq is required"
  assert_equals "$(config_state)" "$before" "Configs changed"
}

# Print the names of the variables that a file or stream exports.
exported_names() {
  sed -n 's/^export \([A-Z_]*\)=.*/\1/p' "$@" | sort
}

test_readme_lists_the_exported_variables() {
  local documented
  documented="$(sed -n '/^source .*current-theme.sh/,/^```/s/^# \([A-Z_]*\)=.*/\1/p' "$README" \
    | sort)"
  assert_contains "$documented" MACOS_THEME
  switch_theme storm
  assert_equals "$(exported_names "$XDG_CONFIG_HOME/theme/current-theme.sh")" "$documented" \
    "Saved for new shells"
  switch_theme --shell storm
  assert_equals "$(print -r -- "$REPLY" | exported_names)" "$documented" "Printed by --shell"
}

test_readme_lists_every_option() {
  local options option table
  switch_theme --help
  options=(${(uf)"$(print -r -- "$REPLY" | sed -n '/^OPTIONS:/,/^$/p' \
    | grep -oE '(^| )--?[a-z]+' | tr -d ' ')"})
  assert_greater_than "${#options}" 10
  table="$(sed -n '/^## Flags/,/^## /p' "$README")"
  for option in "${options[@]}" THEME_LIGHT THEME_DARK; do
    print -r -- "$table" | grep -qE -- "(^|[^a-z-])$option([^a-z]|\$)" \
      || fail "The README does not list $option"
  done
}

test_help_and_list() {
  switch_theme --help
  assert_equals "$STATUS" 0
  assert_contains "$REPLY" "Usage: switch-theme.sh"
  switch_theme --list catppuccin
  assert_equals "$STATUS" 0
  assert_contains "$REPLY" "catppuccin_mocha (dark)"
  assert_contains "$REPLY" "catppuccin_latte (light)"
  assert_not_contains "$REPLY" "tokyonight"
}

# theme_validator_test.zsh covers what it rejects.
test_validator_accepts_the_committed_themes() {
  local output rc=0
  output="$("$DOTFILES_DIR/src/theme/validate-themes.sh" 2>&1)" || rc=$?
  assert_equals "$rc" 0 "$output"
  assert_contains "$output" "No orphaned directories"
}

# A setting that nothing reads looks as if changing it had an effect, and a misspelled one is
# ignored without a word. The url alone is for people: it says where the palette comes from.
test_theme_list_has_only_known_settings() {
  assert_equals "$(jq -r '[
      (keys[] | "file: " + .),
      (.families[] | keys[] | "family: " + .),
      (.families[].variants[] | keys[] | "variant: " + .)
    ] | unique[]' "$DOTFILES_DIR/config/themes.json")" 'family: name
family: url
family: variants
file: $schema
file: aliases
file: defaults
file: families
variant: bat_theme
variant: mode
variant: neovim_colorscheme'
}

# tmux only accepts lowercase hex colors in every place the theme uses them.
test_tmux_colors_are_lowercase() {
  assert_empty "$(grep -lE '#[0-9a-fA-F]*[A-F]' "$DOTFILES_DIR"/src/theme/*/*/tmux.conf)"
}

test_palettes_have_the_same_keys() {
  local reference="$DOTFILES_DIR/src/theme/tokyonight/storm/colors.json" file
  local keys="$(jq -c keys "$reference")"
  assert_contains "$keys" '"bg"'
  for file in "$DOTFILES_DIR"/src/theme/*/*/colors.json; do
    assert_equals "$(jq -c keys "$file")" "$keys" "$file"
  done
}

run_test_functions
cleanup_test
run_tests
