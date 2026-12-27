#!/usr/bin/env zsh
# Running the test suite must not change the theme of the terminal it runs in.
#
# Each suite that executes the theme switcher is run inside a disposable "live"
# setup: its own HOME, tmux server and pseudo-terminal. Afterwards that setup
# must be exactly as it was. The suites run at the same time, each with a setup
# of its own, so one that leaks cannot hide another.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"
zmodload zsh/zpty zsh/zselect

describe "Theme isolation: tests leave the live theme alone"

setup_test

readonly SUITES=(
  unit/config/theme_test
  unit/config/theme_bat_test
  unit/config/theme_contrast_test
  unit/config/docs_commands_test
  unit/config/docs_guides_test
  unit/config/docs_setup_test
  unit/setup/theme_switcher_test
  unit/scripts/comprehensive_scripts_test
  unit/scripts/scripts_readme_test
  integration/theme_switching_test
  integration/theme_picker_test
  smoke/key_functionality_test
  stress/resilience_test
)

# Test files that call sandbox_theme and are not run here
readonly NOT_RUN=(
  performance/performance_test      # measures times, so it needs the machine for itself
  unit/config/docs_usage_tools_test # only reads --help
  unit/config/theme_completion_test # only reads --help, and completes command lines
  unit/config/theme_prompt_test     # starts starship and no switcher
  unit/framework/helpers_test       # tests sandbox_theme itself
)

typeset -A LIVE_TMUX # suite -> value of $TMUX inside its server
typeset -A OUTPUT    # suite -> everything it wrote to its terminal
typeset -a RUNNING   # suites that have not ended yet

# Every suite gets a directory in the sandbox for its live tmux server.
new_tmux_sandbox

# Closing the terminal of a suite sends HUP to the suite and what it started. A
# suite then stops its own tmux servers, and the sandbox is there until it has.
cleanup_live() {
  local suite
  owns_tmux_sandbox || return 0
  trap '' HUP INT TERM # a second signal must not end the programs that are started here
  for suite in "${RUNNING[@]}"; do
    zpty -d "$(id "$suite")"
  done
  RUNNING=()
  stop_tmux_sandbox 20
}
trap cleanup_live EXIT

# The name of a suite in paths and of its pseudo-terminal
id() { print -r -- "${SUITES[(Ie)$1]}"; }

live_home() { print -r -- "$TEST_TMP_DIR/live/$(id "$1")"; }

# The value of TMUX_TMPDIR for a suite
live_tmux_dir() { print -r -- "$TMUX_SANDBOX/$(id "$1")"; }

# Usage: live_tmux <suite> <tmux arguments...>
live_tmux() {
  local socket="$(live_tmux_dir "$1")/tmux-$UID/default"
  shift
  tmux -S "$socket" "$@"
}

start_live() {
  local suite="$1" home="$(live_home "$1")" file
  mkdir -p "$home/.config"/{alacritty,kitty,theme,tmux,wezterm} "$home/bin" "$home/tmp"
  for file in alacritty/theme.toml kitty/theme.conf theme/current-theme.sh \
    tmux/theme.conf wezterm/theme.lua starship.toml; do
    echo "# the user's theme" >"$home/.config/$file"
  done

  # The switcher reloads every kitty on the machine once pgrep has found one.
  # sandbox_theme puts another pgrep in front of this one.
  print -r -- "#!/bin/sh
echo \"pgrep \$*\" >>${(q)home}/kitty.log
exit 1" >"$home/bin/pgrep"
  chmod +x "$home/bin/pgrep"
  : >"$home/kitty.log"

  mkdir -p -m 700 "$(live_tmux_dir "$suite")/tmux-$UID"
  command -v tmux >/dev/null 2>&1 || return 0
  if live_tmux "$suite" -f /dev/null new-session -d -s live 2>/dev/null; then
    LIVE_TMUX[$suite]="$(live_tmux "$suite" \
      display-message -p -t live '#{socket_path},#{pid},0')"
  fi
}

# Print everything about the live setup that a theme switch would change.
live_state() {
  (cd "$(live_home "$1")/.config" && find . -type f -exec cksum {} + | sort -k3)
  [[ -n "${LIVE_TMUX[$1]:-}" ]] || return 0
  live_tmux "$1" show-options -g
  live_tmux "$1" show-options -t live
}

# The last line on the terminal of a suite
readonly ENDED='<<the suite has ended>>'

# macOS throws away what a terminal still holds about half a second after the last program on
# it has ended. So the shell of the terminal waits after the command, until wait_for_suites has
# read the last line and closes the terminal.
# Usage: start_on_terminal <suite> <command line>
start_on_terminal() {
  zpty -b "$(id "$1")" "$2; print -r -- ${(q)ENDED}; read -r"
  RUNNING+=("$1")
}

