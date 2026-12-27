#!/usr/bin/env zsh
# Unit tests for .github/workflows/test.yml, the action that sets up Neovim, and the jobs of
# e2e.yml that run the tests outside a container
#
# See test/lib/workflow_sandbox.zsh for how the jobs run.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$DOTFILES_DIR/test/lib/workflow_sandbox.zsh"

readonly APPLY_THEME='mkdir -p "$XDG_CONFIG_HOME/theme"
echo "export MACOS_THEME=\"$1\"" >"$XDG_CONFIG_HOME/theme/current-theme.sh"'

# Start with a new runner on which every step of a job that runs the tests succeeds.
new_test_runner() {
  local template="${BOX:h}/test-template"
  [[ -d "$template" ]] || { create_test_runner && mv "$BOX" "$template"; }
  rm -rf "$BOX"
  cp -R "$template" "$BOX"
}

create_test_runner() {
  new_runner
  fake_packages
  fake_download nvim/bin/nvim
  fake shasum
  fake uname 'echo arm64' # the only processor for which there are releases for both systems
  fake zsh '[ "$1" = -n ] || exec "$@"'
  mkdir -p "$WORKSPACE/src/theme"
  script src/setup/symlinks.sh "$LINKS"
  script src/theme/switch-theme.sh "$APPLY_THEME"
  script test/runner.zsh "command -v nvim
echo \"plugins required: \${REQUIRE_NVIM_PLUGINS:-0}\" >>'$CALLS'
$(<"$BOX/fakes/runner.zsh")"
  commit
}

# ── Jobs ────────────────────────────────────────────────────────────────────

# Run every job that starts the test runner, on each of its systems. Sets TEST_JOBS to
# "<workflow> <job> <system>" and, by these names, JOB_RC, JOB_OUT and JOB_CALLS. JOB_UPLOADS
# has what the job wants to upload and did not find.
run_test_jobs() {
  (( ${+TEST_JOBS} )) && return
  typeset -ga TEST_JOBS
  typeset -gA JOB_RC JOB_OUT JOB_CALLS JOB_UPLOADS
  local workflow entry result
  for workflow in "$GITHUB_DIR"/workflows/*.yml(:t:r); do
    TEST_JOBS+=(${(f)"$(jq -r --arg workflow "$workflow" '.jobs | to_entries[]
      | select(any(.value.steps[]; .run // "" | contains("runner.zsh")))
      | .key as $job | .value | .strategy.matrix as $matrix
      | [$matrix.os[]?, $matrix.include[]?.os, .["runs-on"]] | unique[] | select(test("-latest"))
      | "\($workflow) \($job) \(if startswith("macos") then "macOS" else "Linux" end)"' \
      "$(github_json "workflows/$workflow.yml")")"})
  done
  TEST_JOBS=("${(@)TEST_JOBS:#e2e e2e-tests Linux}") # runs them in a container
  for entry in "${TEST_JOBS[@]}"; do
    new_test_runner
    run_job ${=entry}
    JOB_RC[$entry]="$RC"
    JOB_OUT[$entry]="$OUT"
    JOB_CALLS[$entry]="$(<"$CALLS")"
    for result in ${(f)"$(uses_of ${=${entry% *}} actions/upload-artifact | jq -r .path)"}; do
      [[ -e "$WORKSPACE/$result" ]] || JOB_UPLOADS[$entry]+="$result "
    done
  done
}

test_jobs_run_the_tests_with_the_pinned_neovim() {
  local entry
  run_test_jobs
  assert_greater_than "${#TEST_JOBS}" 7 "jobs that run the test runner"
  for entry in "${TEST_JOBS[@]}"; do
    assert_equals "$JOB_RC[$entry]" 0 "$entry: $JOB_OUT[$entry]"
    # What the test runner found in its PATH
    assert_equals "$JOB_OUT[$entry]" "$BOX/temp/nvim/bin/nvim" "$entry"
  done
}

test_uploaded_results_exist() {
  local entry upload
  run_test_jobs
  for entry in "${(@M)TEST_JOBS:#test *}"; do
    upload="$(uses_of ${=${entry% *}} actions/upload-artifact)"
    assert_equals "$(jq -r '.["if-no-files-found"]' <<<"$upload")" error "$entry"
    assert_empty "$JOB_UPLOADS[$entry]" "$entry"
  done
}

# Set `reply` to all test files, as paths below test/.
all_test_files() {
  reply=("$DOTFILES_DIR"/test/**/*.zsh(.))
  reply=("${(@)reply#$DOTFILES_DIR/test/}")
  reply=("${(@)reply:#(runner.zsh|(lib|fixtures|logs|reports)/*)}")
}

