#!/usr/bin/env zsh
# Unit tests for the scripts inside .github/workflows and .github/actions
#
# See test/lib/workflow_sandbox.zsh for how they run. The jobs of lint.yml and release.yml have
# tests of their own: workflow_lint_test.zsh and workflow_release_test.zsh.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"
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

test_macos_e2e_runs_the_tests_after_a_verified_setup() {
  new_runner
  fake brew
  run_job e2e e2e-tests macOS
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$(<"$CALLS")" $'install.sh --core --skip-brew\nrunner.zsh --quick'
}

test_macos_e2e_fails_with_the_installer() {
  new_runner
  script src/setup/install.sh "$LINKS
exit 1"
  commit
  fake brew
  run_job e2e e2e-tests macOS
  assert_not_equals "$RC" 0
  assert_not_contains "$(<"$CALLS")" "runner.zsh"
}

test_macos_e2e_fails_with_the_verification() {
  new_runner
  script src/setup/install.sh :
  commit
  fake brew
  run_job e2e e2e-tests macOS
  assert_not_equals "$RC" 0
  assert_not_contains "$(<"$CALLS")" "runner.zsh"
}

test_bootstrap_job_starts_from_a_bare_system() {
  local tool json="$(github_json workflows/e2e.yml)"
  assert_match "$(jq -r '.jobs.bootstrap.container' "$json")" '^ubuntu:[0-9.]+$'

  new_runner
  fake apt-get
  for tool in zsh git tmux rg nvim; do fake $tool 'exec "'"$BOX"'/tools/git" "$@"'; done
  fake tmux
  run_job e2e bootstrap Linux
  assert_equals "$RC" 0 "$OUT"
  # What bootstrap.sh has to install itself must not be there before.
  assert_equals "$(grep '^apt-get install' "$CALLS")" \
    "apt-get install -y sudo git ca-certificates"
  assert_contains "$(<"$CALLS")" "bootstrap.sh --core"

  rm "$BOX/bin/nvim"
  run_job e2e bootstrap Linux
  assert_not_equals "$RC" 0 "without nvim"
}

