#!/usr/bin/env zsh
# Test: the key tables in doc/usage/keybindings list the keys that exist, with what they do.
#
# neovim.md has to say the same as src/neovim/keymaps/KEYMAPS.md, which nvim/keymaps_doc_test.zsh
# compares with the live mappings. The tables of shell.md and tmux.md name the widget or the
# command of each key in their last column. A real shell and a real tmux server are asked for it,
# and for the keys that this repository binds itself: none may be missing from the page.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"
source "$TEST_DIR/lib/tmux_sandbox.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

readonly PAGES="$DOTFILES_DIR/doc/usage/keybindings"
readonly KEYMAPS="$DOTFILES_DIR/src/neovim/keymaps/KEYMAPS.md"
readonly ZINIT_PLUGINS="${XDG_DATA_HOME:-$HOME/.local/share}/zinit/plugins"
readonly TAB=$'\t'

# Print "section<TAB>key<TAB>action<TAB>command" for each row of the key tables of a page. The
# section is "Heading > Subheading". Usage: key_rows <page>
key_rows() {
  awk -v OFS='\t' '
    /^```/ { code = !code }
    /^## / && !code { section = heading = substr($0, 4) }
    /^### / && !code { section = heading " > " substr($0, 5) }
    /^\| `/ {
      gsub(/\\\|/, "\001")
      split($0, cell, /[ ]*\|[ ]*/)
      for (i = 2; i <= 4; i++) gsub("\001", "|", cell[i])
      # A key that is a backtick itself is written `` ` ``.
      if (!gsub(/^`` | ``$/, "", cell[2])) gsub(/^`|`$/, "", cell[2])
      gsub(/`/, "", cell[4])
      print section, cell[2], cell[3], cell[4]
    }
  ' "$PAGES/$1"
}

# ---- Neovim ----

# Print each row of the key tables of a page as "keys: action", with every leader key written
# out. In a section titled "Name (`<leader>x`)", KEYMAPS.md leaves <leader> out of the keys.
# Usage: neovim_keys <file>
neovim_keys() {
  awk '
    /^#/ {
      prefix = ""
      if (match($0, /\(`<leader>[a-z]+`/)) prefix = substr($0, RSTART + 10, RLENGTH - 11)
      # The first table lists prefixes and not keys.
      prefixes = /Prefixes$/
      # Keys of the completion menu, which KEYMAPS.md does not have
      skipped = /^### Completion/
    }
    !/^\| `/ || skipped { next }
    {
      gsub(/\\\|/, "\001")
      split($0, cell, /[ ]*\|[ ]*/)
      keys = cell[2]
      if (prefixes) sub(/`<leader>/, "`", keys)
      if (prefixes) sub(/`/, "`prefix ", keys)
      if (prefix != "" && index(keys, "`" prefix) == 1) sub(/`/, "`<leader>", keys)
      line = keys ": " cell[3]
      gsub("\001", "|", line)
      print line
    }
  ' "$1" | LC_ALL=C sort -u
}

test_neovim_keys_are_the_ones_of_the_configuration() {
  local -a listed=("${(@f)$(neovim_keys "$PAGES/neovim.md")}")
  assert_greater_than ${#listed} 200 "the keys should be found"
  assert_contains "${(F)listed}" '`<leader>w|`: Split vertical'
  # comm marks what only KEYMAPS.md has with a tab.
  assert_empty "$(LC_ALL=C comm -3 <(print -rl -- $listed) <(neovim_keys "$KEYMAPS"))" \
    "neovim.md and KEYMAPS.md differ here"
}

test_overview_names_keys_of_the_neovim_page() {
  local keys="$(neovim_keys "$PAGES/neovim.md")" key
  local -a named=(${(uf)"$(grep -oE '<leader>[^ `]+' "$PAGES/README.md")"})
  assert_greater_than ${#named} 10 "the keys should be found"
  for key in $named; do
    # <leader>w alone is a prefix.
    [[ "$keys" == *\`"$key"\`* || "$keys" == *"\`prefix ${key#<leader>}\`"* ]] \
      || fail "README.md names $key, which neovim.md does not have"
  done
}

# What the page has to say about a key that runs one of these commands of blink.cmp or LuaSnip.
# The commands that are missing here go together with one of them.
typeset -A COMPLETION=(
  accept "Accept"
  select_and_accept "Accept"
  select_next "Next entry"
  select_prev "Previous entry"
  hide "Close the menu"
  show "Open the menu"
  show_documentation "documentation"
  scroll_documentation_up "documentation up"
  scroll_documentation_down "documentation down"
  hide_signature "signature"
  snippet_forward "next snippet field"
  snippet_backward "previous snippet field"
  "Expand snippet or jump forward" "next snippet field"
  "Jump backward in snippet" "previous snippet field"
  "Next choice in snippet" "Next choice"
)

test_completion_keys_are_the_ones_of_the_configuration() {
  nvim_embed_setup blink.cmp LuaSnip || return

  # Print "key<TAB>command" for the menu, and for the snippet keys that always work.
  local mapped
  mapped="$(nvim_embed_run <<'LUA'
local lazy, config = vim.env.NVIM_TEST_DATA .. "/lazy/", vim.fn.stdpath("config")
vim.opt.rtp:prepend({ lazy .. "blink.cmp", lazy .. "LuaSnip" })
package.path = package.path .. ";" .. config .. "/?.lua;" .. config .. "/?/init.lua"
local spec = require("plugins.completion").keymap
for key, commands in pairs(require("blink.cmp.keymap").get_mappings(spec, "default")) do
  for _, command in ipairs(commands) do
    if command ~= "fallback" then
      print(key:lower() .. "\t" .. (type(command) == "string" and command or "function"))
    end
  end
end
require("plugins.snippets").setup()
for _, map in ipairs(vim.api.nvim_get_keymap("i")) do
  if (map.desc or ""):find("snippet", 1, true) then
    print(map.lhs:lower() .. "\t" .. map.desc)
  end
end
LUA
)"
  assert_contains "$mapped" "<c-n>${TAB}select_next" "the mappings should be found" || return

  local section keys text key command
  local -A documented=()
  key_rows neovim.md | while IFS=$TAB read -r section keys text command; do
    [[ "$section" == *"> Completion"* ]] || continue
    for key in ${(s:` / `:)keys}; do
      key="<${${${(L)key}/#ctrl+/c-}/enter/cr}>"
      documented[$key]="$text"
      [[ "$mapped" == *"$key$TAB"* ]] || fail "neovim.md lists $key, which does nothing special"
    done
  done
  print -r -- "$mapped" | grep '^<' | while IFS=$TAB read -r key command; do
    if (( ! ${+documented[$key]} )); then
      fail "neovim.md lacks $key ($command)"
    elif [[ -n "${COMPLETION[$command]:-}" ]]; then
      assert_contains "${(L)documented[$key]}" "${(L)COMPLETION[$command]}" "$key runs $command"
    fi
  done
}

# ---- Shell ----

# The sequences that terminals send for a key, in the notation of bindkey. Everything else is
# spelled C-x for Ctrl and M-x for Option.
typeset -A SEQUENCES=(
  Esc "^["
  Tab "^I"
  Enter "^M ^J"
  Backspace "^? ^H"
  M-Backspace "^[^?"
  Delete "^[[3~"
  Home "^[[H ^[OH ^[[1~"
  End "^[[F ^[OF ^[[4~"
  Up "^[[A ^[OA"
  Down "^[[B ^[OB"
  Left "^[[D ^[OD"
  Right "^[[C ^[OC"
  M-Left "^[[1;3D"
  M-Right "^[[1;3C"
  C-Left "^[[1;5D"
  C-Right "^[[1;5C"
)

# Set reply to the sequences of a key on the page. Usage: sequences_of <key>
sequences_of() {
  local part sequence=""
  reply=(${=SEQUENCES[$1]:-})
  (( $#reply )) && return
  # Keys that follow each other, such as C-x C-e
  for part in ${=1}; do
    case "$part" in
      C-?) sequence+="^${(U)part#C-}" ;;
      M-?) sequence+="^[${part#M-}" ;;
      "^") sequence+="\^" ;;
      *) sequence+="$part" ;;
    esac
  done
  reply=("$sequence")
}

# Print the keymaps of zsh that a section of shell.md is about.
keymaps_of() {
  case "$1" in
    *"> Text Objects") print viopp ;;
    "Normal Mode"*) print vicmd ;;
    "Insert Mode"*) print viins ;;
    "Either Mode"*) print viins vicmd ;;
  esac
}

# Fill BOUND with "keymap sequence" -> widget for all keys, and OWN with the ones that differ
# from plain zsh. The two shells are the configured one and one with only "bindkey -v". Both leave
# out /etc/zshrc, which binds more keys on some systems. The configured one gets a terminal: zshrc
# loads the keys of fzf only where there is a line editor.
#
# HAS_FZF says whether that shell can have the keys of fzf, not whether it has them. If they are
# missing although fzf is there, the rows of the page must fail and not be left out.
typeset -A BOUND OWN
typeset -i HAS_FZF=0
load_shell_keys() {
  local keymap sequence widget which binding
  local -A plain=()
  local list='
    for map in viins vicmd viopp; do
      for line in "${(@f)$(bindkey -M $map)}"; do
        print -r -- "KEY $1 $map ${(Q)line% *} ${line##* }"
      done
    done'
  new_sandbox docs_keybindings
  {
    sandbox_zsh -f -c "bindkey -v; $list" zsh plain
    sandbox_terminal_zsh -d -ic "$list" zsh ours
  } | grep -ao 'KEY .*' >"$SANDBOX/bindings"
  while read -r which keymap sequence widget; do
    binding="$keymap $sequence"
    if [[ "$which" == plain ]]; then
      plain[$binding]="$widget"
      continue
    fi
    BOUND[$binding]="$widget"
    # Plain characters need no words.
    [[ "$widget" == (self-insert|"${plain[$binding]:-}") ]] || OWN[$binding]="$widget"
  done < <(sed -n 's/^KEY //p' "$SANDBOX/bindings")
  sandbox_env fzf --zsh >/dev/null 2>&1 && HAS_FZF=1
  (( $#BOUND > 100 )) || fail "the keys of the shell could not be read: $(sandbox_errors)"
}
load_shell_keys

test_shell_keys_run_what_the_page_says() {
  local section key text widget keymap sequence binding
  local -a reply
  local -i checked=0
  (( HAS_FZF )) || skip "rows of fzf keys: fzf is not installed, or has no --zsh option"
  key_rows shell.md | while IFS=$TAB read -r section key text widget; do
    for keymap in $(keymaps_of "$section"); do
      [[ "$widget" == fzf-* ]] && (( ! HAS_FZF )) && continue
      sequences_of "$key"
      for sequence in $reply; do
        checked+=1
        binding="$keymap $sequence"
        assert_equals "${BOUND[$binding]:-nothing}" "$widget" "$section, $key ($text)"
      done
    done
  done
  assert_greater_than $checked 80 "the keys should be found"
}

test_own_shell_keys_are_on_the_page() {
  local section key rest keymap sequence binding
  local -a reply
  local -A documented=()
  key_rows shell.md | while IFS=$TAB read -r section key rest; do
    for keymap in $(keymaps_of "$section"); do
      sequences_of "$key"
      for sequence in $reply; do
        binding="$keymap $sequence"
        documented[$binding]=1
      done
    done
  done
  assert_greater_than $#OWN 30 "the bindings of zshrc should be found"
  for binding in "${(@ko)OWN}"; do
    (( ${+documented[$binding]} )) || fail "shell.md lacks $binding ($OWN[$binding])"
  done
}

test_suggestion_keys_accept_a_suggestion() {
  local plugin="$ZINIT_PLUGINS/zsh-users---zsh-autosuggestions/zsh-autosuggestions.zsh"
  if [[ ! -f "$plugin" ]]; then
    skip "zsh-autosuggestions is not installed"
    return
  fi
  local accepting section key text widget list binding
  local -a reply
  local -i checked=0
  accepting="$(sandbox_zsh -f -c 'source "$1"
    print -r -- "all: $ZSH_AUTOSUGGEST_ACCEPT_WIDGETS :"
    print -r -- "part: $ZSH_AUTOSUGGEST_PARTIAL_ACCEPT_WIDGETS :"' zsh "$plugin")"
  key_rows shell.md | while IFS=$TAB read -r section key text widget; do
    [[ "$section" == *"> zsh-autosuggestions" ]] || continue
    checked+=1
    sequences_of "$key"
    binding="viins $reply[1]"
    assert_equals "${BOUND[$binding]:-nothing}" "$widget" "$key"
    list=all:
    [[ "$text" == *word* ]] && list=part:
    assert_contains "$(grep "^$list" <<<"$accepting")" " $widget " "$key ($text)"
  done
  assert_greater_than $checked 2 "the keys should be found"
}

# ---- tmux ----

# Print "table<TAB>key<TAB>command" for all keys of the server.
tmux_keys() {
  sandbox_tmux list-keys | awk -v OFS='\t' '
    {
      for (i = 1; $i != "-T"; i++) if (i > NF) next
      table = $(i + 1)
      key = $(i + 2)
      sub(/^\\/, "", key)
      command = $0
      sub(/^bind-key +(-r +)?-T +[^ ]+ +[^ ]+ +/, "", command)
      print table, key, command
    }
  '
}

test_tmux_keys_run_what_the_page_says() {
  if ! command -v tmux >/dev/null 2>&1; then
    skip "tmux is not installed"
    return
  fi
  local plain ours output
  new_tmux_sandbox
  HOME="$TMUX_SANDBOX" XDG_CONFIG_HOME="$TMUX_SANDBOX" sandbox_tmux -f /dev/null \
    new-session -d "exec sleep 60"
  plain="$(tmux_keys)"
  output="$(sandbox_tmux source-file "$DOTFILES_DIR/src/tmux.conf" 2>&1)" \
    || fail "tmux.conf did not load: $output"
  ours="$(tmux_keys)"
  stop_tmux_sandbox

  local section keys text key table command binding
  local -a names
  local -A bound=() own=() documented=()
  while IFS=$TAB read -r table key command; do
    binding="$table $key"
    bound[$binding]="$command"
  done <<<"$ours"
  LC_ALL=C comm -13 <(LC_ALL=C sort <<<"$plain") <(LC_ALL=C sort <<<"$ours") \
    | while IFS=$TAB read -r table key command; do
      binding="$table $key"
      own[$binding]="$command"
    done
  assert_greater_than $#own 10 "the bindings of tmux.conf should be found"

  key_rows tmux.md | while IFS=$TAB read -r section keys text command; do
    table=root
    [[ "$section" == "Copy Mode"* ]] && table=copy-mode-vi
    [[ "$keys" == "C-a "* ]] && table=prefix
    keys="${${${${keys#C-a }/PgUp/PPage}/PgDn/NPage}/%Esc/Escape}"
    # 1-9 stands for nine keys.
    names=(${=keys})
    [[ "$keys" == <->-<-> ]] && names=({${keys%-*}..${keys#*-}})
    for key in $names; do
      binding="$table $key"
      documented[$binding]=1
      # The command can be a part of the binding, which may ask before it does something.
      [[ " ${bound[$binding]:-nothing} " == *[\ \"\{]"$command"[\ \"\}]* ]] \
        || fail "$binding ($text) is '${bound[$binding]:-nothing}', not '$command'"
    done
  done
  assert_greater_than $#documented 60 "the keys should be found"

  for binding in "${(@ko)own}"; do
    (( ${+documented[$binding]} )) || fail "tmux.md lacks $binding ($own[$binding])"
  done

  grep -oE 'Ctrl-a [^ `]+' "$PAGES/README.md" | while read -r table keys; do
    for key in ${(s:/:)keys}; do
      binding="prefix $key"
      (( ${+documented[$binding]} )) || fail "README.md names Ctrl-a $key, which tmux.md lacks"
    done
  done
}

trap stop_tmux_sandbox EXIT
run_test_functions
run_tests
