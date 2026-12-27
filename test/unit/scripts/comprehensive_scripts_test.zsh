#!/usr/bin/env zsh
# Behavioral tests for scripts in src/scripts/

# Tests handle errors explicitly, don't exit on failure

# Source test helpers
source "$(dirname "$0")/../../lib/test_helpers.zsh"

readonly SCRIPTS_DIR="${DOTFILES_DIR}/src/scripts"

# Nothing here may install, download or open anything. These stand-ins come
# first in PATH, log the call and fail. The private HOME is part of that: the
# user's ~/.zshenv, which every zsh script reads, would put Homebrew first again.
readonly SANDBOX="$(mktemp -d "${TEST_TMP_DIR}/scripts.XXXXXX")"
readonly STUBS="${SANDBOX}/stubs"
readonly STUB_CALLS="${SANDBOX}/calls"
mkdir -p "${STUBS}" "${SANDBOX}/home" "${SANDBOX}/tmp" "${SANDBOX}/links"
for _stub in gem brew npm pip pip3 curl tmux nvim editor pgrep kitty; do
  print -r -- "#!/bin/sh
echo \"${_stub} \$*\" >>'${STUB_CALLS}'
exit 1" >"${STUBS}/${_stub}"
done
# A current Ruby, so that install-ruby-lsp would get as far as calling gem
print -r -- "#!/bin/sh
echo 'ruby 3.4.0'" >"${STUBS}/ruby"
chmod +x "${STUBS}"/*

export PYENV_ROOT="${PYENV_ROOT:-${HOME}/.pyenv}"
export HOME="${SANDBOX}/home"
export ZDOTDIR="${HOME}"
export EDITOR="${STUBS}/editor"
path=("${STUBS}" $path)

# Wall-clock cap for any single script invocation, so that a script that hangs
# fails its own check instead of using up the time limit of this file.
# --kill-after=1 force-kills (SIGKILL) a script that ignores SIGTERM; without it
# `timeout` is not a hard cap.
# Use gtimeout on macOS if available, otherwise plain (GNU) timeout.
# The full path keeps working when PATH is cut down to the system directories.
if command -v gtimeout >/dev/null 2>&1; then
  readonly _SCRIPT_RUN=("$(whence -p gtimeout)" --kill-after=1 10)
elif command -v timeout >/dev/null 2>&1; then
  readonly _SCRIPT_RUN=("$(whence -p timeout)" --kill-after=1 10)
else
  readonly _SCRIPT_RUN=()
fi

# Run a script under the cap and echo its combined output.
#
# CRITICAL: capture via a temp FILE, not `$(... 2>&1)`. Command substitution
# blocks until the pipe's write end is closed by EVERY process holding it, not
# just the direct child. A script that forks a child which survives the cap
# (e.g. cortex's `python -m cortex.cli` MLX server, or theme/tmux-auto spawning
# a tmux server) keeps that pipe open, so `$(...)` hangs until the 60s
# whole-file budget fires even though gtimeout already killed the direct child.
# Writing to a file and reading it back never waits on a pipe. `</dev/null`
# also prevents scripts that read stdin from blocking. Any leaked grandchild is
# harmless here (ephemeral CI runner) and cannot stall the capture.
_run() {
  local _out="${TEST_TMP_DIR}/_script_out.$$"
  "${_SCRIPT_RUN[@]}" "$@" >"${_out}" 2>&1 </dev/null
  cat "${_out}" 2>/dev/null
  rm -f "${_out}"
}

describe "Comprehensive Scripts Behavioral Tests"

#######################################
# Test fixy formatter behavior
#######################################
test_fixy() {
  local temp_file="${SANDBOX}/format_test.py" tool
  test_case "fixy: Formats code files"

  # The formatters that config/fixy.json lists for Python. --version tells a
  # working one from a pyenv shim without a program behind it.
  for tool in yapf ruff black autopep8; do
    "${tool}" --version &>/dev/null && break
  done || { skip "No Python formatter is installed"; return; }

  echo "def hello( ): print('world' )" >"${temp_file}"
  _run "${SCRIPTS_DIR}/fixy" "${temp_file}" >"${SANDBOX}/out"
  assert_contains "$(<${temp_file})" "def hello():" "$(<${SANDBOX}/out)" && pass
}

#######################################
# Test theme script behavior
#######################################
test_theme() {
  test_case "theme: Switches to a named theme"
  local output
  output=$(sandbox_theme; _run "${SCRIPTS_DIR}/theme" tokyonight_storm)
  assert_contains "$(cat "${TEST_TMP_DIR}/theme_home/.config/theme/current-theme.sh" 2>&1)" \
    "tokyonight_storm" "${output}" && pass
}

#######################################
# Test tmux-utils behavior
#######################################
test_tmux_utils() {
  test_case "tmux-utils: Lists its commands when called without one"
  assert_contains "$(_run "${SCRIPTS_DIR}/tmux-utils")" "battery" && pass
}

#######################################
# --help and unknown options
#######################################
# Scripts that answer --help and -h. Those in the first list also reject an
# option they do not know.
readonly STRICT_SCRIPTS=(
  bugreport disp extract fallback fetch-quotes install-ruby-lsp nvim-debug scratchpad
  tmux-auto tmux-utils validate-configs wifi-debug
)
readonly HELP_ONLY_SCRIPTS=(censor-env fixy theme)
# Not checked here:
#   common.sh  a library, not a command
#   cortex     needs its Python packages; see src/cortex/tests
readonly OTHER_SCRIPTS=(common.sh cortex)

# Run a script with nothing from the user's environment.
# Usage: _run_clean <script name or absolute path> [argument]...
# Sets OUT, ERR, RC and CALLS (what the script asked the stand-ins to do).
_run_clean() {
  local script="$1"
  [[ "${script}" == /* ]] || script="${SCRIPTS_DIR}/${script}"
  shift
  rm -f "${STUB_CALLS}"
  env -i HOME="${HOME}" ZDOTDIR="${HOME}" TMPDIR="${SANDBOX}/tmp" EDITOR="${EDITOR}" \
    PATH="${STUBS}:/usr/bin:/bin" \
    "${_SCRIPT_RUN[@]}" "${script}" "$@" \
    >"${SANDBOX}/out" 2>"${SANDBOX}/err" </dev/null
  RC=$?
  OUT="$(<${SANDBOX}/out)"
  ERR="$(<${SANDBOX}/err)"
  CALLS="$(cat "${STUB_CALLS}" 2>/dev/null)"
}

test_help_option() {
  local name="$1" flag failed_before=$FAILED
  test_case "${name}: --help and -h print the usage and do nothing"
  for flag in --help -h; do
    _run_clean "${name}" "${flag}"
    assert_equals "${RC}" 0 "${name} ${flag}: ${ERR}"
    assert_contains "${OUT:l}" "usage" "${name} ${flag}"
    assert_empty "${CALLS}" "${name} ${flag} should not run anything"
  done
  (( FAILED > failed_before )) || pass
}

test_unknown_option() {
  local name="$1" failed_before=$FAILED
  test_case "${name}: rejects an unknown option"
  _run_clean "${name}" --no-such-option
  assert_failure "${RC}" "${name} --no-such-option"
  assert_contains "${ERR}" "--no-such-option" "The message should be on stderr"
  assert_empty "${CALLS}" "${name} --no-such-option should not run anything"
  (( FAILED > failed_before )) || pass
}

# symlinks.sh puts links to the scripts into ~/.local/bin. A script has to find the
# library from where its link points: next to the link there is no library.
test_symlink() {
  local name="$1" failed_before=$FAILED
  local link="${SANDBOX}/links/${name}"
  test_case "${name}: runs through a symlink"
  ln -s "${SCRIPTS_DIR}/${name}" "${link}"
  _run_clean "${link}" --help
  assert_equals "${RC}" 0 "${name} --help: ${ERR}"
  assert_contains "${OUT:l}" "usage" "${name} --help"
  assert_empty "${ERR}" "${name} --help should find everything it loads"
  (( FAILED > failed_before )) || pass
}

test_shebang() {
  test_case "${1:t}: Has proper shebang"
  local first_line
  read -r first_line <"$1"
  if [[ "${first_line}" == "#!/"* ]]; then
    pass
  else
    fail "Missing shebang"
  fi
}

#######################################
# Main test runner
#######################################
for script in "${SCRIPTS_DIR}"/*(-.x); do
  script_name="${script:t}"
  echo -e "\n${CYAN}Testing: ${script_name}${NC}"

  test_shebang "${script}"
  if (( ${STRICT_SCRIPTS[(Ie)${script_name}]} )); then
    test_help_option "${script_name}"
    test_unknown_option "${script_name}"
    test_symlink "${script_name}"
  elif (( ${HELP_ONLY_SCRIPTS[(Ie)${script_name}]} )); then
    test_help_option "${script_name}"
    # theme looks for its switcher in ~/.dotfiles, and this HOME has none
    [[ "${script_name}" == theme ]] || test_symlink "${script_name}"
  elif (( ! ${OTHER_SCRIPTS[(Ie)${script_name}]} )); then
    test_case "${script_name}: is listed in this file"
    fail "Add ${script_name} to STRICT_SCRIPTS, or to OTHER_SCRIPTS with a reason"
  fi

  case "${script_name}" in
    fixy) test_fixy ;;
    theme) test_theme ;;
    tmux-utils) test_tmux_utils ;;
  esac
done

rm -rf "${SANDBOX}"
run_tests
