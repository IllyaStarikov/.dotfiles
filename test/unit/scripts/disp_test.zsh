#!/usr/bin/env zsh
# Test suite for the unified `disp` macOS display utility and `_disp` completion.
# Exercises syntax, help, compinit registration, duration/flag validation,
# signal cleanup, and mocked macOS execution (`caffeinate`, `pmset`, `ioreg`).

source "$(dirname "$0")/../../lib/test_helpers.zsh"
source "${TEST_DIR}/lib/press_tab.zsh"

SCRIPT="${DOTFILES_DIR}/src/scripts/disp"
COMPLETION="${DOTFILES_DIR}/src/zsh/completions/_disp"

# An empty HOME keeps the owner's zshenv from reordering PATH, so the stubs win.
export HOME="${TEST_TMP_DIR}/disp_home" ZDOTDIR="${TEST_TMP_DIR}/disp_home"
mkdir -p "${HOME}"

# Hard wall-clock cap so a regression can never stall the test runner. Every command here ends
# by itself within 9 seconds, and most at once, but a busy machine can be many times slower.
if command -v gtimeout >/dev/null 2>&1; then
  _CAP=(gtimeout --kill-after=5 20)
elif command -v timeout >/dev/null 2>&1; then
  _CAP=(timeout --kill-after=5 20)
else
  _CAP=()
fi

# Capture output via a temp file (avoids pipe hangs if a child survives).
# Sets $_LAST_RC and $_LAST_OUT in the caller's shell.
_LAST_RC=0
_LAST_OUT=""
_run_capture() {
  local out="${TEST_TMP_DIR}/_disp_out.$$"
  "${_CAP[@]}" "$@" >"${out}" 2>&1 </dev/null
  _LAST_RC=$?
  _LAST_OUT="$(cat "${out}" 2>/dev/null)"
  rm -f "${out}"
}

