#!/usr/bin/env zsh
# Unit tests for the scripts inside .github/workflows and .github/actions
#
# Runs the `run` steps of a job in order, as GitHub does, in a throwaway checkout. The PATH holds
# only fake commands and an explicit list of harmless tools, so a step cannot install, download
# or change anything. Steps that use a published action are left out.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

readonly GITHUB_DIR="$DOTFILES_DIR/.github"
readonly TOOLS=(
  awk basename bash cat chmod cp cut date dirname env find git grep gzip head id jq ln ls mkdir
  mktemp mv readlink rm sed sh sort tail tar tr uname wc xargs
)

# The expressions that run_script can evaluate
readonly OS_EXPRESSION='${{ runner.os }}'
readonly WORKSPACE_EXPRESSION='${{ github.workspace }}'

# Print the path of a file below .github, converted to JSON.
github_json() {
  local json="$TEST_TMP_DIR/json/${1//\//-}.json"
  if [[ ! -f "$json" ]]; then
    mkdir -p "${json:h}"
    if [[ "$YAML_READER" == python3 ]]; then
      python3 -c 'import json, sys, yaml
with open(sys.argv[1]) as f:
    json.dump(yaml.safe_load(f), sys.stdout)' "$GITHUB_DIR/$1" >"$json"
    else
      ruby -ryaml -rjson -e 'puts JSON.generate(YAML.load_file(ARGV[0]))' "$GITHUB_DIR/$1" >"$json"
    fi
  fi
  print -r -- "$json"
}

command -v jq >/dev/null || skip_file "jq is not installed"
if python3 -c 'import yaml' 2>/dev/null; then
  readonly YAML_READER=python3
elif command -v ruby >/dev/null; then
  readonly YAML_READER=ruby
else
  skip_file "neither PyYAML nor ruby is installed, so the workflows cannot be read"
fi

# What a working setup does, as far as the workflows check it.
readonly LINKS='mkdir -p "$HOME/.config"
ln -sfn "$PWD/src/zsh/zshrc" "$HOME/.zshrc"
ln -sfn "$PWD/src/git/gitconfig" "$HOME/.gitconfig"
ln -sfn "$PWD/src/tmux.conf" "$HOME/.tmux.conf"
ln -sfn "$PWD/src/neovim" "$HOME/.config/nvim"'

readonly BOX="${TEST_TMP_DIR:A}/runner"
readonly WORKSPACE="$BOX/workspace"
readonly CALLS="$BOX/calls" # The calls of fake commands, one per line

# Start with a new runner: an empty home directory, a committed checkout and no fake commands.
new_runner() {
  local template="${BOX:h}/template"
  [[ -d "$template" ]] || { create_runner && mv "$BOX" "$template"; }
  rm -rf "$BOX"
  cp -R "$template" "$BOX"
}

create_runner() {
  local tool
  mkdir -p "$BOX"/{home,temp,bin,tools}
  : >"$CALLS"
  : >"$BOX/github_path"
  : >"$BOX/github_env"
  for tool in "${TOOLS[@]}"; do
    ln -s "$(whence -p "$tool")" "$BOX/tools/$tool"
  done
  # The sha256sum of macOS has no --check.
  if whence -p shasum >/dev/null; then
    print -r -- "#!/bin/sh
exec $(whence -p shasum) -a 256 \"\$@\"" >"$BOX/tools/sha256sum"
    chmod +x "$BOX/tools/sha256sum"
  else
    ln -s "$(whence -p sha256sum)" "$BOX/tools/"
  fi

  mkdir -p "$WORKSPACE"/{src/{zsh,git,neovim,setup},config,test}
  print zshrc >"$WORKSPACE/src/zsh/zshrc"
  print '# gitconfig' >"$WORKSPACE/src/git/gitconfig"
  print tmux >"$WORKSPACE/src/tmux.conf"
  print '{ "lazy.nvim": { "commit": "abc123" }, "x.nvim": { "commit": "def456" } }' \
    >"$WORKSPACE/src/neovim/lazy-lock.json"
  cp "$DOTFILES_DIR/config/urls.json" "$WORKSPACE/config/"
  script src/setup/install.sh "$LINKS"
  script src/setup/bootstrap.sh "$LINKS"
  # Writes its report only when asked, like the real one.
  script test/runner.zsh 'for option; do
  [ "$option" = --junit ] && : >"$(dirname "$0")/test-results.xml"
done
exit 0'
  print test/test-results.xml >"$WORKSPACE/.gitignore"
  git -C "$WORKSPACE" init -q --template=
  commit
}

