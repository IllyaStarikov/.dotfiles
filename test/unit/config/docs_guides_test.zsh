#!/usr/bin/env zsh
# Unit tests for doc/guides: the commands of the theme guide run as they are typed, its recipes for
# a new theme and a new application work, a theme switch writes the files that it lists, and the
# settings, keys, formatters and indentation on the other pages are the ones of this repository.
# docs_zinit_test.zsh checks the Zinit guide.
# unit/nvim/editor_guides_test.zsh checks doc/guides/editor.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

setopt extended_glob

GUIDES="$DOTFILES_DIR/doc/guides"
THEMES="$GUIDES/terminal/theme-system.md"
TERMINALS="$GUIDES/terminal/README.md"
TOOLS="$GUIDES/tools/README.md"
INDENTATION="$GUIDES/development/indentation_guide.md"
STYLE="$GUIDES/development/style_guide.md"
SRC="$DOTFILES_DIR/src"
TAB=$'\t'

# ---- Reading a page ----

# Print one section of a page, with its subsections. Usage: section <title> <file>
section() {
  awk -v wanted="$1" '
    /^```/ { fenced = !fenced }
    !fenced && /^#+ / {
      level = index($0, " ") - 1
      if (substr($0, level + 2) == wanted) { depth = level; next }
      if (level <= depth) { depth = 0 }
    }
    depth
  ' "$2"
}

# Print the lines of the fenced blocks in one language, from standard input.
code_in() {
  awk -v start='```'"$1" '/^```/ { inside = !inside; wanted = $0 == start; next } inside && wanted'
}

# Print the cells of each table row in standard input, without the title and the line below it,
# with a tab between them and without the backticks.
table_rows() {
  awk '
    !/^\|/ { row = 0; next }
    ++row > 2 {
      gsub(/^\| *| *\|$|`/, "")
      gsub(/ *\| */, "\t")
      print
    }
  '
}

# ---- Running the theme commands ----

# macOS and GNOME are asked for the appearance with these, and say that it is dark. A kitty that
# runs on this machine must not be found.
STUBS="${TEST_TMP_DIR:A}/stubs"
mkdir -p "$STUBS"
print -r -- $'#!/bin/sh\necho Dark' >"$STUBS/defaults"
print -r -- $'#!/bin/sh\necho "\'prefer-dark\'"' >"$STUBS/gsettings"
print -r -- $'#!/bin/sh\nexit 1' >"$STUBS/pgrep"
chmod +x "$STUBS"/{defaults,gsettings,pgrep}

