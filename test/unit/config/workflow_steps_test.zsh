#!/usr/bin/env zsh
# Unit tests for the scripts inside .github/workflows and .github/actions
#
# See test/lib/workflow_sandbox.zsh for how they run. The jobs of lint.yml, release.yml and
# test.yml have tests of their own: workflow_{lint,release,test}_test.zsh.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$DOTFILES_DIR/test/lib/workflow_sandbox.zsh"

# ── Setup ───────────────────────────────────────────────────────────────────

test_verify_setup_accepts_only_links_to_the_checkout() {
  local break step failed
  local -a steps
  local -A breaks=(
    "nothing" ':'
    "a missing link" 'rm "$HOME/.zshrc"'
    "a copy" 'rm "$HOME/.gitconfig"; cp src/git/gitconfig "$HOME/.gitconfig"'
    "a link to another file" 'ln -sfn /etc/hosts "$HOME/.tmux.conf"'
    "a dangling link" 'rm "$HOME/.config/nvim"; ln -s /nowhere "$HOME/.config/nvim"'
    "a changed file" 'echo x >>src/zsh/zshrc'
    "a new file" 'echo x >src/leftover'
  )
  steps=("${(@f)$(steps_of actions/verify-setup)}")
  for break in "${(@k)breaks}"; do
    new_runner
    (cd "$WORKSPACE" && HOME="$BOX/home" sh -c "$LINKS; $breaks[$break]")
    failed=no
    for step in "${steps[@]}"; do
      run_script "$step"
      (( RC == 0 )) || failed=yes
    done
    if [[ "$break" == nothing ]]; then
      assert_equals "$failed" no "$OUT"
    else
      assert_equals "$failed" yes "$break"
    fi
  done
}

test_bootstrap_job_starts_from_a_bare_system() {
  local tool json="$(github_json workflows/e2e.yml)"
  local -a tools=(zsh git tmux rg nvim starship lazygit gitleaks)
  assert_match "$(jq -r '.jobs.bootstrap.container' "$json")" '^ubuntu:[0-9.]+$'

  new_runner
  fake apt-get
  for tool in "${tools[@]:#git}"; do fake $tool; done
  run_job e2e bootstrap Linux
  assert_equals "$RC" 0 "$OUT"
  # What bootstrap.sh has to install itself must not be there before, nor the sudo that it and
  # install.sh do without as root.
  assert_equals "$(grep '^apt-get install' "$CALLS")" "apt-get install -y git ca-certificates"
  assert_contains "$(<"$CALLS")" "bootstrap.sh --core"

  # install.sh ends with 0 when a download fails, so the job has to miss each tool itself. The
  # checkout needs git before that.
  for tool in "${tools[@]:#git}"; do
    fake $tool 'exit 1'
    run_step e2e bootstrap "verify that the installed tools run"
    assert_not_equals "$RC" 0 "$tool does not run"
    fake $tool
  done
}

test_e2e_summary_follows_every_job() {
  local result json="$(github_json workflows/e2e.yml)"
  assert_equals "$(jq -c '.jobs["test-summary"].needs | sort' "$json")" \
    "$(jq -c '.jobs | keys - ["test-summary"]' "$json")"

  new_runner
  for result in success skipped failure cancelled; do
    run_step e2e test-summary "check results" \
      NEEDS='{ "a": { "result": "success" }, "b": { "result": "'$result'" } }'
    if [[ $result == (success|skipped) ]]; then
      assert_equals "$RC" 0 "a job with the result $result: $OUT"
    else
      assert_not_equals "$RC" 0 "a job with the result $result"
    fi
    assert_contains "$OUT" "b: $result"
  done
}

