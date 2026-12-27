#!/usr/bin/env zsh
# Tests of test/e2e/runner.zsh, its README and the set of images, with a stand-in for docker.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

readonly RUNNER="$DOTFILES_DIR/test/e2e/runner.zsh"
readonly README="$DOTFILES_DIR/test/e2e/README.md"
readonly BIN="${TEST_TMP_DIR:A}/bin"
export IMAGE_REPO="${TEST_TMP_DIR:A}/image" # /home/testuser/.dotfiles in the image
export DOCKER_LOG="${TEST_TMP_DIR:A}/docker.log"

readonly TIMEOUT="$(whence -p timeout || whence -p gtimeout)"
[[ -n "$TIMEOUT" ]] || skip_file "timeout is not installed"

mkdir -p "$BIN" "$IMAGE_REPO/test/e2e"
ln -s "$TIMEOUT" "$BIN/timeout"
# Runs the command of `docker run` right here. It is what follows the name of the image, as in
# Docker when the image has no ENTRYPOINT, which is the case for both e2e images. The command
# sees only the variables that -e passes on, and what the stand-in itself needs.
cat >"$BIN/docker" <<'EOF'
#!/usr/bin/env zsh
print -r -- "$*" >>"$DOCKER_LOG"
[[ $1 == run ]] || exit 0
variables=(PATH="$PATH" TEST_RESULT="${TEST_RESULT:-0}")
while [[ $1 != dotfiles-test:latest ]]; do
  [[ $1 == -e ]] && variables+=("$2")
  shift
done
shift
exec env -i "${variables[@]}" "${@//\/home\/testuser\/.dotfiles/$IMAGE_REPO}"
EOF
chmod +x "$BIN/docker"
# The script in the container. It passes unless TEST_RESULT says otherwise.
print 'print "tests are running, CI=$CI E2E_TEST=$E2E_TEST"
exit $TEST_RESULT' >"$IMAGE_REPO/test/e2e/docker-e2e-test.zsh"

# Usage: run_e2e [option]... Sets OUT, RC, LOG_DIR and DOCKER_CALLS.
run_e2e() {
  LOG_DIR="$(mktemp -d "$TEST_TMP_DIR/logs.XXXXXX")"
  rm -f "$DOCKER_LOG"
  RC=0
  OUT="$(PATH="$BIN:$PATH" E2E_LOG_DIR="$LOG_DIR" "$RUNNER" "$@" 2>&1 </dev/null)" || RC=$?
  DOCKER_CALLS="$(cat "$DOCKER_LOG" 2>/dev/null)"
}

test_the_script_runs_in_the_container() {
  run_e2e
  assert_equals "$RC" 0 "$OUT"
  assert_file_contains "$LOG_DIR/test.log" "tests are running, CI=true E2E_TEST=true"

  run_e2e --debug
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "tests are running, CI=true E2E_TEST=true" "--debug shows the output"
}

test_failed_tests_fail_the_run() {
  local option
  for option in "" --debug; do
    TEST_RESULT=3 run_e2e $option
    assert_equals "$RC" 1 "$option: $OUT"
    assert_contains "$OUT" "tests are running" "$option"
    assert_file_contains "$LOG_DIR/report.txt" "Tests failed" "$option"
  done
}

test_help_states_the_time_limits_in_use() {
  local option help
  run_e2e --help
  help="$OUT"
  for option in "" --debug; do
    run_e2e $option
    assert_match "$DOCKER_CALLS" 'timeout [0-9]+ zsh' "$option"
    [[ "$DOCKER_CALLS" =~ 'timeout ([0-9]+) zsh' ]] || return
    assert_contains "$help" "$((match[1] / 60)) minutes" "$option"
  done
}

test_ci_builds_every_image() {
  local -a built images=("$DOTFILES_DIR"/**/Dockerfile*(N.))
  images=("${(@)images#$DOTFILES_DIR/}")
  built=("${(@f)$(sed -nE "s/^ *dockerfile: '([^']+)'$/\1/p" \
    "$DOTFILES_DIR/.github/workflows/e2e.yml")}")
  assert_equals "${(oj: :)built}" "${(oj: :)images}" "e2e.yml builds every Dockerfile"

  run_e2e
  assert_match "$DOCKER_CALLS" "build .* -f $DOTFILES_DIR/(${(j:|:)built}) " \
    "the local run builds one of them"
}

# ── README.md ───────────────────────────────────────────────────────────────

test_readme_options_exist() {
  local option
  local -a options
  options=("${(@fu)$(grep -o 'e2e/runner\.zsh.*' "$README" | grep -oE -- '--[a-z-]+')}")
  assert_contains "$options" "--debug"
  for option in "${options[@]}"; do
    # With an unknown option, the runner does not get to --help.
    run_e2e "$option" --help
    assert_equals "$RC" 0 "$option: $OUT"
  done
}

test_readme_paths_exist() {
  local name
  local -a files links
  files=("${(@fu)$(grep -oE '(test/e2e|\.github)/[A-Za-z0-9_./-]*[A-Za-z0-9]' "$README")}")
  links=("${(@fu)$(grep -oE '\]\([^)#]+' "$README" | sed 's/^](//')}")
  assert_greater_than "${#files}" 2
  assert_greater_than "${#links}" 2
  for name in "${files[@]}"; do
    [[ -e "$DOTFILES_DIR/$name" ]] || fail "README.md names $name, which does not exist"
  done
  for name in "${(@)links:#https:*}"; do
    [[ -e "${README:h}/$name" ]] || fail "README.md links to $name, which does not exist"
  done
}

test_readme_names_every_log_file() {
  local file
  run_e2e
  for file in "$LOG_DIR"/*(N:t); do
    assert_file_contains "$README" "\`$file\`"
  done
  assert_file_exists "$LOG_DIR/main.log"
}

# Each item in the list under "In CI" ends with the job that it describes. Not in the list is the
# job that only adds up the results.
test_readme_lists_the_jobs_of_the_workflow() {
  local -a jobs named
  jobs=("${(@fo)$(sed -nE '/^jobs:/,$ s/^  ([a-z0-9_-]+):$/\1/p' \
    "$DOTFILES_DIR/.github/workflows/e2e.yml")}")
  jobs=("${(@)jobs:#test-summary}")
  named=("${(@fou)$(awk '/^## / { ci = /^## In CI$/ } ci' "$README" \
    | sed -nE 's/^.*\(`([a-z0-9_-]+)`\)$/\1/p')}")
  assert_greater_than "${#jobs}" 1 "the jobs should be found"
  assert_equals "${(j: :)named}" "${(j: :)jobs}" "jobs in the section In CI"
}

# git needs the certificates to clone over https, so they are not worth a mention.
test_readme_names_what_the_bare_ubuntu_starts_with() {
  local -a installed named
  installed=("${(@fo)$(sed -nE '/^  bootstrap:$/,/^  [a-z]/ s/^ *apt-get install -y //p' \
    "$DOTFILES_DIR/.github/workflows/e2e.yml" | tr ' ' '\n')}")
  installed=("${(@)installed:#ca-certificates}")
  named=("${(@fo)$(sed -nE 's/^- A bare Ubuntu .* with only (.*), which .*$/\1/p' "$README" \
    | grep -oE '`[^`]+`' | tr -d '`')}")
  assert_not_empty "$installed" "the packages should be found"
  assert_equals "${(j: :)named}" "${(j: :)installed}" "packages of the bootstrap job"
}

run_test_functions
run_tests
