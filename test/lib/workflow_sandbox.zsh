#!/usr/bin/env zsh
# workflow_sandbox.zsh - Run the scripts inside .github/workflows and .github/actions
#
# Runs the `run` steps of a job in order, as GitHub does, in a throwaway checkout. The PATH holds
# only fake commands and an explicit list of harmless tools, so a step cannot install, download
# or change anything. Steps that use a published action are left out.
#
#   source "$DOTFILES_DIR/test/lib/test_helpers.zsh"
#   source "$DOTFILES_DIR/test/lib/workflow_sandbox.zsh"
#   new_runner                          # sets up BOX, WORKSPACE (the checkout) and CALLS
#   fake brew 'exit 1'                  # /bin/sh body; every call is recorded in CALLS
#   real zsh                            # the installed program instead
#   run_job lint shell Linux            # sets RC and OUT
#   run_step lint shell "check shell syntax" NAME=value

readonly GITHUB_DIR="$DOTFILES_DIR/.github"
readonly TOOLS=(
  awk basename bash cat chmod cp cut date dirname env find git grep gzip head id jq ln ls mkdir
  mktemp mv readlink rm sed sh sort tail tar tee tr uname wc xargs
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

# Every fake command is a link to this script. macOS checks each new executable file when it
# first runs, which takes seconds on a busy machine, and the tests make hundreds of fakes.
readonly RECORDER="${BOX:h}/recorder"
print -r -- "#!/bin/sh
name=\${0##*/}
printf '%s\n' \"\$name \$*\" >>'$CALLS'
[ ! -f '$BOX/fakes/'\"\$name\" ] || . '$BOX/fakes/'\"\$name\"" >"$RECORDER"
# The sha256sum of macOS has no --check.
print -r -- '#!/bin/sh
[ ! -x /usr/bin/shasum ] || exec /usr/bin/shasum -a 256 "$@"
exec /usr/bin/sha256sum "$@"' >"${BOX:h}/sha256sum"
# Arch has no shasum where programs usually are. The workflows only call shasum -a 256.
print -r -- '#!/bin/sh
[ ! -x /usr/bin/shasum ] || exec /usr/bin/shasum "$@"
shift 2
exec /usr/bin/sha256sum "$@"' >"${BOX:h}/shasum"
chmod +x "$RECORDER" "${BOX:h}"/{sha256sum,shasum}

# Start with a new runner: an empty home directory, a committed checkout and no fake commands.
new_runner() {
  local template="${BOX:h}/template"
  [[ -d "$template" ]] || { create_runner && mv "$BOX" "$template"; }
  rm -rf "$BOX"
  cp -R "$template" "$BOX"
}

create_runner() {
  local tool
  mkdir -p "$BOX"/{home,temp,bin,tools,fakes}
  : >"$CALLS"
  : >"$BOX/github_path"
  : >"$BOX/github_env"
  for tool in "${TOOLS[@]}"; do
    ln -s "$(whence -p "$tool")" "$BOX/tools/$tool"
  done
  ln -s "${BOX:h}"/{sha256sum,shasum} "$BOX/tools/"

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
  print -r -- "$2" >"$BOX/fakes/${1:t}"
  ln -sf "$RECORDER" "$WORKSPACE/$1"
}

# Put a command into the PATH that records its calls. Usage: fake <name> [sh code]
fake() {
  print -r -- "${2:-:}" >"$BOX/fakes/$1"
  ln -sf "$RECORDER" "$BOX/bin/$1"
}

# Put a real program into the PATH. Usage: real <name>
real() {
  local program="$(whence -p "$1")"
  # A shim of pyenv needs the home directory to find the program.
  [[ "$1" == python3 ]] && program="$(python3 -c 'import sys; print(sys.executable)')"
  ln -sf "$program" "$BOX/bin/$1"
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
  variables=("${(@)variables//$WORKSPACE_EXPRESSION/$WORKSPACE}")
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

# Print the steps of a job or of a composite action, one JSON object per line. A step gets the
# shell and the variables of its job and its workflow.
steps_of() {
  if [[ "$1" == actions/* ]]; then
    jq -c '.runs.steps[]' "$(github_json "$1/action.yml")"
  else
    jq -c --arg job "$2" '(.env // {}) as $env | .jobs[$job] | ($env + (.env // {})) as $env
      | .defaults.run.shell as $shell | .steps[] | .env = $env + (.env // {})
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
  local RUNNER_OS="$3"
  RC=0 OUT=""
  run_steps "$1" "$2" '{}'
}

# Usage: run_steps <workflow or actions/name> <job or ""> <inputs of the action, as JSON>
run_steps() {
  local condition uses step input inputs="$3"
  local -a steps
  steps=("${(@f)$(steps_of "$1" "$2" | jq -r '.if // "", .uses // "", tojson')}")
  for condition uses step in "${steps[@]}"; do
    case "$condition" in
      "" | "always()" | "runner.os == '$RUNNER_OS'") ;;
      "runner.os == '"*) continue ;;
      "inputs."*" == 'true'")
        input="${${condition#inputs.}% ==*}"
        [[ "$(jq -r --arg input "$input" '.[$input]' <<<"$inputs")" == true ]] || continue
        ;;
      *)
        fail "This test cannot evaluate the condition: $condition"
        RC=1
        return
        ;;
    esac
    if [[ "$uses" == ./.github/actions/* ]]; then
      run_steps "${uses#./.github/}" "" "$(jq -c '.with // {}' <<<"$step")"
    elif [[ -z "$uses" ]]; then
      run_script "$step"
    fi
    (( RC == 0 )) || return 0
  done
}

# Fake commands for jobs that run the tests: package managers, and a git that clones nothing.
fake_packages() {
  fake sudo
  fake brew '[ "$1" != --prefix ] || echo /homebrew'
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
  ln -s "$RECORDER" "$BOX/release/$1"
  tar -czf "$BOX/release.tar.gz" -C "$BOX/release" "${1%%/*}"
  fake curl 'while [ $# -gt 0 ]; do
  [ "$1" = -o ] && cp "'"$BOX"'/release.tar.gz" "$2"
  shift
done'
  SHA256="$("$BOX/tools/sha256sum" "$BOX/release.tar.gz")"
  SHA256="${SHA256%% *}"
}