# An input that does nothing is still a field in the form that starts the workflow.
test_every_input_of_a_workflow_is_read() {
  local file input inputs=0
  for file in "$GITHUB_DIR"/workflows/*.yml; do
    # YAML reads the key `on` as true.
    for input in ${(f)"$(jq -r '(.on // .["true"]).workflow_dispatch.inputs // {} | keys[]' \
      "$(github_json "workflows/${file:t}")")"}; do
      ((inputs++))
      grep -qE "\\\$\{\{.*inputs\.$input([^A-Za-z0-9_-]|\$)" "$file" || fail "${file:t}: $input"
    done
  done
  assert_greater_than "$inputs" 0 "inputs"
}

test_docker_images_have_a_cache_each() {
  local json="$(github_json workflows/e2e.yml)" build leg scope dockerfile
  local -a scopes legs
  build="$(uses_of e2e e2e-tests docker/build-push-action)"
  assert_not_empty "$build" "no step builds the image with a cache" || return
  legs=("${(@f)$(jq -c '.jobs["e2e-tests"].strategy.matrix.include[]' "$json")}")
  for leg in "${legs[@]}"; do
    scope="$(jq -r '.["cache-scope"] // ""' <<<"$leg")"
    dockerfile="$(jq -r .dockerfile <<<"$leg")"
    [[ -n "$dockerfile" ]] || continue # macOS
    assert_not_empty "$scope" "$dockerfile"
    assert_file_exists "$DOTFILES_DIR/$dockerfile"
    scopes+=("$scope")
  done
  local -aU distinct=("${scopes[@]}")
  assert_equals "${#distinct}" "${#scopes}" "scopes: $scopes"
  assert_equals "$(jq -r '.["cache-from"]' <<<"$build")" \
    'type=gha,scope=${{ matrix.cache-scope }}'
  assert_equals "$(jq -r '.["cache-to"]' <<<"$build")" \
    'type=gha,scope=${{ matrix.cache-scope }}'
}

# ── Versions ────────────────────────────────────────────────────────────────

test_downloaded_tools_are_pinned_and_verified() {
  local workflow job tool program checksum
  # The last column is the path of the program in the archive.
  for workflow job tool program in \
    security scan gitleaks gitleaks \
    lint shell shfmt shfmt \
    lint lua stylua stylua \
    lint toml taplo taplo \
    lint workflows actionlint actionlint \
    lint workflows shellcheck shellcheck-v98.7.6/shellcheck; do
    for checksum in right wrong; do
      new_runner
      fake sudo
      fake unzip
      fake_download $program
      [[ $checksum == wrong ]] && SHA256="${(l:64::0:)}"
      run_step $workflow $job "install $tool" \
        ${(U)tool}_SHA256="$SHA256" ${(U)tool}_VERSION=98.7.6
      assert_match "$(grep '^curl' "$CALLS")" 'https://[^ ]*/releases/download/v?98\.7\.6/' "$tool"
      if [[ $checksum == right ]]; then
        assert_equals "$RC" 0 "$tool: $OUT"
        assert_match "$(<"$CALLS")" 'sudo [^'$'\n'']*/usr/local/bin' "$tool"
      else
        assert_not_equals "$RC" 0 "$tool: a wrong checksum"
        assert_not_contains "$(<"$CALLS")" "/usr/local/bin" "$tool"
      fi
    done
  done
}

# A new release of a linter must not be able to turn a commit red that was green before.
test_no_workflow_installs_the_latest_release_of_a_tool() {
  local scripts="$(scripts_of_all_steps)"
  assert_not_empty "$scripts" || return
  assert_empty "$(grep -E 'releases/latest|npm install -g +[^@]*$' <<<"$scripts")"
  assert_empty "$(grep -E 'pip install .*(ruff|mypy|yapf|black)' <<<"$scripts" | grep -v '==')"
}

# ── Checks ──────────────────────────────────────────────────────────────────