# Create a sandboxed bin dir with stub `caffeinate`, `pmset`, and `ioreg`
# that log every invocation to $MOCK_LOG and behave deterministically.
MOCK_BIN=""
MOCK_LOG=""
setup_macos_mocks() {
  MOCK_BIN="${TEST_TMP_DIR}/mock_bin_$$"
  MOCK_LOG="${TEST_TMP_DIR}/mock_calls_$$.log"
  rm -rf "${MOCK_BIN}" "${MOCK_LOG}"
  mkdir -p "${MOCK_BIN}"
  : >"${MOCK_LOG}"

  cat >"${MOCK_BIN}/caffeinate" <<'EOF'
#!/usr/bin/env zsh
echo "caffeinate $*" >> "${MOCK_LOG_PATH}"
if [[ -n "${MOCK_CAFFEINATE_PIDFILE:-}" && "$*" != *"-u -t 1"* ]]; then
  echo "$$" > "${MOCK_CAFFEINATE_PIDFILE}"
fi
for ((i = 1; i <= $#; i++)); do
  if [[ "${argv[$i]}" == "--" ]]; then
    shift "$i"
    exec "$@"
  fi
done
# Like the real tool, stop at the end of the hold or when the -w process is gone.
if [[ -n "${MOCK_CAFFEINATE_SLEEP:-}" && "$*" != *"-u -t 1"* ]]; then
  watched=""
  ((${argv[(I)-w]})) && watched="${argv[${argv[(I)-w]} + 1]}"
  while ((SECONDS < MOCK_CAFFEINATE_SLEEP)); do
    [[ -z "${watched}" ]] || kill -0 "${watched}" 2>/dev/null || break
    sleep 0.05
  done
fi
# Longer than the cap, so that a disp that waits for the pulse does not get away with it.
if [[ -n "${MOCK_PULSE_GATE:-}" && "$*" == *"-u -t 1"* ]]; then
  while [[ ! -e "${MOCK_PULSE_GATE}" ]] && ((SECONDS < 30)); do
    sleep 0.05
  done
fi
[[ "$*" == *"-u -t 1"* ]] && exit 0
exit "${MOCK_CAFFEINATE_RC:-0}"
EOF

  cat >"${MOCK_BIN}/pmset" <<'EOF'
#!/usr/bin/env zsh
echo "pmset $*" >> "${MOCK_LOG_PATH}"
if [[ "$1" == "-g" && "${2:-}" == "assertions" ]]; then
  if [[ "${MOCK_ASSERTIONS_EMPTY:-0}" == "1" ]]; then
    echo "2026-11-20 10:00:00 -0800"
    echo "Assertion status system-wide:"
  else
    local d_type="PreventUserIdleDisplaySleep"
    local s_type="PreventUserIdleSystemSleep"
    local chrome="Google Chrome Helper (Renderer)"
    echo "2026-11-20 10:00:00 -0800"
    echo "Assertion status system-wide:"
    echo "   pid 4242(caffeinate): [0x0001] 00:10:00 ${d_type} named: \"caffeinate tool\""
    echo "   pid 9999(${chrome}): [0x0003] 00:02:00 ${d_type} named: \"Playing video\""
    echo "   pid 4242(caffeinate): [0x0002] 00:10:00 ${s_type} named: \"caffeinate tool\""
    echo "   pid 4343(SomeApp): [0x0004] 23:18:02 NoIdleSleepAssertion named: \"Electron\""
  fi
elif [[ "$1" == "-g" ]]; then
  cat <<PMSETEOF
System-wide power settings:
Currently in use:
 standby              1
 Sleep On Power Button 1
 hibernatefile        /var/vm/sleepimage
 displaysleep         ${MOCK_DISPLAYSLEEP:-10}
 sleep                ${MOCK_SLEEP:-15}
PMSETEOF
elif [[ "$1" == "displaysleepnow" ]]; then
  zmodload zsh/datetime
  [[ -e "${MOCK_LOG_PATH}.slept" ]] || echo "$EPOCHREALTIME" >"${MOCK_LOG_PATH}.slept"
  if [[ -n "${MOCK_PMSET_SLEEP:-}" ]]; then
    sleep "${MOCK_PMSET_SLEEP}"
  fi
  # Like the real tool, end with status 0 when macOS refuses.
  if (($(grep -c displaysleepnow "${MOCK_LOG_PATH}") <= ${MOCK_PMSET_REFUSALS:-0})); then
    echo "pmset: Failed to put the display to sleep, error 1004" >&2
    exit 0
  fi
  exit "${MOCK_PMSET_RC:-0}"
fi
exit 0
EOF

  cat >"${MOCK_BIN}/ioreg" <<'EOF'
#!/usr/bin/env zsh
idle_ns="${MOCK_HID_IDLE_NS:-5000000000}"
# One key press, this many seconds after the display first went to sleep.
if [[ -n "${MOCK_INPUT_AFTER:-}" ]]; then
  zmodload zsh/datetime
  slept="$(<"${MOCK_LOG_PATH}.slept")"
  idle_ns=$(((EPOCHREALTIME - slept - MOCK_INPUT_AFTER) * 1000000000))
  ((idle_ns < 0)) && idle_ns=900000000000
  idle_ns="${idle_ns%.*}"
fi
echo "    |   \"HIDIdleTime\" = ${idle_ns}"
EOF

  chmod +x "${MOCK_BIN}/caffeinate" "${MOCK_BIN}/pmset" "${MOCK_BIN}/ioreg"
}

# Wait until $1 is a non-empty file.
_wait_for_file() {
  local tries=0
  while [[ ! -s "$1" ]] && ((tries++ < 200)); do
    sleep 0.05
  done
  [[ -s "$1" ]]
}

# Wait until process $1 is gone.
_wait_until_gone() {
  local tries=0
  while kill -0 "$1" 2>/dev/null && ((tries++ < 200)); do
    sleep 0.05
  done
  ! kill -0 "$1" 2>/dev/null
}

_run_mocked() {
  PATH="${MOCK_BIN}:${PATH}" \
    MOCK_LOG_PATH="${MOCK_LOG}" \
    DISP_ALLOW_NON_MACOS=1 \
    _run_capture "${SCRIPT}" "$@"
}

describe "disp utility & _disp completion"

# ============================================================================
# 1. Static & Completion Checks
# ============================================================================

test_static_and_completion() {
  test_case "disp: exists and is executable"
  if [[ -f "${SCRIPT}" && -x "${SCRIPT}" ]]; then
    pass "Present and executable"
  else
    fail "Missing or not executable: ${SCRIPT}"
  fi

  test_case "disp: passes zsh -n syntax check"
  if zsh -n "${SCRIPT}" 2>/dev/null; then
    pass "Valid zsh syntax"
  else
    fail "Syntax error in ${SCRIPT}"
  fi

  test_case "disp: sources shared lib/init.zsh"
  if grep -q "lib/init.zsh" "${SCRIPT}"; then
    pass "Sources lib/init.zsh"
  else
    fail "Does not source lib/init.zsh"
  fi

  test_case "_disp completion: exists, has #compdef disp, and passes zsh -n"
  if [[ -f "${COMPLETION}" ]] \
    && [[ "$(head -n1 "${COMPLETION}")" == "#compdef disp" ]] \
    && zsh -n "${COMPLETION}" 2>/dev/null; then
    pass "_disp completion valid"
  else
    fail "_disp completion missing or invalid: ${COMPLETION}"
  fi

  test_case "_disp completion: registers cleanly with zsh compinit"
  local dump_file="${TEST_TMP_DIR}/_zcompdump_disp.$$"
  local comp_reg=""
  comp_reg="$(zsh -c "
    fpath=('${DOTFILES_DIR}/src/zsh/completions' \$fpath)
    autoload -Uz compinit
    compinit -i -d '${dump_file}' >/dev/null 2>&1
    print -r -- \"\${_comps[disp]:-}\"
  " 2>/dev/null)"
  rm -f "${dump_file}" "${dump_file}.zwc"
  if [[ "${comp_reg}" == "_disp" ]]; then
    pass "compinit registered _comps[disp]=_disp"
  else
    fail "compinit did not register _disp (got '${comp_reg}')"
  fi

  test_case "displaysleep legacy script is removed"
  if [[ ! -e "${DOTFILES_DIR}/src/scripts/displaysleep" ]]; then
    pass "Legacy displaysleep removed"
  else
    fail "Legacy displaysleep still exists"
  fi
}

test_completion_offers() {
  if ! zmodload zsh/zpty 2>/dev/null; then
    test_case "disp <Tab>: completes flags and values"
    skip "this zsh has no zsh/zpty module"
    return
  fi
  cat >"${ZDOTDIR}/.zshrc" <<EOF
fpath=(${(q)COMPLETION:h} \$fpath)
autoload -Uz compinit && compinit -u -D
source \$ZDOTDIR/tab.zsh
EOF
  local typed="" expected="" word="" missing=""
  local -a OFFERED=()
  for typed expected in \
    'disp ' 'wake awake sleep off status help' \
    'disp wake ' '15m 1h30m 8h' \
    'disp wake -' '-d -f --for --duration --pid --display-only --ac-system --no-wake-pulse' \
    'disp awake --for ' '15m 1h30m 8h' \
    'disp sleep -' '--for --grace --timeout --poll --resleep-interval --keep-awake --once' \
    'disp sleep -d ' '15m 1h30m 8h' \
    'disp sleep --grace ' '3s 5s 10s 15s 30s' \
    'disp sleep -t ' '3s 5s 10s 15s 30s' \
    'disp sleep -r ' '15s 30s 1m 2m' \
    'disp off -' '--help --quiet'; do
    test_case "${typed}<Tab>: offers ${expected}"
    press_tab "${typed}"
    missing=""
    for word in ${=expected}; do
      ((${OFFERED[(Ie)${word}]})) || missing+=" ${word}"
    done
    if [[ -z "${missing}" && "${OFFERED}" != *"invalid argument"* ]]; then
      pass
    else
      fail "Missing:${missing}; zsh printed: ${(V)OFFERED}"
    fi
  done
}

# ============================================================================
# 2. Help, Platform Guard & Subcommand Dispatch Checks
# ============================================================================

test_help_and_dispatch() {
  test_case "disp: top-level --help exits 0 and lists subcommands"
  _run_capture "${SCRIPT}" --help
  if ((_LAST_RC == 0)) \
    && [[ "${_LAST_OUT}" == *"wake"* ]] \
    && [[ "${_LAST_OUT}" == *"sleep"* ]] \
    && [[ "${_LAST_OUT}" == *"off"* ]] \
    && [[ "${_LAST_OUT}" == *"status"* ]]; then
    pass "Top-level help complete"
  else
    fail "Unexpected --help result (rc=${_LAST_RC})"
  fi

  test_case "disp: subcommand --help works for wake, awake, sleep, off, status"
  local sub="" ok=1
  for sub in wake awake sleep off status; do
    _run_capture "${SCRIPT}" "${sub}" --help
    if ((_LAST_RC != 0)) || [[ "${_LAST_OUT}" != *"Usage:"* ]]; then
      ok=0
      break
    fi
  done
  if ((ok)); then
    pass "All subcommand --help paths green"
  else
    fail "Subcommand --help failed for ${sub}"
  fi

  test_case "disp: 'disp help wake' prints wake help"
  _run_capture "${SCRIPT}" help wake
  if ((_LAST_RC == 0)) && [[ "${_LAST_OUT}" == *"disp wake"* ]]; then
    pass "'disp help wake' works"
  else
    fail "'disp help wake' failed"
  fi

  test_case "disp: bare invocation with no args exits MISUSE (2) safely"
  _run_capture "${SCRIPT}"
  if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == *"Usage:"* ]]; then
    pass "Bare invocation exits 2 with usage"
  else
    fail "Expected exit 2 with usage, got rc=${_LAST_RC}"
  fi

  test_case "disp: unknown subcommand rejected with MISUSE (2)"
  _run_capture "${SCRIPT}" teleport
  if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == *"Unknown subcommand"* ]]; then
    pass "Unknown subcommand rejected"
  else
    fail "Expected Unknown subcommand rc=2, got rc=${_LAST_RC}"
  fi

  if [[ "$(uname -s)" != "Darwin" ]]; then
    test_case "disp: rejects execution on non-macOS when mock override is unset"
    DISP_ALLOW_NON_MACOS=0 _run_capture "${SCRIPT}" off
    if ((_LAST_RC == 1)) && [[ "${_LAST_OUT}" == *"macOS-only"* ]]; then
      pass "Non-macOS guard enforced"
    else
      fail "Expected macOS-only error rc=1, got rc=${_LAST_RC}"
    fi
  fi
}