test_a_failed_part_fails_the_e2e_summary() {
  local passed
  for passed in true false; do
    new_runner
    run_step e2e test-summary "check results" PASSED=$passed
    if [[ $passed == true ]]; then
      assert_equals "$RC" 0 "$OUT"
    else
      assert_not_equals "$RC" 0 "$OUT"
    fi
  done

  local job summary="$(jq -c '.jobs["test-summary"]' "$(github_json workflows/e2e.yml)")"
  for job in e2e-tests bootstrap; do
    assert_contains "$(jq -r .env.PASSED <<<"$summary")" "needs.$job.result == 'success'"
    assert_equals "$(jq --arg job $job '.needs | index($job) != null' <<<"$summary")" true "$job"
  done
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

# ── Tests ───────────────────────────────────────────────────────────────────

test_uploaded_results_exist() {
  local job upload result
  local -a jobs
  jobs=("${(@f)$(jq -r '.jobs | to_entries[]
    | select(any(.value.steps[]; .run // "" | contains("runner.zsh"))) | .key' \
    "$(github_json workflows/test.yml)")}")
  assert_greater_than "${#jobs}" 1 "jobs that run the test runner"
  for job in "${jobs[@]}"; do
    new_runner
    fake_packages
    fake_download nvim/bin/nvim
    fake nvim
    jq --arg sha "$SHA256" '.releases.neovim |= with_entries(
      if .key | endswith("_sha256") then .value = $sha else . end)' \
      "$DOTFILES_DIR/config/urls.json" >"$WORKSPACE/config/urls.json"
    commit
    run_job test "$job" Linux
    assert_equals "$RC" 0 "$job: $OUT"
    upload="$(uses_of test "$job" actions/upload-artifact)"
    assert_equals "$(jq -r '.["if-no-files-found"]' <<<"$upload")" error "$job"
    for result in "${(@f)$(jq -r .path <<<"$upload")}"; do
      assert_file_exists "$WORKSPACE/$result" "$job"
    done
  done
}

test_setup_neovim_installs_only_the_pinned_release() {
  local machine key url
  for machine key in x86_64 linux_x86_64 aarch64 linux_arm64; do
    new_runner
    fake uname "echo $machine"
    fake_download nvim/bin/nvim
    jq --arg key "${key}_sha256" --arg sha "$SHA256" '.releases.neovim[$key] = $sha' \
      "$DOTFILES_DIR/config/urls.json" >"$WORKSPACE/config/urls.json"
    run_step actions/setup-neovim "" "install the pinned release"
    assert_equals "$RC" 0 "$OUT"
    url="$(jq -r ".releases.neovim.$key" "$DOTFILES_DIR/config/urls.json")"
    assert_contains "$(<"$CALLS")" "$url"
    assert_file_executable "$(<"$BOX/github_path")/nvim" "$machine"

    # The same download, but not the file that was pinned
    new_runner
    fake uname "echo $machine"
    fake_download nvim/bin/nvim
    run_step actions/setup-neovim "" "install the pinned release"
    assert_not_equals "$RC" 0 "$machine: a wrong checksum"
    assert_empty "$(<"$BOX/github_path")"
  done
}

test_plugins_are_installed_from_the_lockfile() {
  local lazy=.local/share/nvim/lazy/lazy.nvim
  local install_step=(test neovim-plugins "install plugins")

  new_runner
  fake_packages
  fake nvim 'echo "CI=${CI-unset}"'
  run_step "${install_step[@]}"
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "CI=unset" "plugins.lua installs nothing when CI is set"
  assert_contains "$(<"$CALLS")" "git -C $BOX/home/$lazy checkout --detach abc123"
  assert_equals "${${:-$BOX/home/.config/nvim}:A}" "$WORKSPACE/src/neovim"

  # From the cache
  : >"$CALLS"
  run_step "${install_step[@]}"
  assert_equals "$RC" 0 "$OUT"
  assert_not_contains "$(<"$CALLS")" "git clone"

  # lazy.nvim drops a plugin that it could not install.
  fake nvim 'echo "{ \"lazy.nvim\": { \"commit\": \"abc123\" } }" >src/neovim/lazy-lock.json'
  run_step "${install_step[@]}"
  assert_not_equals "$RC" 0 "a plugin that was not installed"
}

test_plugin_job_does_not_skip() {
  local json="$(github_json workflows/test.yml)"
  assert_equals "$(jq -r '.jobs["neovim-plugins"].env.REQUIRE_NVIM_PLUGINS' "$json")" 1
  assert_equals "$(jq '.jobs["test-status"].needs | index("neovim-plugins") != null' "$json")" true
}

# ── Integration ─────────────────────────────────────────────────────────────

test_theme_step_fails_unless_both_themes_are_applied() {
  local behaviour
  local apply='mkdir -p "$XDG_CONFIG_HOME/theme"
echo "export MACOS_THEME=\"$1\"" >"$XDG_CONFIG_HOME/theme/current-theme.sh"'
  local -A switchers=(
    "works" "$apply"
    "fails" "$apply; exit 1"
    "writes nothing" ':'
    "always applies the same theme" "set -- tokyonight_storm; $apply"
  )
  for behaviour in "${(@k)switchers}"; do
    new_runner
    mkdir -p "$WORKSPACE/src/theme"
    script src/theme/switch-theme.sh "$switchers[$behaviour]"
    fake zsh 'exec "$@"'
    # GitHub sets XDG_CONFIG_HOME on Ubuntu.
    run_step test integration-tests "test theme switcher" \
      TEST_HOME="$BOX/temp/home" XDG_CONFIG_HOME="$BOX/home/.config"
    if [[ "$behaviour" == works ]]; then
      assert_equals "$RC" 0 "$OUT"
      assert_file_exists "$BOX/temp/home/.config/theme/current-theme.sh"
    else
      assert_not_equals "$RC" 0 "a switcher that $behaviour"
    fi
  done
}

test_a_path_into_a_home_directory_is_an_error() {
  local line
  local -a check=(test integration-tests "validate configurations")
  new_runner
  fake zsh
  # The patterns that censor-env looks for are not paths.
  print -r -- 's|/Users/[^/: ]+|/Users/<USER>|g; s|/home/[^/: ]+|/home/<USER>|g' \
    >"$WORKSPACE/src/setup/censor.sh"
  commit
  run_step "${check[@]}"
  assert_equals "$RC" 0 "$OUT"

  for line in 'cd /Users/someone/x' 'cd /home/someone'; do
    print -r -- "$line" >"$WORKSPACE/src/setup/x.sh"
    commit
    run_step "${check[@]}"
    assert_not_equals "$RC" 0 "$line"
    assert_contains "$OUT" "src/setup/x.sh:1:" "the place is not shown"
  done

  rm -rf "$WORKSPACE/.git"
  run_step "${check[@]}"
  assert_not_equals "$RC" 0 "a git that fails"
}

# ── Versions ────────────────────────────────────────────────────────────────

test_downloaded_tools_are_pinned_and_verified() {
  local workflow job tool checksum
  for workflow job tool in security scan gitleaks lint lua stylua lint toml taplo; do
    for checksum in right wrong; do
      new_runner
      fake sudo
      fake unzip
      fake_download $tool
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

test_no_check_hides_its_failure() {
  local scripts="$(scripts_of_all_steps)"
  assert_not_empty "$scripts" || return
  assert_empty "$(grep -iE '^[^:]*(check|validate|lint|scan|detect|verify|test)[^:/]*: ' \
    <<<"$scripts" | grep -E '\|\| *(echo|true|:)|: +exit 0')"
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
