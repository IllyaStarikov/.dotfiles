#!/usr/bin/env zsh
# Test: the completion system, its styles and the plugins that zshrc asks for.
#
# zsh_startup_test.zsh checks when the completion dump is refreshed.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

describe "Zsh completion"

test_our_completions_are_registered() {
  # "<command> <function>" for each command on the first line of each file. What
  # follows an option such as -p is a pattern, which zsh keeps elsewhere.
  local -a files=("$DOTFILES_DIR"/src/zsh/completions/_*(N)) expected=() header
  local file name output
  for file in "${files[@]}"; do
    header=(${=${(f)"$(<"$file")"}[1]})
    assert_equals "${header[1]}" "#compdef" "first line of ${file:t}"
    for name in "${(@)header[2,-1]}"; do
      [[ "$name" == -* ]] && break
      expected+=("$name ${file:t}")
    done
  done
  assert_contains "${(F)expected}" "theme _theme" || return

  new_sandbox completion_registered
  # autoload +X reads the function's file, which fails when it does not parse.
  output="$(sandbox_zsh -ic '
    for name in "$@"; do
      autoload +X $_comps[$name] && print -r -- "RESULT $name $_comps[$name]"
    done' zsh "${(@)expected%% *}")"
  for name in "${expected[@]}"; do
    assert_contains "$output" "RESULT $name"
  done
}

test_bash_completions_can_register() {
  new_sandbox completion_bash
  assert_contains "$(sandbox_zsh -ic '
    complete -W "one two" zztool && print -r -- "RESULT $_comps[zztool]"')" \
    "RESULT _bash_complete"
}

test_completion_styles() {
  new_sandbox completion_styles
  local output
  output="$(sandbox_zsh -ic '
    for style in menu use-cache cache-path rehash matcher-list; do
      zstyle -g value ":completion:*" $style && print -r -- "RESULT $style $value"
    done')"
  # The first four come from completion-fix.zsh, the last one from zshrc.
  assert_contains "$output" "RESULT menu select"
  assert_contains "$output" "RESULT use-cache on"
  assert_contains "$output" "RESULT cache-path $SANDBOX/.cache/zsh/completions"
  assert_contains "$output" "RESULT rehash true"
  assert_contains "$output" "RESULT matcher-list m:{a-z}={A-Z}"
}

test_scripts_do_not_load_the_completion_system() {
  new_sandbox completion_script
  local probe='print -r -- "${+functions[compdef]} ${+functions[zinit]}"'
  assert_equals "$(sandbox_zsh -c "$probe")" "0 0"
}

# Stands in for zinit: records the calls and whether compinit ran before them.
make_zinit_stub() {
  mkdir -p "$1"
  cat >"$1/zinit.zsh" <<'STUB'
zinit() { print -r -- "zinit $* [compinit=${+_comps}]" >>"$STUB_LOG" }
zicdreplay() { print -r -- "zicdreplay [compinit=${+_comps}]" >>"$STUB_LOG" }
STUB
}

test_plugins_are_requested_in_order() {
  new_sandbox completion_plugins
  make_zinit_stub "$SANDBOX/.local/share/zinit/zinit.git"
  mkdir -p "$SANDBOX/.local/share/zinit/plugins/zsh-users---zsh-completions"
  sandbox_zsh -ic : >/dev/null
  assert_empty "$(sandbox_errors)"

  local -a calls=("${(@M)${(@f)$(<"$SANDBOX/log")}:#zi*}")
  # The completions must be in fpath before compinit. The rest waits for the prompt.
  assert_equals "${(F)calls}" 'zinit ice blockf [compinit=0]
zinit light zsh-users/zsh-completions [compinit=0]
zicdreplay [compinit=1]
zinit wait lucid for zdharma-continuum/fast-syntax-highlighting [compinit=1]
zinit wait lucid atload!_zsh_autosuggest_start for zsh-users/zsh-autosuggestions [compinit=1]
zinit ice wait0 lucid [compinit=1]
zinit light agkozak/zsh-z [compinit=1]'
}

test_no_plugin_is_downloaded_when_that_is_turned_off() {
  new_sandbox completion_no_download
  # The zinit of another home, inherited from the shell that started this one.
  local zinit="$SANDBOX/other/zinit.git"
  make_zinit_stub "$zinit"
  # The sandbox sets DOTFILES_SKIP_ZINIT_INSTALL and has no plugins.
  local -a SANDBOX_ENV=(ZINIT_HOME="$zinit")
  assert_contains "$(sandbox_zsh -f -c 'source "$HOME/.zshrc"; print "RESULT $ZINIT_HOME"')" \
    "RESULT $zinit"
  assert_empty "$(<"$SANDBOX/stderr")"
  assert_empty "$(<"$SANDBOX/log")" "zinit would clone these plugins"
}

run_test_functions
run_tests