# Set `reply` to the test files that some jobs run, chosen as the test runner does: a call with
# categories searches only those, and a path selects files among them.
# Usage: files_run_by <name in TEST_JOBS>...
files_run_by() {
  local entry call argument
  local -a files categories paths selected
  local -aU run
  all_test_files
  files=("${reply[@]}")
  for entry in "$@"; do
    for call in "${(@M)${(@f)JOB_CALLS[$entry]}:#runner.zsh *}"; do
      categories=() paths=()
      for argument in ${=call#runner.zsh }; do
        case "$argument" in
          --junit) ;;
          --quick) categories+=(unit) ;;
          --*) categories+=("${argument#--}") ;;
          *) paths+=("$argument") ;;
        esac
      done
      selected=("${files[@]}")
      (( ${#categories} )) && selected=(${(M)files:#(${(~j:|:)categories})(/*|_test.zsh)})
      (( ${#paths} )) || run+=("${selected[@]}")
      for argument in "${paths[@]}"; do
        if [[ -e "$DOTFILES_DIR/test/$argument" ]]; then
          reply=(${(M)selected:#$argument(|/*)})
        else
          reply=(${(M)selected:#*$argument*})
        fi
        (( ${#reply} )) || fail "$entry: $argument selects no test file in: $call"
        run+=("${reply[@]}")
      done
    done
  done
  reply=("${run[@]}")
}

# A category that no job runs, or a new directory below test/, is noticed here.
test_every_test_file_runs_in_a_job() {
  local -a reply missing
  # The limits of performance_test.zsh are for a real Mac. e2e/runner.zsh runs the other one in
  # containers, as e2e.yml does itself.
  local -a exceptions=(performance/performance_test.zsh e2e/{runner,docker-e2e-test}.zsh)
  run_test_jobs
  all_test_files
  missing=(${reply:|exceptions})
  assert_greater_than "${#missing}" 100 "test files"
  files_run_by "${TEST_JOBS[@]}"
  missing=(${missing:|reply})
  assert_empty "$missing" "Test files that no job runs"
}

# In a job without the plugins, these files are skipped in whole or in part, and the job is green.
test_files_that_need_plugins_run_in_a_job_with_plugins() {
  local entry
  local -a reply missing jobs
  # What asks for the plugins, in the code of a test file
  local -a signs=(nvim_{full,embed}_setup nvim_plugin 'need_[a-z_]*plugins' PLUGIN_ROOT=)
  # The first one runs in no job, and this file has the signs only here.
  local -a exceptions=(performance/performance_test.zsh unit/config/workflow_test_test.zsh)
  run_test_jobs
  for entry in "${TEST_JOBS[@]}"; do
    [[ "$JOB_CALLS[$entry]" == *"nvim --headless +qa"* ]] && jobs+=("$entry")
  done
  all_test_files
  missing=(${(f)"$(cd "$DOTFILES_DIR/test" \
    && grep -lE "^[^#]*(${(j:|:)signs})" "${reply[@]}")"})
  # The tests of the helpers do without the real plugins.
  missing=(${${missing:|exceptions}:#unit/framework/*})
  assert_greater_than "${#missing}" 30 "test files that need plugins"
  files_run_by "${jobs[@]}"
  missing=(${missing:|reply})
  assert_empty "$missing" "Test files that no job with plugins runs"
}

# One run shows everything that is red. A job that waits for another is skipped when that fails.
test_no_job_waits_for_another() {
  assert_empty "$(jq -r '.jobs | del(.["test-status"]) | to_entries[] | select(.value.needs)
    | .key' "$(github_json workflows/test.yml)")"
}

test_test_status_follows_every_job() {
  local result
  assert_equals "$(jq -c '.jobs["test-status"].needs | sort' "$(github_json workflows/test.yml)")" \
    "$(jq -c '.jobs | keys - ["test-status"]' "$(github_json workflows/test.yml)")"

  new_runner
  for result in success failure cancelled skipped; do
    run_step test test-status "check test results" \
      NEEDS='{ "a": { "result": "success" }, "b": { "result": "'$result'" } }'
    if [[ $result == success ]]; then
      assert_equals "$RC" 0 "$OUT"
    else
      assert_not_equals "$RC" 0 "a job with the result $result"
    fi
  done
}

# The checkout has the modes that git has. A step that changes one hides that a new clone does not
# work.
test_a_script_that_is_not_executable_fails_the_job() {
  local entry
  local -aU jobs
  run_test_jobs
  for entry in "${TEST_JOBS[@]}"; do
    (( ${jobs[(Ie)${entry% *}]} )) && continue
    jobs+=("${entry% *}")
    new_test_runner
    rm "$WORKSPACE/test/runner.zsh"
    print '#!/bin/sh' >"$WORKSPACE/test/runner.zsh"
    commit
    run_job ${=entry}
    assert_not_equals "$RC" 0 "$entry"
    assert_contains "$OUT" "runner.zsh: Permission denied" "$entry"
  done
}

# ── Test tools ──────────────────────────────────────────────────────────────

# The tests skip what is missing, so without its tools a job would test less and be green.
test_jobs_fail_without_their_tools() {
  local entry
  run_test_jobs
  for entry in "${TEST_JOBS[@]}"; do
    new_test_runner
    fake brew 'exit 1'
    fake sudo 'exit 1'
    run_job ${=entry}
    assert_not_equals "$RC" 0 "$entry"
    assert_not_contains "$(<"$CALLS")" "runner.zsh" "$entry"
  done
}

# The tests that compare the documentation with the cortex command are skipped where it does not
# run. The Ubuntu runner itself has only some of its packages.
test_ubuntu_jobs_have_the_packages_of_cortex() {
  local package installed
  local -a packages
  packages=(${(f)"$(sed -n '/install_requires=\[/,/\]/s/^ *"\([^<>=~"]*\).*/\1/p' \
    "$DOTFILES_DIR/src/cortex/setup.py")"})
  assert_greater_than "${#packages}" 3 "packages in setup.py"
  new_runner
  fake_packages
  run_step actions/install-test-tools "" "install the packages"
  assert_equals "$RC" 0 "$OUT"
  installed="$(grep '^sudo apt-get install ' "$CALLS")"
  for package in "${packages[@]}"; do
    assert_contains "$installed " " python3-${package#py} "
  done
}

# No Linux job of test.yml has these programs, so the checks that need one would be skipped in all
# jobs of that workflow. The images of e2e.yml have starship, but none of the others.
test_macos_jobs_have_the_programs_that_the_checks_need() {
  local entry formula file
  local -a reply installed
  local -aU checked
  local -a needs=(
    eza unit/config/aliases_test.zsh
    markdownlint-cli unit/config/language_test.zsh
    markdownlint-cli unit/setup/symlinks_test.zsh
    starship functional/zsh_test.zsh
    starship unit/config/theme_prompt_test.zsh
    starship unit/config/zsh_startup_test.zsh
  )
  run_test_jobs
  for entry in "${(@M)TEST_JOBS:#test * macOS}"; do
    installed=(${=${(M)${(f)JOB_CALLS[$entry]}:#brew install *}})
    files_run_by "$entry"
    for formula file in "${needs[@]}"; do
      (( ${reply[(Ie)$file]} )) || continue
      checked+=("$file")
      assert_contains " $installed " " $formula " "$entry: $file needs $formula"
    done
  done
  assert_equals "${#checked}" "$(( ${#needs} / 2 ))" "test files that a macOS job runs"
}

# With the GNU versions of date, sed and others first in PATH, code that fails on a Mac is green.
test_macos_tests_use_the_programs_of_the_system() {
  new_runner
  fake_packages
  run_step actions/install-test-tools "" "install the packages" RUNNER_OS=macOS
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$(<"$CALLS")" "brew install "
  assert_empty "$(<"$BOX/github_path")" "directories in front of the system's"
}

# ── Neovim ──────────────────────────────────────────────────────────────────

test_setup_neovim_installs_only_the_pinned_release() {
  local machine key url version sha256
  local -a mac=(RUNNER_OS=macOS MACOS_VERSION=v98.7.6)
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

  for sha256 in right wrong; do
    new_runner
    fake uname 'echo arm64'
    fake_download nvim-macos-arm64/bin/nvim
    [[ $sha256 == wrong ]] && SHA256="${(l:64::0:)}"
    run_step actions/setup-neovim "" "install the pinned release" "${mac[@]}" \
      MACOS_SHA256="$SHA256"
    assert_contains "$(<"$CALLS")" "/v98.7.6/nvim-macos-arm64.tar.gz"
    if [[ $sha256 == right ]]; then
      assert_equals "$RC" 0 "$OUT"
      assert_file_executable "$(<"$BOX/github_path")/nvim" macOS
    else
      assert_not_equals "$RC" 0 "macOS: a wrong checksum"
      assert_empty "$(<"$BOX/github_path")"
    fi
  done

  new_runner
  fake uname 'echo riscv64'
  fake curl
  run_step actions/setup-neovim "" "install the pinned release"
  assert_not_equals "$RC" 0 "a processor without a release"
  assert_empty "$(grep '^curl' "$CALLS")"
}

test_all_systems_have_the_same_neovim() {
  assert_equals "$(steps_of actions/setup-neovim \
    | jq -r '.env.MACOS_VERSION // empty')" \
    "$(jq -r .releases.neovim.version "$DOTFILES_DIR/config/urls.json")" \
    "Change MACOS_VERSION and MACOS_SHA256 together with config/urls.json"
}

test_plugins_are_installed_from_the_lockfile() {
  local lazy=.local/share/nvim/lazy/lazy.nvim
  local install_lazy=(actions/setup-neovim "" "install lazy.nvim")
  local install_plugins=(actions/setup-neovim "" "install plugins")

  new_runner
  fake_packages
  run_step "${install_lazy[@]}"
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$(<"$CALLS")" "git -C $BOX/home/$lazy checkout --detach abc123"

  # From the cache
  : >"$CALLS"
  run_step "${install_lazy[@]}"
  assert_equals "$RC" 0 "$OUT"
  assert_not_contains "$(<"$CALLS")" "git clone"

  fake nvim 'echo "CI=${CI-unset}"'
  run_step "${install_plugins[@]}"
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$OUT" "CI=unset" "plugins.lua installs nothing when CI is set"
  assert_equals "${${:-$BOX/home/.config/nvim}:A}" "$WORKSPACE/src/neovim"

  # lazy.nvim drops a plugin that it could not install.
  fake nvim 'echo "{ \"lazy.nvim\": { \"commit\": \"abc123\" } }" >src/neovim/lazy-lock.json'
  run_step "${install_plugins[@]}"
  assert_not_equals "$RC" 0 "a plugin that was not installed"
}

test_only_jobs_that_ask_for_plugins_install_them() {
  local entry calls
  run_test_jobs
  for entry in "${TEST_JOBS[@]}"; do
    calls="$JOB_CALLS[$entry]"
    if [[ "$entry" == (test\ neovim-plugins|e2e\ nightly-tests)\ * ]]; then
      assert_match "$calls" $'nvim --headless \\+qa\n.*runner\\.zsh' "$entry"
    else
      assert_not_contains "$calls" "nvim --headless" "$entry"
    fi
  done
}

# Otherwise a test that does not find the plugins, for whatever reason, is skipped even there.
test_jobs_with_plugins_require_them() {
  local entry jobs=0
  run_test_jobs
  for entry in "${TEST_JOBS[@]}"; do
    [[ "$JOB_CALLS[$entry]" == *"nvim --headless +qa"* ]] || continue
    ((jobs++))
    assert_contains "$JOB_CALLS[$entry]" "plugins required: 1" "$entry"
    assert_not_contains "$JOB_CALLS[$entry]" "plugins required: 0" "$entry"
  done
  assert_greater_than "$jobs" 1 "jobs with plugins"
}

# ── Integration ─────────────────────────────────────────────────────────────

test_theme_step_fails_unless_both_themes_are_applied() {
  local behaviour
  local -A switchers=(
    "works" "$APPLY_THEME"
    "fails" "$APPLY_THEME; exit 1"
    "writes nothing" ':'
    "always applies the same theme" "set -- tokyonight_storm; $APPLY_THEME"
  )
  for behaviour in "${(@k)switchers}"; do
    new_runner
    mkdir -p "$WORKSPACE/src/theme"
    script src/theme/switch-theme.sh "$switchers[$behaviour]"
    fake zsh 'exec "$@"'
    # GitHub sets XDG_CONFIG_HOME on Ubuntu.
    run_step test integration-tests "test theme switcher" XDG_CONFIG_HOME="$BOX/home/.config"
    if [[ "$behaviour" == works ]]; then
      assert_equals "$RC" 0 "$OUT"
      assert_file_exists "$BOX/temp/theme-home/.config/theme/current-theme.sh"
    else
      assert_not_equals "$RC" 0 "a switcher that $behaviour"
    fi
  done
}

# symlinks.sh makes ~/.config/kitty a link to src/kitty. A switcher in that home would write its
# theme into the checkout, which is the theme in use for whoever tries the steps on a Mac.
test_integration_job_leaves_the_checkout_alone() {
  new_test_runner
  mkdir -p "$WORKSPACE/src/kitty"
  print 'include theme.conf' >"$WORKSPACE/src/kitty/kitty.conf"
  script src/setup/symlinks.sh "$LINKS
ln -sfn \"\$PWD/src/kitty\" \"\$HOME/.config/kitty\""
  script src/theme/switch-theme.sh "$APPLY_THEME
mkdir -p \"\$XDG_CONFIG_HOME/kitty\"
echo \"\$1\" >\"\$XDG_CONFIG_HOME/kitty/theme.conf\""
  commit
  run_job test integration-tests Linux
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$(<"$CALLS")" "switch-theme.sh tokyonight_day"
  assert_equals "$(git -C "$WORKSPACE" status --porcelain --ignored)" \
    "!! test/test-results.xml" "what the job left in the checkout"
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

# ── End to end ──────────────────────────────────────────────────────────────

# No other job has these programs, so the checks that need one are skipped everywhere else.
test_nightly_job_has_the_formatters_and_terminals() {
  local program file calls
  local -a installed
  run_test_jobs
  calls="$JOB_CALLS[e2e nightly-tests macOS]"
  for program file in \
    prettier unit/scripts/fixy_test.zsh \
    ruff unit/scripts/fixy_test.zsh \
    shfmt unit/scripts/fixy_test.zsh \
    sqlparse unit/scripts/fixy_test.zsh \
    stylua unit/scripts/fixy_test.zsh \
    kitty unit/config/kitty_test.zsh \
    wezterm unit/config/wezterm_test.zsh; do
    assert_contains "$calls" "$file" || continue
    installed=(${(M)${(f)calls%$'\n'runner.zsh*$file*}:#brew install *})
    assert_contains " $installed " " $program " "$file needs $program"
  done
}

test_macos_e2e_runs_the_tests_after_a_verified_setup() {
  new_test_runner
  run_job e2e e2e-tests macOS
  assert_equals "$RC" 0 "$OUT"
  assert_equals "$(grep -E '^(install.sh|runner.zsh)' "$CALLS")" \
    $'install.sh --core --skip-brew\nrunner.zsh --quick'
}

test_macos_e2e_fails_with_the_installer() {
  new_test_runner
  script src/setup/install.sh "$LINKS
exit 1"
  commit
  run_job e2e e2e-tests macOS
  assert_not_equals "$RC" 0
  assert_not_contains "$(<"$CALLS")" "runner.zsh"
}

test_macos_e2e_fails_with_the_verification() {
  new_test_runner
  script src/setup/install.sh :
  commit
  run_job e2e e2e-tests macOS
  assert_not_equals "$RC" 0
  assert_not_contains "$(<"$CALLS")" "runner.zsh"
}

run_test_functions
run_tests
