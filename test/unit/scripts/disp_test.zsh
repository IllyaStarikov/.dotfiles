#!/usr/bin/env zsh
# Test suite for the unified `disp` macOS display utility and `_disp` completion.
# Exercises syntax, help, compinit registration, duration/flag validation,
# signal cleanup, and mocked macOS execution (`caffeinate`, `pmset`, `ioreg`).

source "$(dirname "$0")/../../lib/test_helpers.zsh"

SCRIPT="${DOTFILES_DIR}/src/scripts/disp"
COMPLETION="${DOTFILES_DIR}/src/zsh/completions/_disp"

# Hard wall-clock cap so a regression can never stall the test runner.
if command -v gtimeout >/dev/null 2>&1; then
  _CAP=(gtimeout --kill-after=1 4)
elif command -v timeout >/dev/null 2>&1; then
  _CAP=(timeout --kill-after=1 4)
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
if [[ -n "${MOCK_CAFFEINATE_SLEEP:-}" && "$*" != *"-u -t 1"* ]]; then
  sleep "${MOCK_CAFFEINATE_SLEEP}"
fi
exit 0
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
  fi
elif [[ "$1" == "-g" ]]; then
  cat <<'PMSETEOF'
System-wide power settings:
Currently in use:
 standby              1
 Sleep On Power Button 1
 hibernatefile        /var/vm/sleepimage
 displaysleep         10
 sleep                15
PMSETEOF
elif [[ "$1" == "displaysleepnow" ]]; then
  if [[ -n "${MOCK_PMSET_SLEEP:-}" ]]; then
    sleep "${MOCK_PMSET_SLEEP}"
  fi
fi
exit 0
EOF

  cat >"${MOCK_BIN}/ioreg" <<'EOF'
#!/usr/bin/env zsh
idle_ns="${MOCK_HID_IDLE_NS:-5000000000}"
echo "    |   \"HIDIdleTime\" = ${idle_ns}"
EOF

  chmod +x "${MOCK_BIN}/caffeinate" "${MOCK_BIN}/pmset" "${MOCK_BIN}/ioreg"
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

# ============================================================================
# 4. Mocked Behavioral & Signal Cleanup Checks
# ============================================================================

test_mocked_wake() {
  setup_macos_mocks

  test_case "disp wake 8h: pulses -u -t 1, runs caffeinate -d -i -t 28800, prints end time"
  : >"${MOCK_LOG}"
  _run_mocked wake 8h
  local calls=""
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
  local tries=0
  while [[ ! -s "${caff_pidfile}" ]] && ((tries < 30)); do
    sleep 0.05
    ((tries++))
  done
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
    && [[ "${_LAST_OUT}" == *"pid 4242 (caffeinate) \"caffeinate tool\""* ]]; then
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

  rm -rf "${MOCK_BIN}" "${MOCK_LOG}"
}

test_static_and_completion
test_help_and_dispatch
test_validation
test_mocked_wake
test_mocked_off_sleep_status

run_tests