# A mistake at the command line gets one line. The call stack is for debugging disp.
test_call_stack_only_on_request() {
  test_case "disp: a misuse error is a single line"
  _run_capture env LOG_LEVEL=INFO DIE_STACK_TRACE= "${SCRIPT}" teleport
  if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == "[ERROR] Unknown subcommand: 'teleport'"* ]] \
    && [[ "${_LAST_OUT}" != *$'\n'* ]]; then
    pass
  else
    fail "Expected one line and rc=2, got rc=${_LAST_RC}: ${_LAST_OUT}"
  fi

  local setting=""
  for setting in LOG_LEVEL=DEBUG DIE_STACK_TRACE=1; do
    test_case "disp: ${setting} adds the call stack to an error"
    _run_capture env LOG_LEVEL=INFO DIE_STACK_TRACE= "${setting}" "${SCRIPT}" teleport
    if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == *"Unknown subcommand"* ]] \
      && [[ "${_LAST_OUT}" == *$'\nStack trace:\n'*"/disp:"*" in main"* ]]; then
      pass
    else
      fail "Expected a call stack and rc=2, got rc=${_LAST_RC}: ${_LAST_OUT}"
    fi
  done
}

# ============================================================================
# 3. Duration & Flag Validation Checks
# ============================================================================

test_validation() {
  test_case "disp wake: rejects invalid duration strings"
  local bad="" ok=1
  for bad in abc 0h 0s 0.00001s -5m 10ms 1h30 8w; do
    _run_capture "${SCRIPT}" wake "${bad}"
    if ((_LAST_RC != 2)); then
      ok=0
      break
    fi
  done
  if ((ok)); then
    pass "All malformed/zero durations rejected with exit 2"
  else
    fail "Duration '${bad}' was not rejected with exit 2 (rc=${_LAST_RC})"
  fi

  test_case "disp wake: rejects duplicate positional + --for duration"
  _run_capture "${SCRIPT}" wake 8h --for 2h
  if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == *"twice"* ]]; then
    pass "Duplicate duration rejected"
  else
    fail "Duplicate duration not rejected (rc=${_LAST_RC})"
  fi

  test_case "disp wake: rejects combining duration with -- command"
  _run_capture "${SCRIPT}" wake 8h -- true
  if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == *"Choose only one"* ]]; then
    pass "Mutually exclusive duration + command rejected"
  else
    fail "Expected mutual-exclusion error (rc=${_LAST_RC})"
  fi

  test_case "disp wake: rejects combining duration with --pid"
  _run_capture "${SCRIPT}" wake 8h --pid 1234
  if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == *"Choose only one"* ]]; then
    pass "Mutually exclusive duration + --pid rejected"
  else
    fail "Expected mutual-exclusion error (rc=${_LAST_RC})"
  fi

  test_case "disp wake: rejects empty command after --"
  _run_capture "${SCRIPT}" wake --
  if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == *"Missing command"* ]]; then
    pass "Empty '--' rejected"
  else
    fail "Empty '--' not rejected (rc=${_LAST_RC})"
  fi

  test_case "disp wake: rejects non-numeric --pid"
  _run_capture "${SCRIPT}" wake --pid notapid
  if ((_LAST_RC == 2)) && [[ "${_LAST_OUT}" == *"Invalid"* ]]; then
    pass "Non-numeric --pid rejected"
  else
    fail "Non-numeric --pid not rejected (rc=${_LAST_RC})"
  fi

  test_case "disp sleep: rejects --poll 0 and --once with duration"
  _run_capture "${SCRIPT}" sleep --poll 0
  local rc1=$_LAST_RC
  _run_capture "${SCRIPT}" sleep 2h --once
  local rc2=$_LAST_RC
  if ((rc1 == 2 && rc2 == 2)); then
    pass "Invalid sleep flag combinations rejected"
  else
    fail "Expected rc=2 for both, got rc1=${rc1}, rc2=${rc2}"
  fi
}

