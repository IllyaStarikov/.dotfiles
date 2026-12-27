#!/usr/bin/env zsh
# Tests for the completion of the `theme` command.

export TEST_DIR="${TEST_DIR:-${0:A:h}/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"

source "$TEST_DIR/lib/test_helpers.zsh"
zmodload zsh/zpty

describe "Theme completion"

if ! command -v jq >/dev/null 2>&1; then
  skip "jq is not installed"
  exit 77
fi

sandbox_theme
export DOTFILES="$DOTFILES_DIR"
readonly COMPLETIONS="$DOTFILES_DIR/src/zsh/completions"

# Set REPLY to what a fresh shell offers for a command line.
#
# The shell prints each match between markers instead of drawing a menu, by
# replacing compadd, which every completion function uses to add its matches.
complete_line() {
  local chunk output=""
  zpty shell "env -u ZDOTDIR TERM=dumb zsh -f"
  zpty -w shell "PS1= RPS1=; fpath=(${(q)COMPLETIONS} \$fpath)
    autoload -Uz compinit && compinit -D -u
    zstyle ':completion:*' completer _complete
    compadd() {
      if [[ \${@[1,(i)(-|--)]} == *-(O|A|D)\ * ]]; then
        builtin compadd \"\$@\"; return
      fi
      local -a found; builtin compadd -O found \"\$@\"
      (( \$#found )) && print -rl -- \"<match>\"\${^found}\"</match>\"
      builtin compadd \"\$@\"
    }
    finish() { compstate[insert]=''; compstate[list]=''; print '<do''ne>' }
    show() { comppostfuncs=(finish); zle complete-word }
    zle -N show; bindkey '^I' show; print '<rea''dy>'"
  zpty -r -m shell chunk '*<ready>*' || fail "The shell did not start"
  zpty -w -n shell "$1"$'\t'
  zpty -r -m shell output '*<done>*' || fail "Nothing was completed for '$1'"
  zpty -d shell
  REPLY="$(print -r -- "$output" | tr -d '\r' \
    | sed -n 's/.*<match>\(.*\)<\/match>.*/\1/p' | sort -u)"
}

test_offers_exactly_the_documented_options() {
  local documented
  documented="$("$DOTFILES_DIR/src/theme/switch-theme.sh" --help \
    | sed -n '/^OPTIONS:/,/^$/p' | grep -oE -- '--[a-z]+' | sort -u)"
  assert_contains "$documented" "--local"
  complete_line "theme --"
  assert_equals "$REPLY" "$documented"
}

test_list_completes_families() {
  local families
  families="$(jq -r '.families | keys[]' "$DOTFILES_DIR/config/themes.json" | sort -u)"
  complete_line "theme --list "
  assert_equals "$REPLY" "$families"
}

test_options_that_need_a_theme_complete_one() {
  local option
  for option in -t --terminal -s --shell --tmux; do
    complete_line "theme $option tokyonight_n"
    assert_equals "$REPLY" tokyonight_night "$option"
  done
}

test_first_word_completes_families_names_and_shortcuts() {
  complete_line "theme mo"
  assert_equals "$REPLY" "$(print -l mocha monokai monokai_{classic,machine,octagon,pro} \
    monokai_{ristretto,spectrum} monokaiclassic monokaiclassic_default moon | sort -u)"
}

test_second_word_completes_variants_of_the_family() {
  complete_line "theme catppuccin "
  assert_equals "$REPLY" "$(print -l frappe latte macchiato mocha)"
  complete_line "theme storm "
  assert_empty "$REPLY" "There is nothing to add to a shortcut"
}

# The switcher takes a family and a variant after an option, too.
test_second_word_after_an_option_completes_variants() {
  local option
  for option in -v --local --tmux --shell -t "--local --tmux"; do
    complete_line "theme $option catppuccin "
    assert_equals "$REPLY" "$(print -l frappe latte macchiato mocha)" "$option"
  done
}

run_test_functions
run_tests