# Move to a new, empty home directory with a copy of the files that the theme commands use: the
# guide says to add a theme to them. Usage: new_theme_home [family]...  (default: every family)
new_theme_home() {
  local base="${TEST_TMP_DIR:A}" copy name
  base="$(mktemp -d "$base/guides.XXXXXX")" || exit 1
  () {
    local TEST_TMP_DIR="$base"
    sandbox_theme
  }
  if [[ "$HOME" != "$base"/* ]]; then
    fail "The home directory is not in the sandbox"
    exit 1
  fi

  copy="$HOME/.dotfiles"
  mkdir -p "$copy"/{config,src/{scripts,theme,zsh}}
  cp -R "$SRC/lib" "$copy/src/"
  cp "$SRC/scripts/theme" "$copy/src/scripts/"
  cp "$SRC/zsh/aliases.zsh" "$copy/src/zsh/"
  cp "$SRC"/theme/*(.) "$copy/src/theme/"
  local -a families=("$SRC"/theme/*(/:t))
  (( $# )) && families=(templates "$@")
  for name in $families; do cp -R "$SRC/theme/$name" "$copy/src/theme/"; done
  jq --args '.families |= with_entries(select(.key | IN($ARGS.positional[])))' $families \
    <"$DOTFILES_DIR/config/themes.json" >"$copy/config/themes.json"
}

# Run shell code as the reader types it, but without a terminal. Sets REPLY to what it prints and
# STATUS to its exit status.
typed() {
  STATUS=0
  REPLY="$(
    unset KITTY_LISTEN_ON THEME_LIGHT THEME_DARK
    export DOTFILES="$HOME/.dotfiles"
    path=("$STUBS" "$DOTFILES/src/scripts" $path)
    "${commands[zsh]}" -fc 'source "$DOTFILES/src/zsh/aliases.zsh"; eval "$1"' zsh "$1" 2>&1 \
      </dev/null
  )" || STATUS=$?
}

# Print the theme that the last switch has saved.
saved_theme() {
  sed -n 's/^export MACOS_THEME="\(.*\)"$/\1/p' "$XDG_CONFIG_HOME/theme/current-theme.sh"
}

require_jq() {
  command -v jq >/dev/null 2>&1 && return 0
  skip "jq is not installed"
  return 1
}

test_theme_commands_run_as_typed() {
  require_jq || return 0
  local page line STATUS REPLY
  local -i count=0
  new_theme_home
  for page in "$TERMINALS" "$THEMES"; do
    # The theme that the reader adds is in a test of its own.
    awk '/^#+ / { own = $0 ~ /Adding a Theme/ } !own' "$page" | code_in bash \
      | grep -E '(^|[ /])(theme|theme-local|switch-theme\.sh)( |$)' \
      | while IFS= read -r line; do
        count+=1
        typed "$line"
        (( STATUS == 0 )) || fail "${page:t}: $line fails: $REPLY"
        # On a terminal the bare command opens the picker, and does not follow the system.
        [[ "$line" != theme[[:blank:]]#(\#*|) || "$line" == *[Pp]ick* ]] \
          || fail "${page:t}: theme without an argument opens a picker: $line"
      done
  done
  assert_greater_than $count 8 "the pages should show theme commands"
}

test_default_themes_are_those_of_the_switcher() {
  require_jq || return 0
  local mode theme rest STATUS REPLY
  local -i count=0
  new_theme_home
  while IFS=$TAB read -r mode theme rest; do
    count+=1
    typed "theme --shell ${(L)mode}"
    assert_contains "$REPLY" "MACOS_THEME=\"$theme\"" "$mode"
    assert_contains "$REPLY" "MACOS_VARIANT=\"${(L)mode}\"" "$mode"
  done < <(table_rows <"$THEMES" | grep -E "^(Light|Dark)$TAB")
  assert_equals $count 2 "the page should have both defaults"
}

test_own_defaults_are_used() {
  require_jq || return 0
  local code name mode STATUS REPLY
  local -A own
  new_theme_home
  code="$(code_in bash <"$THEMES" | grep '^export THEME_')"
  for name in LIGHT DARK; do
    own[$name]="$(sed -nE "s/^export THEME_$name=\"?([a-z0-9_]+)\"?.*/\1/p" <<<"$code")"
    assert_not_empty "$own[$name]" "the page should set THEME_$name"
  done
  # The stand-ins say that the system is dark.
  own[AUTO]="$own[DARK]"
  for mode in LIGHT DARK AUTO; do
    typed "$code"$'\n'"theme ${(L)mode}"
    assert_equals "$(saved_theme)" "$own[$mode]" "theme ${(L)mode}: $REPLY"
  done
}

test_theme_variables_exist() {
  require_jq || return 0
  local name STATUS REPLY
  local -a names=(${(fu)"$(grep -oE '\bTHEME_[A-Z_]+\b' "$THEMES")"})
  new_theme_home
  typed "theme --help"
  assert_greater_than $#names 1 "the page should name variables"
  # THEME_FILES is a list in the script, for those who add an application.
  for name in ${names:#THEME_FILES}; do
    assert_contains "$REPLY" "$name" "theme --help should list the variables of the page"
  done
}

test_listed_files_are_the_ones_that_a_switch_writes() {
  require_jq || return 0
  local listed written STATUS REPLY
  new_theme_home
  typed "theme storm"
  written="$(find "$XDG_CONFIG_HOME" -type f | sed "s|^$HOME|~|" | sort)"
  listed="$(section "What a Switch Changes" "$THEMES" | table_rows | cut -f1 | sort)"
  assert_equals "$listed" "$written"
}

test_paths_exist_after_a_switch() {
  require_jq || return 0
  local name STATUS REPLY
  new_theme_home
  typed "theme storm"
  # A file for the reader's own settings
  touch "$HOME/.zshrc.local"
  local -a names=(${(fu)"$(grep -oE '(~|/tmp)/[A-Za-z0-9_./-]*[A-Za-z0-9_-]' "$THEMES")"})
  assert_greater_than $#names 5 "the page should name files"
  for name in $names; do
    [[ -e "${name/#\~/$HOME}" ]] || fail "there is no $name"
  done
}

# Follow the recipe: put its entry into themes.json where it says, and run its commands in order.
test_recipe_for_a_theme_works() {
  require_jq || return 0
  local recipe entry family variant config STATUS REPLY
  new_theme_home tokyonight
  # Its code blocks are indented, because they belong to the steps of a list.
  recipe="$(section "Adding a Theme" "$THEMES" | sed 's/^   //')"
  entry="$(code_in json <<<"$recipe")"
  assert_not_empty "$entry" "the recipe should have an entry for themes.json" || return 0
  family="$(jq -r 'keys[0]' <<<"{$entry}")"
  variant="$(jq -r '.[].variants | keys[0]' <<<"{$entry}")"
  assert_match "$family $variant" '^[a-z0-9]+ [a-z0-9_]+$' "the entry should name a theme"
  [[ ! -e "$SRC/theme/$family" ]] || fail "$family is a family of this repository"

  local themes="$HOME/.dotfiles/config/themes.json"
  config="$(jq --argjson entry "{$entry}" '.families += $entry' "$themes")"
  print -r -- "$config" >"$themes"
  typed "set -e"$'\n'"$(code_in bash <<<"$recipe")"
  assert_equals "$STATUS" 0 "$REPLY"
  ! command -v nvim >/dev/null 2>&1 || assert_contains "$REPLY" "All text is readable"
  assert_equals "$(saved_theme)" "${family}_$variant"
  typed "theme --list $family"
  assert_contains "$REPLY" "${family}_$variant" "the theme should be listed"
}

# Follow the recipe for an application with the file foot.ini. Each script is changed only when the
# page says so, and what the scripts then do shows whether the page left one out.
test_recipe_for_an_application_works() {
  require_jq || return 0
  local recipe instruction script change changed theme STATUS REPLY
  new_theme_home tokyonight
  theme="$HOME/.dotfiles/src/theme"
  recipe="$(section "Adding an Application" "$THEMES" | tr -s '[:space:]' ' ')"
  print -r -- 'background={{bg}}' >"$theme/templates/foot.ini"
  for instruction script change in \
    'list in `generate-theme.sh`' generate-theme.sh \
    's/(for config in )/\1foot.ini /' \
    '`GENERATED_FILES` in `regenerate-all.sh`' regenerate-all.sh \
    's/(GENERATED_FILES=\()/\1foot.ini/' \
    '`THEME_FILES` in `validate-themes.sh`' validate-themes.sh \
    's/^(THEME_FILES=\()/\1foot.ini/' \
    'In `switch-theme.sh`, add the file and its destination to `THEME_FILES`' switch-theme.sh \
    's|^(THEME_FILES=\()|\1foot.ini "$CONFIG_HOME/foot/theme.ini"|' \
    'the directory of the destination to the `mkdir` in `main`' switch-theme.sh \
    's/(mkdir .*\{)theme,/\1foot,theme,/'; do
    [[ "$recipe" == *"$instruction"* ]] || continue
    changed="$(sed -E "$change" "$theme/$script")"
    [[ "$changed" != "$(<"$theme/$script")" ]] || fail "$script has no $instruction"
    print -r -- "$changed" >"$theme/$script"
  done

  typed "$theme/regenerate-all.sh"
  assert_equals "$STATUS" 0 "$REPLY"
  typed "$theme/validate-themes.sh"
  assert_equals "$STATUS" 0 "$REPLY"
  typed "theme storm"
  assert_equals "$STATUS" 0 "$REPLY"
  assert_equals "$(cat "$XDG_CONFIG_HOME/foot/theme.ini")" "background=#24283b"
  # A new template has to show up as a difference.
  print -r -- 'foreground={{fg}}' >>"$theme/templates/foot.ini"
  typed "$theme/regenerate-all.sh --check"
  assert_contains "$REPLY" "tokyonight/storm" "--check should look at the new file"
}

# ---- Terminals ----

# Print "section.name<TAB>value" for each setting of alacritty.toml.
alacritty_settings() {
  awk -v OFS='\t' '
    /^\[/ { gsub(/[][]/, ""); section = $1; next }
    /^[a-z_]+ *= / {
      sub(/ +#.*$/, "")
      name = $1
      sub(/^[^=]*= */, "")
      gsub(/"/, "")
      print section "." name, $0
    }
  ' "$SRC/alacritty.toml"
}

# Print "name<TAB>value" for each setting of kitty.conf. The value of symbol_map is its font.
kitty_settings() {
  sed -nE 's/^symbol_map +[^ ]+ +/symbol_map /; s/^([a-z_]+) +(.*[^ ]) *$/\1'"$TAB"'\2/p' \
    "$SRC/kitty/kitty.conf"
}

# Run a wezterm command that opens no window. Usage: wezterm_with <config file> <argument>...
wezterm_with() {
  local config="$1" home="${TEST_TMP_DIR:A}/wezterm"
  shift
  mkdir -p "$home/run"
  env -i HOME="$home" PATH="$PATH" XDG_RUNTIME_DIR="$home/run" \
    wezterm --config-file "$config" "$@" 2>/dev/null
}

# Print "name<TAB>value" for the settings that WezTerm has after it loaded wezterm.lua. The value
# of a font is its first family.
wezterm_settings() {
  local probe="${TEST_TMP_DIR:A}/probe.lua" output="${TEST_TMP_DIR:A}/wezterm_settings"
  cat >"$probe" <<LUA
local config = dofile("$SRC/wezterm/wezterm.lua")
local file = assert(io.open("$output", "w"))
file:write("config.font\t", config.font.font[1].family, "\n")
for _, name in ipairs({ "font_size", "scrollback_lines" }) do
  file:write("config.", name, "\t", tostring(config[name]), "\n")
end
file:close()
return config
LUA
  wezterm_with "$probe" show-keys >/dev/null
  cat "$output"
}

# Compare one column of the table of shared settings with "name<TAB>value" lines from standard
# input. Usage: check_shared_settings <column title>
check_shared_settings() {
  local name value
  local -A actual=()
  local -a titles cells
  local -i column count=0
  while IFS=$TAB read -r name value; do actual[$name]="$value"; done
  titles=("${(@ps:\t:)$(section "Shared Settings" "$TERMINALS" \
    | sed -nE '/^\| Setting /{ s/^\| *| *\|$//g; s/ *\| */'"$TAB"'/g; p; }')}")
  column=${titles[(Ie)$1]}
  if (( ! column )); then
    fail "the table has no column for $1"
    return
  fi
  section "Shared Settings" "$TERMINALS" | table_rows | while IFS=$TAB read -rA cells; do
    count+=1
    name="$cells[column]"
    # WezTerm and Alacritty write 18 as 18.0.
    assert_equals "${${actual[$name]:-(not set)}%.0}" "$cells[2]" "$1: $name"
  done
  assert_greater_than $count 2 "the table should list settings"
}

test_shared_settings_are_those_of_alacritty() {
  check_shared_settings Alacritty < <(alacritty_settings)
}

test_shared_settings_are_those_of_kitty() {
  check_shared_settings kitty < <(kitty_settings)
}

test_shared_settings_are_those_of_wezterm() {
  command -v wezterm >/dev/null 2>&1 || { skip "wezterm is not installed"; return; }
  check_shared_settings WezTerm < <(wezterm_settings)
}

# The actions on the page, as WezTerm, kitty and Alacritty call them, with _ for a blank. A dash
# is for an action that Alacritty does not have.
typeset -A ACTIONS=(
  "New window"           "SpawnWindow new_os_window SpawnNewInstance"
  "New tab"              "SpawnTab new_tab CreateNewTab"
  "Close tab"            "CloseCurrentTab close_tab -"
  "Previous tab"         "ActivateTabRelative(-1) previous_tab SelectPreviousTab"
  "Next tab"             "ActivateTabRelative(1) next_tab SelectNextTab"
  "Split side by side"   "SplitHorizontal launch_--location=vsplit -"
  "Split top and bottom" "SplitVertical launch_--location=hsplit -"
  "Close split"          "CloseCurrentPane close_window -"
  "Larger font"          "IncreaseFontSize change_font_size_all_+ IncreaseFontSize"
  "Smaller font"         "DecreaseFontSize change_font_size_all_- DecreaseFontSize"
  "Fullscreen"           "ToggleFullScreen toggle_fullscreen ToggleFullscreen"
)

# These print "cmd+key<TAB>action" for the shortcuts with Cmd, in lower case.
kitty_keys() {
  sed -nE 's/^map (cmd\+[^ ]+) +(.*)$/\1 \2/p' "$SRC/kitty/kitty.conf" \
    | sed 's/+plus /++ /; s/+minus /+- /; s/ /'"$TAB"'/; s/ /_/g'
}

wezterm_keys() {
  local key action line="^ *\{ key = '([^']+)', mods = 'SUPER', action = act\.(.*) \},\$"
  wezterm_with "$SRC/wezterm/wezterm.lua" show-keys --lua \
    | sed -nE "/key_tables/q; s/$line/\1$TAB\2/p" | while IFS=$TAB read -r key action; do
      # A capital letter is one that is typed with Shift.
      [[ "$key" == [A-Z] ]] && key="shift+$key"
      print -r -- "cmd+${(L)key}$TAB$action"
    done
}

alacritty_keys() {
  awk -v OFS='\t' '
    function flush() { if (mods == "Command" && mode == "") print "cmd+" tolower(key), action }
    /^\[/ { flush(); key = mods = mode = action = "" }
    /^(key|mods|mode|action) = / {
      name = $1
      sub(/^[^"]*"/, "")
      sub(/".*/, "")
      if (name == "key") key = $0
      if (name == "mods") mods = $0
      if (name == "mode") mode = $0
      if (name == "action") action = $0
    }
    END { flush() }
  ' "$SRC/alacritty.toml" | sed 's/+return/+enter/; s/+plus/++/; s/+minus/+-/'
}

# Compare the keys in one column of the table with "key<TAB>action" lines from standard input. An
# action without a key on the page must have none in the config either.
# Usage: check_keys <number of the terminal in ACTIONS> <column>
check_keys() {
  local key action label wanted
  local -A bound=()
  local -a cells
  local -i count=0
  while IFS=$TAB read -r key action; do bound[$key]="$action"; done
  assert_greater_than $#bound 5 "the shortcuts of the config should be read"
  while IFS=$TAB read -rA cells; do
    count+=1
    label="$cells[1]"
    key="${(L)cells[$2]:-}"
    if (( ! ${+ACTIONS[$label]} )); then
      fail "this test does not know the action $label"
      continue
    fi
    wanted="${${=ACTIONS[$label]}[$1]}"
    if [[ -n "$key" ]]; then
      [[ "${bound[$key]:-nothing}" == "$wanted"* ]] \
        || fail "$key is ${bound[$key]:-nothing}, and not: $label"
    elif [[ -n "${(M)bound:#$wanted*}" ]]; then
      fail "the page lacks a key for: $label"
    fi
  done < <(section "Shared Shortcuts" "$TERMINALS" | table_rows)
  assert_greater_than $count 8 "the page should list shortcuts"
}

test_shared_shortcuts_are_those_of_wezterm() {
  command -v wezterm >/dev/null 2>&1 || { skip "wezterm is not installed"; return; }
  check_keys 1 2 < <(wezterm_keys)
}

test_shared_shortcuts_are_those_of_kitty() {
  check_keys 2 2 < <(kitty_keys)
}

test_shared_shortcuts_are_those_of_alacritty() {
  check_keys 3 3 < <(alacritty_keys)
}

# The palette of 256 colors also looks right on a terminal that cannot show 24-bit color.
test_color_check_uses_24_bit_color() {
  local code output locale=C.UTF-8
  # zsh prints the icons only in a UTF-8 locale.
  [[ "$OSTYPE" == darwin* ]] && locale=en_US.UTF-8
  code="$(section Troubleshooting "$TERMINALS" | code_in bash)"
  output="$(env -i PATH=/usr/bin:/bin TERM=xterm-256color LC_ALL=$locale \
    "${commands[zsh]}" -fc "$code" 2>&1)" || fail "the commands fail: $output"
  local -a colors=(${(fu)"$(grep -oE '\[[34]8;2;[0-9]+;[0-9]+;[0-9]+m' <<<"$output")"})
  assert_greater_than $#colors 50 "the check should print a gradient"
  assert_not_contains "$output" "8;5;" "these are the 256 colors"
}

# ---- Development ----

test_formatters_are_those_that_fixy_runs() {
  require_jq || return 0
  local language text extension
  local -A extensions=(Python py JavaScript/TypeScript ts Shell sh Lua lua)
  local -i count=0
  section "Automatic Formatting" "$INDENTATION" \
    | sed -nE 's/^- ([A-Za-z\/]+): (.*)$/\1'"$TAB"'\2/p' | while IFS=$TAB read -r language text; do
      count+=1
      extension="${extensions[$language]:-}"
      [[ -n "$extension" ]] || { fail "this test does not know $language"; continue; }
      assert_equals "$(grep -oE '`[^`]+`' <<<"$text" | tr -d '`')" \
        "$(jq -r --arg extension "$extension" \
          '.extensions[$extension] | (.formatters + (.additional // []))[]' \
          "$DOTFILES_DIR/config/fixy.json")" "$language"
    done
  assert_greater_than $count 3 "the page should list formatters"
}

test_style_guide_files_exist() {
  local name
  if [[ ! -e "$DOTFILES_DIR/styleguide/pyguide.md" ]]; then
    skip "the styleguide submodule is not checked out"
    return
  fi
  local -a names=(${(f)"$(section "Available Style Guide Resources" "$INDENTATION" \
    | sed -n 's/^- //p' | grep -oE '`[^`]+`' | tr -d '`')"})
  assert_greater_than $#names 10 "the page should list files"
  for name in $names; do
    [[ -e "$DOTFILES_DIR/styleguide/$name" ]] || fail "there is no styleguide/$name"
  done
}

# Open a file of each kind in Neovim, with the settings of this repository but without plugins, and
# compare what it gets with the tables. The limits that autocmds.lua does not set come from the
# EditorConfig file.
test_language_settings_are_those_of_neovim() {
  command -v nvim >/dev/null 2>&1 || { skip "nvim is not installed"; return; }
  local home="${TEST_TMP_DIR:A}/style_guide" title language limit notes file
  local -a cells expected
  local -A files=(
    C/C++                 "a.c a.cpp a.cc a.h a.hpp"
    Shell/Bash            "a.sh a.bash a.zsh a.fish"
    JavaScript/TypeScript "a.js a.ts a.jsx a.tsx a.json"
    HTML/CSS              "a.html a.css a.scss a.sass a.less"
    Swift a.swift  Lua a.lua  LaTeX a.tex  Ruby a.rb  YAML/TOML "a.yaml a.toml"
    Markdown a.md  Python a.py  Rust a.rs  Go a.go  Makefile Makefile
  )
  for title in 2-Space 4-Space Tab; do
    while IFS=$TAB read -rA cells; do
      language="${cells[1]//\*/}"
      # The table of the languages with tabs has no limits.
      limit=", column $cells[3]" notes="$cells[-1]"
      [[ "$title" != Tab ]] || limit=""
      [[ -n "${files[$language]:-}" ]] || { fail "this test does not know $language"; continue; }
      for file in ${=files[$language]}; do
        expected+=("$file: $title$limit${${(M)notes:#*spell check*}:+, spell check}")
      done
    done < <(section "Languages with $title Indentation" "$STYLE" | table_rows)
  done
  assert_greater_than $#expected 20 "the page should list languages" || return 0

  mkdir -p "$home"
  cp "$SRC/editorconfig" "$home/.editorconfig"
  cat >"$home/init.lua" <<'LUA'
local src = vim.env.DOTFILES_DIR .. "/src/neovim"
package.path = src .. "/?.lua;" .. src .. "/?/init.lua;" .. package.path
vim.g.dotfiles = vim.env.HOME -- where there is no personal dictionary
require("core")
dofile(src .. "/autocmds.lua")
LUA
  cat >"$home/report.lua" <<'LUA'
local lines = {}
for _, file in ipairs(vim.split(vim.env.FILES, " ")) do
  vim.cmd("silent edit " .. file)
  local line = file .. ": Tab"
  if vim.bo.expandtab then
    local limit = vim.bo.textwidth > 0 and vim.bo.textwidth or "-"
    line = ("%s: %d-Space, column %s"):format(file, vim.fn.shiftwidth(), limit)
  end
  table.insert(lines, line .. (vim.wo.spell and ", spell check" or ""))
end
vim.fn.writefile(lines, "report")
LUA
  (
    cd "$home" || exit 1
    export DOTFILES_DIR HOME="$home" FILES="${(j: :)${(@)expected%%:*}}"
    export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
    export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
    unset NVIM DOTFILES
    nvim --headless --clean -n -i NONE -u init.lua -c "luafile report.lua" -c "qall!" \
      </dev/null >output 2>&1
  )
  if [[ ! -e "$home/report" ]]; then
    fail "Neovim fails: $(<"$home/output")"
    return
  fi
  local -a actual=("${(@f)$(<"$home/report")}")
  local -i i
  for (( i = 1; i <= $#expected; i++ )); do
    [[ "${actual[i]:-}" == "$expected[i]" ]] \
      || fail "the page has \"$expected[i]\", and Neovim \"${actual[i]:-}\""
  done
}

# ---- Tools ----

test_formatters_on_the_tools_page_are_those_that_fixy_runs() {
  require_jq || return 0
  local languages formatters language
  local -i count=0
  section "Universal Code Formatter (fixy)" "$TOOLS" | grep '^|' | sed 's/`//g' | table_rows \
    | while IFS=$TAB read -r languages formatters; do
      for language in "${(@s:, :)languages}"; do
        count+=1
        assert_equals "$formatters" "$(jq -r --arg language "$language" '
          [.extensions[] | select(.language == $language)
            | [(.formatters, .additional // empty) | join(", ")] | join(", and then ")]
          | unique[]' "$DOTFILES_DIR/config/fixy.json")" "$language"
      done
    done
  assert_greater_than $count 5 "the page should list languages"
}

# In a directory with the files of the examples, and always as a dry run
test_fixy_commands_run_as_typed() {
  require_jq || return 0
  local line output project="${TEST_TMP_DIR:A}/fixy_project"
  local -i count=0
  mkdir -p "$project/src"
  touch "$project"/{file.py,main.lua,src/file.py}
  git init -q "$project"
  section "Universal Code Formatter (fixy)" "$TOOLS" | code_in bash | grep '^fixy ' \
    | while IFS= read -r line; do
      count+=1
      output="$(cd "$project" && fixy() { zsh "$SRC/scripts/fixy" --dry-run "$@"; } \
        && eval "$line" 2>&1)" || fail "$line fails: $output"
      [[ "$line" == *--help* ]] || assert_match "$output" '\.(py|lua)' "$line"
    done
  assert_greater_than $count 2 "the page should show commands"
}

# Add a variable to each file of the table, and see which shells have it.
test_settings_files_reach_the_shells_that_the_page_says() {
  local SANDBOX STUBS file text content
  local -a files scripts
  local -i number=0
  new_sandbox tool_settings
  while IFS=$TAB read -r text file; do
    number+=1
    files+=("$number")
    [[ "$text" == *script* ]] && scripts+=("$number")
    file="$SANDBOX/${${file/#src\//.dotfiles/src/}#\~/}"
    if [[ "${file:h:A}/" != "${SANDBOX:A}"/* ]]; then
      fail "$file is not in the sandbox"
      return
    fi
    content=""
    [[ ! -e "$file" ]] || content="$(<"$file")"
    # The files of this repository are links here. mv replaces the link, and not what it leads to.
    print -r -- "$content"$'\n'"export FROM_TABLE=\"\$FROM_TABLE $number\"" >"$SANDBOX/changed"
    mv -f "$SANDBOX/changed" "$file"
  done < <(section "Shell Settings" "$TOOLS" | table_rows)
  assert_greater_than $number 3 "the page should list files" || return 0
  local probe='print -r -- RESULT ${(on)=FROM_TABLE}'
  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT $files" "the prompt"
  assert_equals "$(sandbox_zsh -c "$probe")" "RESULT $scripts" "scripts"
}

# ---- Links ----

# Print the anchors that GitHub gives the headings of a page.
anchors_of() {
  awk '/^```/ { fenced = !fenced } !fenced && sub(/^#+ /, "")' "$1" \
    | sed -E 's/\[([^]]*)\]\([^)]*\)/\1/g' | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9 _-]//g; s/ /-/g'
}

test_links_resolve() {
  local page link target
  local -i count=0
  for page in "$GUIDES"/README.md "$GUIDES"/{development,terminal,tools}/*.md; do
    grep -oE '\]\([^)]+\)|href="[^"]+"' "$page" | sed -E 's/^(\]\(|href=")//; s/[)"]$//' \
      | while IFS= read -r link; do
        [[ "$link" == [a-z]##:* ]] && continue
        count+=1
        target="${page:h}/${link%%\#*}"
        [[ "$link" == \#* ]] && target="$page"
        if [[ ! -e "$target" ]]; then
          fail "${page#$GUIDES/} links to $link"
        elif [[ "$link" == *\#* ]]; then
          anchors_of "$target" | grep -qxF -- "${link#*\#}" \
            || fail "${page#$GUIDES/} links to $link, which is not a heading there"
        fi
      done
  done
  assert_greater_than $count 20 "the pages should have links"
}

run_test_functions
run_tests
