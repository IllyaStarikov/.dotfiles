#!/usr/bin/env zsh
# Behavioral tests for tmux-utils: exact status-line segments from canned system
# data, and how often the cached segments go back to the system for it.

source "$(dirname "$0")/../../lib/test_helpers.zsh"
zmodload zsh/datetime

TMUX_UTILS="$DOTFILES_DIR/src/scripts/tmux-utils"

WORK="$(mktemp -d "$TEST_TMP_DIR/tmux-utils.XXXXXX")"
export HOME="$WORK/home" ZDOTDIR="$WORK/home"
STUBS="$WORK/stubs"
NO_COMMANDS="$WORK/no-commands"
export CALLS="$WORK/calls"
mkdir -p "$HOME" "$STUBS" "$NO_COMMANDS"

# Each stub records its call, then prints the canned data of the current test.
write_stub() {
  print -r -- $'#!/bin/sh\necho "${0##*/} $*" >>"$CALLS"\n'"$2" >"$STUBS/$1"
  chmod +x "$STUBS/$1"
}

write_stub ps '[ "$*" = "-A -o %cpu=" ] || exit 64; printf "%s\n" $STUB_CPU'
write_stub sysctl '[ "$*" = "-n hw.ncpu" ] || exit 64; echo 8'
write_stub pmset '[ "$*" = "-g batt" ] || exit 64; printf "%s\n" "$STUB_BATTERY"'
write_stub vm_stat 'cat <<VM
Mach Virtual Memory Statistics: (page size of $STUB_PAGE_SIZE bytes)
Pages free:                              100000.
Pages active:                            200000.
Pages inactive:                          150000.
Pages speculative:                        10000.
Pages throttled:                              0.
Pages wired down:                        100000.
"Translation faults":               22320545096.
Pages stored in compressor:              999999.
Pages occupied by compressor:             62144.
VM'

# Start a test with an empty cache, no recorded calls and an empty Linux root.
fresh() {
  export XDG_RUNTIME_DIR="$(mktemp -d "$WORK/run.XXXXXX")"
  export TMUX_UTILS_ROOT="$XDG_RUNTIME_DIR/root"
  CACHE="$XDG_RUNTIME_DIR/tmux-utils-$UID"
  mkdir -p "$TMUX_UTILS_ROOT"
  : >"$CALLS"
}

# Run a segment as on the given platform, with $OUT, $ERR and $RC as the result.
# zsh sets OSTYPE itself, so the platform has to be chosen inside the shell.
run_as() {
  OUT="$(PATH="${RUN_PATH:-$STUBS:$PATH}" "$ZSH_BIN" -f -c 'OSTYPE=$1; source "$0" "$2"' \
    "$TMUX_UTILS" "$1" "$2" 2>"$WORK/err")"
  RC=$?
  ERR="$(<"$WORK/err")"
}
ZSH_BIN="$(whence -p zsh)"