# `disp wake "$T"` with T unset must not hold the display awake forever.
test_empty_duration() {
  setup_macos_mocks
  local args=""
  for args in 'wake ""' 'wake -d ""' 'wake --for ""' 'wake "" -- true' \
    'sleep ""' 'sleep -d ""' 'sleep --for "" --once'; do
    test_case "disp ${args}: rejects the empty duration"
    _run_mocked "${(@Q)${(z)args}}"
    if ((_LAST_RC == 2)) \
      && [[ "${_LAST_OUT}" == *"Missing value for duration"* && ! -s "${MOCK_LOG}" ]]; then
      pass
    else
      fail "Expected rc=2 for a missing value, got rc=${_LAST_RC}: ${_LAST_OUT}"
    fi
    : >"${MOCK_LOG}"
  done

  for args in 'wake -d "" -d 5s' 'wake -d "" 5s' 'wake "" 5s' \
    'sleep -d "" -d 5s' 'sleep -d "" 5s' 'sleep "" 5s'; do
    test_case "disp ${args}: an empty duration counts as given"
    _run_mocked "${(@Q)${(z)args}}"
    if ((_LAST_RC == 2)) && [[ ! -s "${MOCK_LOG}" ]]; then
      pass
    else
      fail "Expected rc=2, got rc=${_LAST_RC}: ${_LAST_OUT}"
    fi
    : >"${MOCK_LOG}"
  done
}

# ============================================================================
# 4. Mocked Behavioral & Signal Cleanup Checks
# ============================================================================