# Start a suite on a pseudo-terminal, as if from its live setup.
start_suite() {
  local suite="$1" home="$(live_home "$1")"
  start_on_terminal "$suite" "env -u XDG_CONFIG_HOME -u XDG_CACHE_HOME HOME=${(q)home} \
    PATH=${(q)home}/bin:${(q)PATH} TEST_TMP_DIR=${(q)home}/tmp \
    TMUX=${(q)LIVE_TMUX[$suite]:-} TMUX_TMPDIR=${(q)"$(live_tmux_dir "$suite")"} \
    TEST_DIR=${(q)TEST_DIR:A} DOTFILES_DIR=${(q)DOTFILES_DIR:A} \
    zsh ${(q)TEST_DIR:A}/${(q)suite}.zsh </dev/null"
}

# Collect the output of all suites until the last one has ended.
wait_for_suites() {
  local suite name chunk ended
  while (( ${#RUNNING} )); do
    for suite in "${RUNNING[@]}"; do
      name="$(id "$suite")"
      # A shell that was stopped prints no last line. Look before reading, so that nothing
      # written in between is lost.
      zpty -t "$name" && ended=0 || ended=1
      while zpty -rt "$name" chunk; do OUTPUT[$suite]+="$chunk"; done
      [[ "${OUTPUT[$suite]}" == *"$ENDED"* ]] && ended=1
      (( ended )) || continue
      zpty -d "$name"
      OUTPUT[$suite]="${OUTPUT[$suite]%%$ENDED*}"
      RUNNING=("${(@)RUNNING:#$suite}")
    done
    zselect -t 5 # hundredths of a second
  done
}

# A test that switches themes calls sandbox_theme, so its calls show which files belong here.
test_case "Every test file that calls sandbox_theme is in one of the lists"
callers=(${(f)"$(cd "$TEST_DIR" && grep -lE '^[^#]*sandbox_theme' */**/*.zsh)"})
callers=(${${callers%.zsh}:#(lib/*|unit/config/theme_isolation_test)})
listed=($SUITES $NOT_RUN)
missing=(${callers:|listed}) outdated=(${listed:|callers})
assert_empty "$missing" "Add these to SUITES, or to NOT_RUN with a reason" \
  && assert_empty "$outdated" "These are listed but do not call it" && pass

# A suite that skips ends at once, and on a busy machine its terminal is read much later.
test_case "What a command wrote is still there a second after it ended"
start_on_terminal ended-at-once "print -r -- 'written at once'"
zselect -t 100
wait_for_suites
assert_contains "${OUTPUT[ended-at-once]}" "written at once" && pass

typeset -A before
for suite in "${SUITES[@]}"; do
  start_live "$suite"
  before[$suite]="$(live_state "$suite")"
done
touch "$TEST_TMP_DIR/started"
for suite in "${SUITES[@]}"; do start_suite "$suite"; done
wait_for_suites

for suite in "${SUITES[@]}"; do
  test_case "$suite runs to its end"
  if [[ "${OUTPUT[$suite]}" == *PASSED*"Test Results"* ]]; then
    pass
  elif [[ "${OUTPUT[$suite]}" == *SKIPPED* ]]; then
    skip "${OUTPUT[$suite]##*SKIPPED}"
  else
    fail "It did not finish: ${OUTPUT[$suite][-300,-1]}"
  fi

  test_case "$suite leaves config files and tmux alone"
  after="$(live_state "$suite")"
  if [[ "${before[$suite]}" == "$after" ]]; then
    pass
  else
    fail "Live setup changed:"
    diff <(print -r -- "${before[$suite]}") <(print -r -- "$after") | head -12
  fi

  test_case "$suite does not look for a running kitty"
  assert_empty "$(<"$(live_home "$suite")/kitty.log")" && pass

  # Colour changes are OSC sequences (ESC ]), the test output itself has none.
  test_case "$suite sends no colour changes to the terminal"
  if [[ "${OUTPUT[$suite]}" == *$'\e]'* ]]; then
    fail "Theme colours were sent to the terminal"
  else
    pass
  fi
done

# A suite that generates themes has to do it in a copy, even when the result
# would be the same: the files are read by every shell and terminal.
test_case "No suite writes into src/theme"
assert_empty "$(find "$DOTFILES_DIR/src/theme" -newer "$TEST_TMP_DIR/started")" \
  "Changed while the suites ran. An edit by somebody else does this too: run the test again" && pass

cleanup_live
run_tests