# Print every line of the scripts of all steps but comments, after "workflow/job/step: ".
scripts_of_all_steps() {
  local file
  for file in "$GITHUB_DIR"/workflows/*.yml(:t:r); do
    jq -r --arg file "$file" '.jobs | to_entries[] | .key as $job | .value.steps[]
      | select(.run) | .name as $name | .run | split("\n")[] | select(test("^ *#") | not)
      | "\($file)/\($job)/\($name): \(.)"' \
      "$(github_json "workflows/$file.yml")"
  done
}

test_no_step_hides_its_failure() {
  local scripts="$(scripts_of_all_steps)"
  assert_not_empty "$scripts" || return
  assert_empty "$(grep -E '\|\| *(echo|true|:)|: +exit 0' <<<"$scripts")"
}

# ── Security ────────────────────────────────────────────────────────────────

test_secret_scan_reads_the_whole_history() {
  local depth remote="$BOX/temp/remote" token="gh""p_k7Qz9RtVx2LmP4wYb8NcJ5hG3dFs6CaEr1Vo"
  whence -p gitleaks >/dev/null || { skip "gitleaks is not installed"; return; }
  depth="$(uses_of security scan actions/checkout | jq -r '.["fetch-depth"] // 1')"

  # A secret that a later commit deletes
  new_runner
  cp "$DOTFILES_DIR/.gitleaks.toml" "$WORKSPACE/"
  commit
  print -r -- "token = \"$token\"" >"$WORKSPACE/leaked.sh"
  commit
  rm "$WORKSPACE/leaked.sh"
  commit
  mv "$WORKSPACE" "$remote"

  # What actions/checkout does. Its fetch-depth 0 stands for the whole history.
  clone() {
    rm -rf "$WORKSPACE"
    git clone -q ${1:#0*} "file://$remote" "$WORKSPACE"
    git -C "$WORKSPACE" remote set-url origin https://github.com/user/repo
    real gitleaks
  }
  [[ "$depth" == 0 ]] && clone || clone --depth="$depth"
  run_step security scan "secret detection"
  assert_not_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "leaked.sh"
  assert_not_contains "$OUT" "$token" "the log of a public repository"

  # Without the commit that added it, there is nothing to find.
  clone --depth=1
  run_step security scan "secret detection"
  assert_not_equals "$RC" 0 "a shallow clone: $OUT"

  # gitleaks itself ends with 0 when git fails.
  new_runner
  cp "$DOTFILES_DIR/.gitleaks.toml" "$WORKSPACE/"
  commit
  git -C "$WORKSPACE" remote add origin https://github.com/user/repo
  real gitleaks
  run_step security scan "secret detection"
  assert_equals "$RC" 0 "a clean repository: $OUT"
  fake git 'case "$*" in *log*) echo "fatal: broken" >&2; exit 128 ;; esac
exec "'"$BOX"'/tools/git" "$@"'
  run_step security scan "secret detection"
  assert_not_equals "$RC" 0 "a git that fails: $OUT"
}

test_security_workflow_can_only_read() {
  assert_equals "$(jq -r '.permissions[]' "$(github_json workflows/security.yml)")" read
}

# ── License ─────────────────────────────────────────────────────────────────

test_license_year_is_extended() {
  local before after
  for before after in \
    "2017 A B" "2017-2030 A B" \
    "2017-2029 A B" "2017-2030 A B" \
    "2017-2030 A B" "2017-2030 A B" \
    "2030 A B" "2030 A B"; do
    new_runner
    fake date 'echo 2030'
    print -r -- "MIT License

Copyright (c) $before

Not a year range: 2017 Copyright (c) 2017 x" >"$WORKSPACE/LICENSE"
    run_step license-year update "extend the year range"
    assert_equals "$RC" 0 "$OUT"
    assert_equals "$(<"$WORKSPACE/LICENSE")" "MIT License

Copyright (c) $after

Not a year range: 2017 Copyright (c) 2017 x"
    # Anything else in the checkout would end up in the pull request.
    assert_equals "$(git -C "$WORKSPACE" status --porcelain)" "?? LICENSE"
  done
}

run_test_functions
run_tests