# A hold that ended early, or a display that stayed on, must not look like success.
test_failing_system_tools() {
  setup_macos_mocks

  test_case "disp wake 8h: fails when caffeinate fails"
  MOCK_CAFFEINATE_RC=3 _run_mocked wake 8h
  if ((_LAST_RC == 1)) \
    && [[ "${_LAST_OUT}" == *"status 3"* && "${_LAST_OUT}" != *"Finished"* ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, out=${_LAST_OUT}"
  fi

  test_case "disp wake --pid: fails when caffeinate fails"
  MOCK_CAFFEINATE_RC=3 _run_mocked wake --pid "$$"
  if ((_LAST_RC == 1)) \
    && [[ "${_LAST_OUT}" == *"status 3"* && "${_LAST_OUT}" != *"exited. Display"* ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, out=${_LAST_OUT}"
  fi

  # This caffeinate waits for disp itself, so even status 0 means it ended early.
  local rc=""
  for rc in 0 3; do
    test_case "disp wake: fails when caffeinate ends with status ${rc} before Ctrl-C"
    MOCK_CAFFEINATE_RC=$rc _run_mocked wake
    if ((_LAST_RC == 1)) \
      && [[ "${_LAST_OUT}" == *"status ${rc}"* && "${_LAST_OUT}" != *"Stopped."* ]]; then
      pass
    else
      fail "rc=${_LAST_RC}, out=${_LAST_OUT}"
    fi
  done

  test_case "disp off: fails when pmset fails"
  MOCK_PMSET_RC=1 _run_mocked off
  if ((_LAST_RC == 1)) \
    && [[ "${_LAST_OUT}" == *"displaysleepnow failed"* ]] \
    && [[ "${_LAST_OUT}" != *"put to sleep"* ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, out=${_LAST_OUT}"
  fi

  test_case "disp off: fails when pmset reports an error but ends with status 0"
  : >"${MOCK_LOG}"
  MOCK_PMSET_REFUSALS=1 _run_mocked off
  if ((_LAST_RC == 1)) \
    && [[ "${_LAST_OUT}" == *"error 1004"* ]] \
    && [[ "${_LAST_OUT}" != *"Display put to sleep."* ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, out=${_LAST_OUT}"
  fi
}

test_sleep_heartbeat() {
  setup_macos_mocks

  test_case "disp sleep -r: rejects an interval too short to notice a wake"
  _run_mocked sleep 1s -r 3s
  if ((_LAST_RC == 2)) \
    && [[ "${_LAST_OUT}" == *"at least 4s"* && ! -s "${MOCK_LOG}" ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, out=${_LAST_OUT}"
  fi

  # Side by side: someone is typing, nobody is there, and one key press that is
  # already several seconds old when a slow poll looks for it. Then a macOS that
  # refuses to put the display to sleep, once and every time.
  local log="${MOCK_LOG}" pid="" active_rc=0 absent_rc=0
  (
    TEST_TMP_DIR="$(mktemp -d "${TEST_TMP_DIR}/active.XXXXXX")"
    MOCK_LOG="${log}.active"
    MOCK_HID_IDLE_NS=0 _run_mocked sleep 6s -g 100 -p 2 -r 4s
    exit $_LAST_RC
  ) &
  pid=$!
  (
    TEST_TMP_DIR="$(mktemp -d "${TEST_TMP_DIR}/slow.XXXXXX")"
    MOCK_LOG="${log}.slow"
    MOCK_INPUT_AFTER=4.5 _run_mocked sleep 9s -g 100 -p 8 -r 8s
    exit $_LAST_RC
  ) &
  local slow_pid=$! slow_rc=0
  local refusals="" refused_pid=""
  local -A refused_pids=()
  for refusals in 1 99; do
    (
      TEST_TMP_DIR="$(mktemp -d "${TEST_TMP_DIR}/refused.XXXXXX")"
      MOCK_LOG="${log}.refused${refusals}"
      MOCK_PMSET_REFUSALS=$refusals MOCK_HID_IDLE_NS=900000000000 \
        _run_mocked sleep 6s -g 100 -p 2 -r 4s
      print -r -- "${_LAST_OUT}" >"${MOCK_LOG}.out"
      exit $_LAST_RC
    ) &
    refused_pid=$!
    refused_pids[$refusals]="${refused_pid}"
  done
  MOCK_LOG="${log}.absent"
  MOCK_HID_IDLE_NS=900000000000 _run_mocked sleep 6s -g 100 -p 2 -r 4s
  absent_rc=$_LAST_RC
  wait "$pid"
  active_rc=$?
  wait "$slow_pid"
  slow_rc=$?

  local count=0
  test_case "disp sleep: a wake wins over a heartbeat that is due at the same poll"
  count="$(grep -c displaysleepnow "${log}.active")"
  if ((active_rc == 0 && count == 1)); then
    pass
  else
    fail "Expected one displaysleepnow, got ${count} (rc=${active_rc})"
  fi

  test_case "disp sleep -p 8: notices a key press that came between two polls"
  count="$(grep -c displaysleepnow "${log}.slow")"
  if ((slow_rc == 0 && count == 1)); then
    pass
  else
    fail "Expected one displaysleepnow, got ${count} (rc=${slow_rc})"
  fi

  test_case "disp sleep: the heartbeat still fires while nobody is at the keyboard"
  count="$(grep -c displaysleepnow "${log}.absent")"
  if ((absent_rc == 0 && count == 2)); then
    pass
  else
    fail "Expected two displaysleepnow, got ${count} (rc=${absent_rc})"
  fi

  local out="" rc=0
  test_case "disp sleep: says the display is asleep only once macOS accepts it"
  wait "${refused_pids[1]}"
  rc=$?
  out="$(<"${log}.refused1.out")"
  if ((rc == 0)) && [[ "${out}" == *"error 1004"*"Display asleep."* ]] \
    && [[ "${out%%error 1004*}" != *"Display asleep."* ]]; then
    pass
  else
    fail "rc=${rc}, out=${out}"
  fi

  test_case "disp sleep: keeps trying after a refusal and reports it once"
  wait "${refused_pids[99]}"
  rc=$?
  out="$(<"${log}.refused99.out")"
  count="$(grep -c displaysleepnow "${log}.refused99")"
  if ((rc == 0 && count == 2)) && [[ "${out}" != *"Display asleep."* ]] \
    && (($(grep -c 'error 1004' "${log}.refused99.out") == 1)); then
    pass
  else
    fail "Expected two tries and one report, got ${count} tries (rc=${rc}), out=${out}"
  fi
}

test_mocked_wake() {
  setup_macos_mocks

  test_case "disp wake 8h: pulses -u -t 1, runs caffeinate -d -i -t 28800, prints end time"
  : >"${MOCK_LOG}"
  _run_mocked wake 8h
  # The pulse runs next to the hold, so its line can come last.
  local calls="" tries=0
  while ! grep -q -- '-u -t 1' "${MOCK_LOG}" && ((tries++ < 200)); do
    sleep 0.05
  done
  calls="$(cat "${MOCK_LOG}")"
  if ((_LAST_RC == 0)) \
    && [[ "${calls}" == *"caffeinate -u -t 1"* ]] \
    && [[ "${calls}" == *"caffeinate -d -i -t 28800"* ]] \
    && [[ "${_LAST_OUT}" == *"Display awake for 8h (until "* ]]; then
    pass "8h parsed to 28800s and invoked caffeinate cleanly"
  else
    fail "Unexpected wake 8h behavior: rc=${_LAST_RC}, calls=${calls}"
  fi

  test_case "disp awake 08h30m: leading-zero & compound duration parses to 30600s"
  : >"${MOCK_LOG}"
  _run_mocked awake --for 08h30m
  calls="$(cat "${MOCK_LOG}")"
  if ((_LAST_RC == 0)) \
    && [[ "${calls}" == *"caffeinate -d -i -t 30600"* ]] \
    && [[ "${_LAST_OUT}" == *"8h 30m"* ]]; then
    pass "Compound 08h30m -> 30600s verified"
  else
    fail "Unexpected awake 08h30m behavior: calls=${calls}"
  fi

  test_case "disp wake 1.5h --display-only -s -m --no-wake-pulse: decimal + custom flags"
  : >"${MOCK_LOG}"
  _run_mocked wake 1.5h --display-only -s -m --no-wake-pulse
  calls="$(cat "${MOCK_LOG}")"
  if ((_LAST_RC == 0)) \
    && [[ "${calls}" != *"-u -t 1"* ]] \
    && [[ "${calls}" == *"caffeinate -d -s -m -t 5400"* ]]; then
    pass "Decimal 1.5h -> 5400s and assertion flags verified"
  else
    fail "Unexpected flag forwarding: calls=${calls}"
  fi

  test_case "disp wake --pid: tracks live PID with caffeinate -w"
  : >"${MOCK_LOG}"
  _run_mocked wake --pid "$$" --no-wake-pulse -q
  calls="$(cat "${MOCK_LOG}")"
  if ((_LAST_RC == 0)) \
    && [[ "${calls}" == *"caffeinate -d -i -w $$"* ]] \
    && [[ -z "${_LAST_OUT}" ]]; then
    pass "--pid and -q verified"
  else
    fail "Unexpected --pid behavior: rc=${_LAST_RC}, calls=${calls}"
  fi

  test_case "disp wake --pid: accepts a process of another user"
  if ((EUID == 0)); then
    skip "root may signal every process"
  else
    : >"${MOCK_LOG}"
    _run_mocked wake --pid 1 --no-wake-pulse -q
    calls="$(cat "${MOCK_LOG}")"
    if ((_LAST_RC == 0)) && [[ "${calls}" == "caffeinate -d -i -w 1" ]]; then
      pass
    else
      fail "rc=${_LAST_RC}, calls=${calls}, out=${_LAST_OUT}"
    fi
  fi

  test_case "disp wake: rejects dead/nonexistent --pid with STATE_ERROR (71)"
  _run_mocked wake --pid 99999999
  if ((_LAST_RC == 71)) && [[ "${_LAST_OUT}" == *"not running"* ]]; then
    pass "Dead PID rejected cleanly"
  else
    fail "Expected rc=71 for dead PID, got rc=${_LAST_RC}"
  fi

  test_case "disp wake -- <cmd>: wraps command and propagates non-zero exit status"
  : >"${MOCK_LOG}"
  _run_mocked wake --no-wake-pulse -- zsh -c 'exit 17'
  calls="$(cat "${MOCK_LOG}")"
  if ((_LAST_RC == 17)) \
    && [[ "${calls}" == *"caffeinate -d -i -- zsh -c exit 17"* ]]; then
    pass "Wrapped command exit code 17 propagated"
  else
    fail "Expected rc=17, got rc=${_LAST_RC}, calls=${calls}"
  fi

  test_case "disp wake -- <cmd>: runs the command when standard input is closed"
  _LAST_OUT="$(PATH="${MOCK_BIN}:${PATH}" MOCK_LOG_PATH="${MOCK_LOG}" DISP_ALLOW_NON_MACOS=1 \
    "${SCRIPT}" -q wake --no-wake-pulse -- echo ran 2>&1 <&-)"
  if [[ "${_LAST_OUT}" == "ran" ]]; then
    pass
  else
    fail "out=${_LAST_OUT}"
  fi

  test_case "disp wake 8h: SIGTERM kills caffeinate child and exits 0 cleanly"
  local caff_pidfile="${TEST_TMP_DIR}/_caff_pid.$$"
  local sig_out="${TEST_TMP_DIR}/_sig_out.$$"
  rm -f "${caff_pidfile}" "${sig_out}"
  PATH="${MOCK_BIN}:${PATH}" \
    MOCK_LOG_PATH="${MOCK_LOG}" \
    MOCK_CAFFEINATE_SLEEP=20 \
    MOCK_CAFFEINATE_PIDFILE="${caff_pidfile}" \
    DISP_ALLOW_NON_MACOS=1 \
    "${SCRIPT}" wake 8h --no-wake-pulse >"${sig_out}" 2>&1 &
  local disp_pid=$!
  _wait_for_file "${caff_pidfile}"
  local child_pid=""
  child_pid="$(cat "${caff_pidfile}" 2>/dev/null)"
  kill -TERM "${disp_pid}" 2>/dev/null || true
  wait "${disp_pid}" 2>/dev/null
  local sig_rc=$?
  local sig_text=""
  sig_text="$(cat "${sig_out}" 2>/dev/null)"
  rm -f "${caff_pidfile}" "${sig_out}"
  if ((sig_rc == 0)) \
    && [[ -n "${child_pid}" ]] \
    && ! kill -0 "${child_pid}" 2>/dev/null \
    && [[ "${sig_text}" == *"Stopped."* ]]; then
    pass "SIGTERM cleaned up caffeinate child (${child_pid}) with exit 0"
  else
    [[ -n "${child_pid}" ]] && kill -9 "${child_pid}" 2>/dev/null || true
    fail "Signal cleanup failed: rc=${sig_rc}, child=${child_pid}, out=${sig_text}"
  fi
}

test_wake_pulse_does_not_delay_the_command() {
  setup_macos_mocks
  test_case "disp wake -- <cmd>: runs the command while the wake pulse is still going"
  local gate="${TEST_TMP_DIR}/_pulse_gate.$$"
  rm -f "${gate}"
  MOCK_PULSE_GATE="${gate}" _run_mocked wake -- echo ran
  : >"${gate}"
  if ((_LAST_RC == 0)) && [[ "${_LAST_OUT}" == *$'\nran\n'* ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, out=${_LAST_OUT}"
  fi
}

# Start disp in the background with a hold that lasts, and set $disp_pid and
# $child_pid (the caffeinate stub, or the command it became).
_start_disp() {
  local pidfile="${TEST_TMP_DIR}/_hold_pid.$$"
  rm -f "${pidfile}"
  PATH="${MOCK_BIN}:${PATH}" MOCK_LOG_PATH="${MOCK_LOG}" MOCK_CAFFEINATE_SLEEP=20 \
    MOCK_CAFFEINATE_PIDFILE="${pidfile}" DISP_ALLOW_NON_MACOS=1 \
    "${SCRIPT}" "$@" >"${TEST_TMP_DIR}/_hold_out.$$" 2>&1 &
  disp_pid=$!
  _wait_for_file "${pidfile}"
  child_pid="$(cat "${pidfile}" 2>/dev/null)"
}

test_no_hold_outlives_disp() {
  setup_macos_mocks
  local disp_pid="" child_pid="" sig="" rc=0
  for sig in HUP KILL; do
    test_case "disp wake 8h: the hold ends when disp gets SIG${sig}"
    _start_disp wake 8h --no-wake-pulse
    kill -"${sig}" "${disp_pid}"
    wait "${disp_pid}" 2>/dev/null
    if [[ -n "${child_pid}" ]] && _wait_until_gone "${child_pid}"; then
      pass
    else
      [[ -n "${child_pid}" ]] && kill -9 "${child_pid}" 2>/dev/null
      fail "caffeinate (${child_pid}) still holds the display awake"
    fi
  done

  test_case "disp wake -- <cmd>: SIGTERM ends the command, and its status is reported"
  _start_disp wake --no-wake-pulse -- sleep 20
  kill -TERM "${disp_pid}"
  wait "${disp_pid}" 2>/dev/null
  rc=$?
  if [[ -n "${child_pid}" ]] && _wait_until_gone "${child_pid}" && ((rc == 143)); then
    pass
  else
    [[ -n "${child_pid}" ]] && kill -9 "${child_pid}" 2>/dev/null
    fail "rc=${rc}, command ${child_pid}, out=$(cat "${TEST_TMP_DIR}/_hold_out.$$")"
  fi
}

# Run disp with the stubs in a pseudo-terminal. $1 is typed once "ready 1" appears;
# $_LAST_OUT and $_LAST_RC are the result.
_run_in_terminal() {
  local typed="$1" chunk="" out="" sent=0
  shift
  local rc_file="${TEST_TMP_DIR}/_tty_rc.$$"
  rm -f "${rc_file}"
  # Ctrl-C reaches this shell too, and the terminal would close with it. It also reaches
  # timeout, and the one in Ubuntu 26.04 (uutils) then exits with 124, as if the time was up,
  # unless it is told to keep the status of disp.
  zpty disp_tty "unset NO_COLOR; trap : INT
    PATH=${(q)MOCK_BIN}:\$PATH MOCK_LOG_PATH=${(q)MOCK_LOG} \
    TERM=xterm-256color DISP_ALLOW_NON_MACOS=1 \
    ${_CAP[1]} --foreground --preserve-status ${_CAP[2,-1]} ${(q)SCRIPT} ${(j: :)${(q)@}}
    echo \$? >${(q)rc_file}"
  while zpty -r disp_tty chunk; do
    out+="${chunk}"
    if ((!sent)) && [[ -n "${typed}" && "${out}" == *"ready 1"* ]]; then
      zpty -w -n disp_tty "${typed}"
      sent=1
    fi
  done
  zpty -d disp_tty
  _LAST_OUT="${out//$'\r'/}"
  _LAST_RC="$(cat "${rc_file}" 2>/dev/null)"
}

test_wrapped_command_in_a_terminal() {
  if ! zmodload zsh/zpty 2>/dev/null || ((!${#_CAP})); then
    test_case "disp wake -- <cmd>: in a terminal"
    skip "needs the zsh/zpty module and timeout"
    return
  fi
  setup_macos_mocks

  test_case "disp wake -- <cmd>: shows backslashes in the command as they are"
  _run_in_terminal "" wake --no-wake-pulse -- true 'a\cb\n'
  if [[ "${_LAST_OUT}" == *$'running: true a\\cb\\n\e[0m\n'* ]]; then
    pass
  else
    fail "Printed ${(V)_LAST_OUT}"
  fi

  test_case "disp wake -- <cmd>: the command can read from the terminal"
  _run_in_terminal $'typed\n' wake --no-wake-pulse -- \
    sh -c 'echo ready $#; read -r line; echo "got $line"' sh one
  if [[ "${_LAST_OUT}" == *"got typed"* && "${_LAST_RC}" == 0 ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, printed ${(V)_LAST_OUT}"
  fi

  test_case "disp wake -- <cmd>: Ctrl-C reaches the command, and disp waits for its end"
  _run_in_terminal $'\x03' wake --no-wake-pulse -- \
    zsh -fc 'trap "sleep 0.2; echo cleaned up; exit 7" INT
      echo ready $#; while :; do sleep 0.1; done' zsh one
  if [[ "${_LAST_OUT}" == *$'\ncleaned up\n'*"(exit 7)"* && "${_LAST_RC}" == 7 ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, printed ${(V)_LAST_OUT}"
  fi
}

# Without the library there is no die, so none of the checks would stop disp.
test_missing_library() {
  setup_macos_mocks
  test_case "disp off: does nothing when the shared library cannot be loaded"
  DOTFILES=/nonexistent _run_mocked off
  if ((_LAST_RC == 1)) && [[ ! -s "${MOCK_LOG}" && "${_LAST_OUT}" == *"disp: cannot load"* ]]; then
    pass
  else
    fail "rc=${_LAST_RC}, calls=$(cat "${MOCK_LOG}"), out=${_LAST_OUT}"
  fi
}

# `disp sleep` asks for the idle time every poll, so the answer has to stay cheap.
test_real_idle_time() {
  test_case "disp status: reads the idle time of this Mac from a small ioreg dump"
  local real="" dump="${TEST_TMP_DIR}/_ioreg_dump.$$"
  real="$(command -v ioreg)" || { skip "ioreg is not installed"; return; }
  if ! "${real}" -c IOHIDSystem | grep -q '"HIDIdleTime"'; then
    skip "this machine reports no HIDIdleTime"
    return
  fi
  setup_macos_mocks
  rm -f "${dump}"
  print -r -- $'#!/bin/sh\n'"${(q)real}"' "$@" | tee -a '"${(q)dump}" >"${MOCK_BIN}/ioreg"
  _run_mocked status
  local -i bytes=$(wc -c <"${dump}")
  if [[ "${_LAST_OUT}" =~ 'HID idle time       : [0-9]+[smhd]' ]] && ((bytes < 100000)); then
    pass
  else
    fail "${bytes} bytes read, out=${_LAST_OUT}"
  fi
}

test_mocked_off_sleep_status() {
  setup_macos_mocks

  test_case "disp off: calls pmset displaysleepnow once and exits 0"
  : >"${MOCK_LOG}"
  _run_mocked off
  local calls=""
  calls="$(cat "${MOCK_LOG}")"
  if ((_LAST_RC == 0)) && [[ "${calls}" == "pmset displaysleepnow" ]]; then
    pass "disp off executed pmset displaysleepnow"
  else
    fail "Unexpected disp off behavior: rc=${_LAST_RC}, calls=${calls}"
  fi

  test_case "disp sleep --once: delegates to one-shot pmset displaysleepnow"
  : >"${MOCK_LOG}"
  _run_mocked sleep --once -q
  calls="$(cat "${MOCK_LOG}")"
  if ((_LAST_RC == 0)) \
    && [[ "${calls}" == "pmset displaysleepnow" ]] \
    && [[ -z "${_LAST_OUT}" ]]; then
    pass "disp sleep --once -q verified"
  else
    fail "Unexpected sleep --once behavior: rc=${_LAST_RC}, calls=${calls}"
  fi

  test_case "disp sleep 1s: warns on conflicting nested-paren apps & exits on deadline"
  : >"${MOCK_LOG}"
  _run_mocked sleep 1s -p 1 -g 0s
  calls="$(cat "${MOCK_LOG}")"
  if ((_LAST_RC == 0)) \
    && [[ "${calls}" == *"pmset displaysleepnow"* ]] \
    && [[ "${_LAST_OUT}" == *"Google Chrome Helper (Renderer)"* ]] \
    && [[ "${_LAST_OUT}" == *"Finished (1s elapsed)"* ]]; then
    pass "Conflict warning + timed sleep deadline verified"
  else
    fail "Unexpected timed sleep result: rc=${_LAST_RC}, out=${_LAST_OUT}"
  fi

  test_case "disp status: parses display & system assertions including nested parens"
  : >"${MOCK_LOG}"
  MOCK_HID_IDLE_NS=65000000000 _run_mocked status
  if ((_LAST_RC == 0)) \
    && [[ "${_LAST_OUT}" == *"Display sleep timer : 10 min"* ]] \
    && [[ "${_LAST_OUT}" == *"System sleep timer  : 15 min"* ]] \
    && [[ "${_LAST_OUT}" == *"HID idle time       : 1m 5s"* ]] \
    && [[ "${_LAST_OUT}" == *"Display held awake by:"* ]] \
    && [[ "${_LAST_OUT}" == *"Google Chrome Helper (Renderer)"* ]] \
    && [[ "${_LAST_OUT}" == *"System held awake by:"* ]] \
    && [[ "${_LAST_OUT}" == *"pid 4242 (caffeinate) \"caffeinate tool\""* ]] \
    && [[ "${_LAST_OUT#*System held awake by:}" == *"pid 4343 (SomeApp) \"Electron\""* ]]; then
    pass "disp status parsed display & system assertions accurately"
  else
    fail "Unexpected disp status output: ${_LAST_OUT}"
  fi

  test_case "disp status: reports 'none' when no assertions are active"
  MOCK_ASSERTIONS_EMPTY=1 _run_mocked status
  if ((_LAST_RC == 0)) \
    && [[ "${_LAST_OUT}" == *"Display assertions  : none"* ]] \
    && [[ "${_LAST_OUT}" == *"System assertions   : none"* ]]; then
    pass "Empty assertions reported cleanly"
  else
    fail "Unexpected empty-assertion status output: ${_LAST_OUT}"
  fi

  test_case "disp status: a sleep timer of 0 means never"
  MOCK_DISPLAYSLEEP=0 MOCK_SLEEP=0 MOCK_ASSERTIONS_EMPTY=1 _run_mocked status
  if ((_LAST_RC == 0)) \
    && [[ "${_LAST_OUT}" == *"Display sleep timer : never"$'\n'* ]] \
    && [[ "${_LAST_OUT}" == *"System sleep timer  : never"$'\n'* ]] \
    && [[ "${_LAST_OUT}" == *"Display assertions  : none (display sleep timer is off)"* ]]; then
    pass
  else
    fail "Unexpected status output: ${_LAST_OUT}"
  fi

  rm -rf "${MOCK_BIN}" "${MOCK_LOG}"
}

test_static_and_completion
test_completion_offers
test_help_and_dispatch
test_call_stack_only_on_request
test_validation
test_empty_duration
test_mocked_wake
test_wake_pulse_does_not_delay_the_command
test_no_hold_outlives_disp
test_wrapped_command_in_a_terminal
test_missing_library
test_real_idle_time
test_failing_system_tools
test_sleep_heartbeat
test_mocked_off_sleep_status

run_tests