commit() {
  git -C "$WORKSPACE" add -A
  git -C "$WORKSPACE" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false \
    -c core.hooksPath=/dev/null commit -q --allow-empty -m test
}

# Write a script into the checkout that records its calls. Usage: script <path> <sh code>
script() {
  print -r -- "#!/bin/sh
printf '%s\n' \"${1:t} \$*\" >>'$CALLS'
$2" >"$WORKSPACE/$1"
  chmod +x "$WORKSPACE/$1"
}

# Put a command into the PATH that records its calls. Usage: fake <name> [sh code]
fake() {
  print -r -- "#!/bin/sh
printf '%s\n' \"$1 \$*\" >>'$CALLS'
${2:-:}" >"$BOX/bin/$1"
  chmod +x "$BOX/bin/$1"
}

# Run the script of a step, given as JSON. Sets RC and OUT.
# Usage: run_script <step> [VAR=value]...
run_script() {
  local code
  local -a flags=(-e) variables search
  # The script, its shell and its variables, separated by null characters
  variables=("${(@0)$(jq -j '[.run, .shell // "", (.env // {} | to_entries[] | "\(.key)=\(.value)")]
    | join("\u0000")' <<<"$1")}")
  code="$variables[1]"
  [[ "$variables[2]" == bash ]] && flags=(--noprofile --norc -eo pipefail)
  shift 2 variables
  shift
  code="${code//$OS_EXPRESSION/$RUNNER_OS}"
  code="${code//$WORKSPACE_EXPRESSION/$WORKSPACE}"
  if [[ "$code" == *'${{'* ]]; then
    fail "This test cannot evaluate the expression in: $code"
    RC=1
    return
  fi
  print -r -- "$code" >"$BOX/step.sh"

  search=(${(f)"$(<"$BOX/github_path")"} "$BOX/bin" "$BOX/tools")
  RC=0
  OUT="$(cd "$WORKSPACE" && env -i HOME="$BOX/home" CI=true GITHUB_ACTIONS=true \
    PATH="${(j.:.)search}" \
    RUNNER_OS="$RUNNER_OS" RUNNER_TEMP="$BOX/temp" GITHUB_WORKSPACE="$WORKSPACE" \
    GITHUB_PATH="$BOX/github_path" GITHUB_ENV="$BOX/github_env" \
    "${variables[@]}" "$@" bash "${flags[@]}" "$BOX/step.sh" </dev/null 2>&1)" || RC=$?
}

# Print the steps of a job or of a composite action, one JSON object per line.
steps_of() {
  if [[ "$1" == actions/* ]]; then
    jq -c '.runs.steps[]' "$(github_json "$1/action.yml")"
  else
    jq -c --arg job "$2" '.jobs[$job] | .defaults.run.shell as $shell | .steps[]
      | if $shell then .shell //= $shell else . end' "$(github_json "workflows/$1.yml")"
  fi
}

# Print the inputs of the step that uses an action. Usage: uses_of <workflow> <job> <action>
uses_of() {
  steps_of "$1" "$2" | jq -c --arg action "$3@" 'select(.uses // "" | startswith($action)) | .with'
}

# Run one named step, on Linux.
# Usage: run_step <workflow> <job> <step name> [VAR=value]...
#        run_step actions/<name> "" <step name> [VAR=value]...
run_step() {
  local step RUNNER_OS=Linux
  step="$(steps_of "$1" "$2" | jq -c --arg name "$3" 'select(.name == $name)')"
  if [[ -z "$step" ]]; then
    fail "$1 $2 has no step named '$3'"
    RC=1 OUT=""
    return
  fi
  run_script "$step" "${@:4}"
}

# Run the steps of a job until one fails. Sets RC and OUT.
# Usage: run_job <workflow> <job> <Linux or macOS>
run_job() {
  local condition uses step inner RUNNER_OS="$3"
  local -a steps
  RC=0 OUT=""
  steps=("${(@f)$(steps_of "$1" "$2" | jq -r '.if // "", .uses // "", tojson')}")
  for condition uses step in "${steps[@]}"; do
    case "$condition" in
      "" | "always()" | "runner.os == '$RUNNER_OS'") ;;
      "runner.os == '"*) continue ;;
      *)
        fail "This test cannot evaluate the condition: $condition"
        RC=1
        return
        ;;
    esac
    if [[ "$uses" == ./.github/actions/* ]]; then
      for inner in "${(@f)$(steps_of "${uses#./.github/}")}"; do
        run_script "$inner"
        (( RC == 0 )) || return 0
      done
    elif [[ -z "$uses" ]]; then
      run_script "$step"
      (( RC == 0 )) || return 0
    fi
  done
}

# Fake commands for the jobs of test.yml: package managers, and a git that clones nothing.
fake_packages() {
  fake sudo
  fake brew
  fake git 'for last; do :; done
case "$1" in
  clone) mkdir -p "$last"; exit ;;
  -C) case "$3" in checkout) exit ;; esac ;;
esac
exec "'"$BOX"'/tools/git" "$@"'
}

# A curl that "downloads" an archive with one program in it. Sets SHA256 to its checksum.
# Usage: fake_download <path of the program in the archive>
fake_download() {
  mkdir -p "$BOX/release/$1:h"
  print '#!/bin/sh' >"$BOX/release/$1"
  chmod +x "$BOX/release/$1"
  tar -czf "$BOX/release.tar.gz" -C "$BOX/release" "${1%%/*}"
  fake curl 'while [ $# -gt 0 ]; do
  [ "$1" = -o ] && cp "'"$BOX"'/release.tar.gz" "$2"
  shift
done'
  SHA256="$("$BOX/tools/sha256sum" "$BOX/release.tar.gz")"
  SHA256="${SHA256%% *}"
}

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

# ── Other jobs ──────────────────────────────────────────────────────────────

test_python_job_has_zsh_before_the_cortex_tests() {
  local installed=0 tested=0
  new_runner
  mkdir -p "$WORKSPACE/src/cortex"
  fake sudo
  fake pip
  fake ruff
  fake mypy
  fake python
  run_job lint python Linux
  assert_equals "$RC" 0 "$OUT"
  local -a calls=("${(@f)$(<"$CALLS")}")
  installed="${calls[(i)sudo apt-get install *zsh*]}"
  tested="${calls[(i)python -m pytest *]}"
  assert_less_than "$tested" $((${#calls} + 1)) "pytest was not run"
  assert_less_than "$installed" "$tested" "zsh is not installed before pytest: ${(j:; :)calls}"
}

test_gitleaks_is_installed_only_with_its_checksum() {
  local checksum
  for checksum in right wrong; do
    new_runner
    fake sudo
    fake_download gitleaks
    [[ $checksum == wrong ]] && SHA256="${(l:64::0:)}"
    run_step security scan "install gitleaks" GITLEAKS_SHA256="$SHA256"
    if [[ $checksum == right ]]; then
      assert_equals "$RC" 0 "$OUT"
      assert_contains "$(<"$CALLS")" "/usr/local/bin"
    else
      assert_not_equals "$RC" 0 "a wrong checksum"
      assert_not_contains "$(<"$CALLS")" "/usr/local/bin"
    fi
  done
}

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