call_count() {
  local -a calls=(${(f)"$(<"$CALLS")"})
  print -r -- ${#calls}
}

# Make a cache file look N seconds old.
age_file() {
  local stamp
  strftime -s stamp '%Y%m%d%H%M.%S' $((EPOCHSECONDS - $2))
  touch -t "$stamp" "$1"
}

test_macos_cpu_is_the_process_sum_per_core() {
  fresh
  STUB_CPU="100.5  99.5 40.0 7.9" run_as darwin25.0 cpu
  assert_equals "$OUT" "🧠 #[fg=green]■□□□#[default] #[fg=green,bold]30%#[default]"
  fresh
  STUB_CPU=780.0 run_as darwin25.0 cpu
  assert_equals "$OUT" "🧠 #[fg=red]■■■■#[default] #[fg=red,bold]97%#[default]"
  assert_empty "$ERR"
}

test_macos_memory_uses_the_page_size() {
  fresh
  STUB_PAGE_SIZE=16384 run_as darwin25.0 memory
  assert_equals "$OUT" "🐏 #[fg=green]■■□□#[default] #[fg=green,bold]5GB#[default]"
  assert_empty "$ERR"
  fresh
  STUB_PAGE_SIZE=4096 run_as darwin25.0 memory
  assert_equals "$OUT" "🐏 #[fg=green]■■□□#[default] #[fg=green,bold]1GB#[default]"
}

test_macos_battery_reads_pmset_once() {
  fresh
  STUB_BATTERY="Now drawing from 'Battery Power'
 -InternalBattery-0 (id=1)	42%; discharging; 3:10 remaining present: true" \
    run_as darwin25.0 battery
  assert_equals "$OUT" "🔋 #[fg=yellow]■■□□#[default] #[fg=yellow,bold]42%#[default]"
  assert_equals "$(<"$CALLS")" "pmset -g batt"
  fresh
  STUB_BATTERY="Now drawing from 'AC Power'
 -InternalBattery-0 (id=1)	100%; charged; 0:00 remaining present: true" \
    run_as darwin25.0 battery
  assert_equals "$OUT" "🔌 #[fg=green]■■■■#[default] #[fg=green,bold]100%#[default]"
  assert_empty "$ERR"
}

# The status line has room for one battery, and that is the one in the Mac.
test_macos_battery_is_the_internal_one() {
  local internal=" -InternalBattery-0 (id=1)	85%; discharging; 3:10 remaining present: true"
  local ups=" -Back-UPS ES 700G (id=2)	100%; charging present: true"
  local sources
  for sources in "$internal"$'\n'"$ups" "$ups"$'\n'"$internal"; do
    fresh
    STUB_BATTERY="Now drawing from 'Battery Power'"$'\n'"$sources" run_as darwin25.0 battery
    assert_equals "$OUT" "🔋 #[fg=green]■■■■#[default] #[fg=green,bold]85%#[default]"
    assert_empty "$ERR"
  done
  fresh
  STUB_BATTERY="Now drawing from 'AC Power'"$'\n'"$ups" run_as darwin25.0 battery
  assert_equals "$OUT" "🔌 #[fg=green]■■■■#[default] #[fg=green,bold]100%#[default]"
}

test_macos_without_a_battery() {
  fresh
  STUB_BATTERY="Now drawing from 'AC Power'" run_as darwin25.0 battery
  assert_equals "$OUT" "No battery"
  assert_empty "$ERR"
}

test_linux_cpu_is_the_change_since_the_last_sample() {
  fresh
  mkdir -p "$TMUX_UTILS_ROOT/proc"
  print -r -- $'cpu  100 0 100 700 100 0 0 0 0 0\ncpu0 1 1 1 1 1 1 1 0 0 0' \
    >"$TMUX_UTILS_ROOT/proc/stat"
  run_as linux-gnu cpu
  assert_equals "$OUT" "🧠 #[fg=green]□□□□#[default] #[fg=green,bold]20%#[default]"
  # 1000 more ticks, 400 of them idle.
  print -r -- "cpu  500 0 300 1000 200 0 0 0 0 0" >"$TMUX_UTILS_ROOT/proc/stat"
  age_file "$CACHE/cpu" 60
  run_as linux-gnu cpu
  assert_equals "$OUT" "🧠 #[fg=yellow]■■□□#[default] #[fg=yellow,bold]60%#[default]"
  assert_empty "$ERR"
}

test_linux_memory_leaves_out_reclaimable_pages() {
  fresh
  mkdir -p "$TMUX_UTILS_ROOT/proc"
  cat >"$TMUX_UTILS_ROOT/proc/meminfo" <<'MEM'
MemTotal:       16777216 kB
MemFree:         1048576 kB
MemAvailable:    3145728 kB
Buffers:          524288 kB
Cached:          1572864 kB
SwapCached:       999999 kB
SReclaimable:    1048576 kB
MEM
  # The numbers need no command such as bc, which a small Linux system may not have.
  mkdir -p "$CACHE"
  RUN_PATH="$NO_COMMANDS" run_as linux-gnu memory
  assert_equals "$OUT" "🐏 #[fg=yellow]■■■□#[default] #[fg=yellow,bold]12GB#[default]"
  assert_empty "$ERR"
}

test_linux_battery() {
  fresh
  local power="$TMUX_UTILS_ROOT/sys/class/power_supply"
  mkdir -p "$power/BAT0" "$power/ADP1"
  echo 20 >"$power/BAT0/capacity"
  echo 0 >"$power/ADP1/online"
  run_as linux-gnu battery
  assert_equals "$OUT" "🪫 #[fg=red]■□□□#[default] #[fg=red,bold]20%#[default]"
  echo 1 >"$power/ADP1/online"
  age_file "$CACHE/battery" 60
  run_as linux-gnu battery
  assert_equals "$OUT" "🔌 #[fg=red]■□□□#[default] #[fg=red,bold]20%#[default]"
  assert_empty "$ERR"
}

test_linux_without_a_battery() {
  fresh
  run_as linux-gnu battery
  assert_equals "$OUT" "No battery"
  assert_empty "$ERR"
}

# Bars and colors change right above 24, 49, 74 and 89 percent of the 8 stub cores.
test_cpu_thresholds() {
  local percent bars bar_color text_color
  for percent bars bar_color text_color in \
    0 □□□□ green green 24 □□□□ green green 25 ■□□□ green green 49 ■□□□ green green \
    50 ■■□□ yellow yellow 74 ■■□□ yellow yellow 75 ■■■□ yellow yellow \
    89 ■■■□ yellow yellow 90 ■■■■ red red; do
    fresh
    STUB_CPU=$((percent * 8)).0 run_as darwin25.0 cpu
    assert_equals "$OUT" \
      "🧠 #[fg=$bar_color]$bars#[default] #[fg=$text_color,bold]$percent%#[default]"
  done
}

# On Linux the used share is set directly: 100 GB in total, so percent equals GB.
test_memory_thresholds() {
  local percent bars bar_color text_color
  for percent bars bar_color text_color in \
    24 □□□□ green green 25 ■□□□ green green 49 ■□□□ green green 50 ■■□□ green green \
    74 ■■□□ green green 75 ■■■□ yellow yellow 89 ■■■□ yellow yellow 90 ■■■■ red red; do
    fresh
    mkdir -p "$TMUX_UTILS_ROOT/proc"
    print -rl -- "MemTotal: $((100 << 20)) kB" "MemFree: $(((100 - percent) << 20)) kB" \
      "Buffers: 0 kB" "Cached: 0 kB" "SReclaimable: 0 kB" >"$TMUX_UTILS_ROOT/proc/meminfo"
    run_as linux-gnu memory
    assert_equals "$OUT" \
      "🐏 #[fg=$bar_color]$bars#[default] #[fg=$text_color,bold]${percent}GB#[default]"
  done
}

test_battery_thresholds() {
  local percent icon bars color
  for percent icon bars color in \
    10 🪫 □□□□ red 11 🪫 ■□□□ red 24 🪫 ■□□□ red 25 🔋 ■■□□ yellow 49 🔋 ■■□□ yellow \
    50 🔋 ■■■□ green 74 🔋 ■■■□ green 75 🔋 ■■■■ green; do
    fresh
    STUB_BATTERY="'Battery Power' $percent%; discharging" run_as darwin25.0 battery
    assert_equals "$OUT" \
      "$icon #[fg=$color]$bars#[default] #[fg=$color,bold]$percent%#[default]"
  done
}

# Nothing is canned here, so this covers the platform the tests run on.
test_this_machine_has_cpu_and_memory_segments() {
  local segment pattern bars='#\[fg=[a-z]+\][■□]+#\[default\] #\[fg=[a-z]+,bold\]'
  for segment pattern in cpu '[0-9]+%#' memory '[0-9]+GB#'; do
    fresh
    OUT="$(env -u TMUX_UTILS_ROOT "$TMUX_UTILS" $segment 2>"$WORK/err")"
    assert_equals "$?" 0 "$segment status"
    assert_match "$OUT" "^[^ ]+ $bars$pattern"
    assert_empty "$(<"$WORK/err")"
  done
}

# With no commands on PATH, anything but a builtin would leave an error.
test_a_cache_hit_runs_no_commands() {
  local segment cold
  export STUB_CPU=80 STUB_PAGE_SIZE=16384 STUB_BATTERY="'AC Power' 55%;"
  for segment in cpu memory battery; do
    fresh
    run_as darwin25.0 $segment
    cold="$OUT"
    assert_not_empty "$cold" "$segment printed nothing"
    RUN_PATH="$NO_COMMANDS" run_as darwin25.0 $segment
    assert_equals "$OUT" "$cold" "$segment from the cache"
    assert_empty "$ERR" "$segment from the cache ran a command"
  done
}

test_cache_lifetimes() {
  local segment file fresh_age stale_age before
  export STUB_CPU=80 STUB_PAGE_SIZE=16384 STUB_BATTERY="'AC Power' 55%;"
  for segment file fresh_age stale_age in cpu cpu 6 11 memory mem 6 11 battery battery 25 31; do
    fresh
    run_as darwin25.0 $segment
    before="$(call_count)"
    assert_greater_than "$before" 0 "$segment asked the system nothing"
    age_file "$CACHE/$file" $fresh_age
    run_as darwin25.0 $segment
    assert_equals "$(call_count)" "$before" "$segment, ${fresh_age}s old, is still fresh"
    age_file "$CACHE/$file" $stale_age
    run_as darwin25.0 $segment
    assert_equals "$(call_count)" "$((before * 2))" "$segment, ${stale_age}s old, is stale"
  done
}

# A full disk can leave an empty file behind.
test_an_empty_cache_file_is_a_miss() {
  fresh
  mkdir -p "$CACHE"
  : >"$CACHE/cpu"
  : >"$CACHE/mem"
  STUB_CPU=80 run_as darwin25.0 cpu
  assert_contains "$OUT" "10%"
  assert_empty "$ERR"
  STUB_PAGE_SIZE=16384 run_as darwin25.0 memory
  assert_contains "$OUT" "5GB"
  assert_empty "$ERR"
}

# A client that opened the cache before a refresh must still get a whole value.
test_a_refresh_replaces_the_cache_file() {
  local reader
  fresh
  STUB_CPU=80 run_as darwin25.0 cpu
  age_file "$CACHE/cpu" 60
  exec {reader}<"$CACHE/cpu"
  STUB_CPU=160 run_as darwin25.0 cpu
  assert_contains "$OUT" "20%"
  assert_equals "$(cat <&$reader)" 10 "the file was rewritten under its reader"
  exec {reader}<&-
  assert_equals "$(<"$CACHE/cpu")" 20
  assert_equals "$(ls -A "$CACHE")" cpu "a temporary file was left behind"
}

test_the_cache_directory_is_private() {
  fresh
  STUB_CPU=80 run_as darwin25.0 cpu
  assert_contains "$(ls -ld "$CACHE")" "drwx------"
}

# Make a directory with a fresh value for every segment, and set $PLANTED to its contents.
plant_cache() {
  local file value
  mkdir -p "$1"
  for file value in cpu 77 mem "77 77" battery planted cpu_prev_total 900 cpu_prev_idle 700; do
    print -r -- "$value" >"$1/$file"
  done
  PLANTED="$(cat "$1"/*)"
}

# In /tmp another user could have made the directory first, as a link too. What is in it
# must not be shown, and nothing may be written to it. That the directory has to belong to
# the user is not covered: it takes a second user to make another one.
test_a_cache_directory_that_is_a_link_is_not_used() {
  local segment expected
  export STUB_CPU=80 STUB_PAGE_SIZE=16384 STUB_BATTERY="'AC Power' 55%;"
  for segment expected in cpu 10% memory 5GB battery 55%; do
    fresh
    plant_cache "$WORK/planted.$segment"
    ln -s "$WORK/planted.$segment" "$CACHE"
    run_as darwin25.0 $segment
    assert_contains "$OUT" "$expected" "$segment"
    assert_empty "$ERR" "$segment"
    assert_equals "$(cat "$WORK/planted.$segment"/*)" "$PLANTED" "$segment wrote to it"
  done
  fresh
  plant_cache "$WORK/planted.linux"
  ln -s "$WORK/planted.linux" "$CACHE"
  mkdir -p "$TMUX_UTILS_ROOT/proc"
  print -r -- "cpu  100 0 100 700 100 0 0 0 0 0" >"$TMUX_UTILS_ROOT/proc/stat"
  run_as linux-gnu cpu
  assert_contains "$OUT" "20%"
  assert_empty "$ERR"
  assert_equals "$(cat "$WORK/planted.linux"/*)" "$PLANTED" "cpu on Linux wrote to it"
}

test_segments_work_without_a_cache_directory() {
  fresh
  : >"$XDG_RUNTIME_DIR/file"
  XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR/file" STUB_CPU=80 run_as darwin25.0 cpu
  assert_contains "$OUT" "10%"
  assert_empty "$ERR"
}

# zsh evaluates the value of a variable in $((...)) as an expression, in which a subscript
# can run commands.
test_linux_cpu_ignores_a_last_sample_that_is_no_number() {
  local file
  for file in cpu_prev_total cpu_prev_idle; do
    fresh
    mkdir -p "$TMUX_UTILS_ROOT/proc" "$CACHE"
    print -r -- "cpu  100 0 100 700 100 0 0 0 0 0" >"$TMUX_UTILS_ROOT/proc/stat"
    print 900 | tee "$CACHE/cpu_prev_total" >"$CACHE/cpu_prev_idle"
    print -r -- "path[\$(echo >${(q)WORK}/executed)1]" >"$CACHE/$file"
    run_as linux-gnu cpu
    [[ ! -e "$WORK/executed" ]] || fail "the contents of $file were executed"
    rm -f "$WORK/executed"
    assert_equals "$OUT" "🧠 #[fg=green]□□□□#[default] #[fg=green,bold]20%#[default]" "$file"
    assert_empty "$ERR" "$file"
    assert_equals "$(<"$CACHE/cpu_prev_total") $(<"$CACHE/cpu_prev_idle")" "1000 800" "$file"
  done
}

# Run the clock with a timezone in which it is now the given time of day.
clock_at() {
  local offset=$(($1 * 3600 + $2 * 60 + 30 - EPOCHSECONDS % 86400)) sign=-
  ((offset < 0)) && sign=+ && offset=$((-offset))
  local tz="TST$sign$((offset / 3600)):$((offset % 3600 / 60)):$((offset % 60))"
  RUN_PATH="$NO_COMMANDS" TZ="$tz" run_as "$OSTYPE" clock
}

test_clock_face_is_the_nearest_half_hour() {
  local hour minute expected
  fresh
  for hour minute expected in \
    0 10 "🕛 00:10" 1 14 "🕐 01:14" 3 15 "🕞 03:15" 8 9 "🕗 08:09" 9 44 "🕤 09:44" \
    11 50 "🕛 11:50" 12 45 "🕐 12:45" 22 30 "🕥 22:30" 23 59 "🕛 23:59"; do
    clock_at $hour $minute
    assert_equals "$OUT" "$expected"
    assert_empty "$ERR" "the clock ran a command"
  done
}

test_help_prints_the_usage_and_asks_the_system_nothing() {
  local flag
  for flag in --help -h; do
    fresh
    run_as "$OSTYPE" $flag
    assert_equals "$RC" 0 "$flag status"
    assert_contains "$OUT" "Usage: tmux-utils {cpu|memory|battery|clock}"
    assert_empty "$ERR" "$flag wrote to stderr"
    assert_empty "$(<"$CALLS")" "$flag ran a command"
    assert_equals "$(ls -A "$XDG_RUNTIME_DIR")" root "$flag left files behind"
  done
}

# tmux shows what a segment prints on stdout, so a mistake must not end up there.
test_a_wrong_argument_is_an_error_on_stderr() {
  local argument
  for argument in --bogus teleport ""; do
    fresh
    run_as "$OSTYPE" "$argument"
    assert_equals "$RC" 1 "status for '$argument'"
    assert_empty "$OUT" "'$argument' wrote to stdout"
    assert_contains "$ERR" "Usage: tmux-utils"
    assert_empty "$(<"$CALLS")" "'$argument' ran a command"
    if [[ -n "$argument" ]]; then
      assert_contains "$ERR" "Unknown argument: $argument"
    else
      assert_not_contains "$ERR" "Unknown argument"
    fi
  done
}

test_the_usage_text_lists_every_segment() {
  setopt local_options extended_glob
  local segment
  fresh
  run_as "$OSTYPE" --help
  local -a listed=(${${(M)${(f)OUT}:#  [a-z]*}[@]/(#b)  ([a-z]##)*/$match[1]})
  assert_equals "$listed" "cpu memory battery clock"
  export STUB_CPU=80 STUB_PAGE_SIZE=16384 STUB_BATTERY="'AC Power' 55%;"
  for segment in $listed; do
    run_as darwin25.0 $segment
    assert_equals "$RC" 0 "$segment status"
    assert_not_empty "$OUT" "$segment printed nothing"
    assert_empty "$ERR" "$segment wrote to stderr"
  done
}

describe "tmux-utils"
run_test_functions
rm -rf "$WORK"
run_tests
