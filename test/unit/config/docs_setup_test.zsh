#!/usr/bin/env zsh
# Test: the pages in doc/setup tell the reader to run commands that exist and that do what the
# page says. The commands run in a sandbox, see test/lib/install_sandbox.zsh.
# unit/nvim/setup_pages_test.zsh checks the commands and keys of Neovim, which need its plugins.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
source "$TEST_DIR/lib/install_sandbox.zsh"

readonly PAGES="$DOTFILES_DIR/doc/setup"
readonly TAB=$'\t'

# Print one section of a page, with its subsections. Usage: section <page> <title>
section() {
  awk -v wanted="$2" '
    /^```/ { fenced = !fenced }
    !fenced && /^#+ / {
      level = index($0, " ") - 1
      if (substr($0, level + 2) == wanted) { depth = level; next }
      if (level <= depth) { depth = 0 }
    }
    depth
  ' "$PAGES/$1"
}

# Print the shell code in standard input.
shell_code() {
  awk '/^```/ { code = /^```bash$/; next } code'
}

# Write a file and the directories above it. Usage: write_file <path> <content>
write_file() {
  mkdir -p "${1:h}"
  print -r -- "$2" >"$1"
}

# Run the shell code of a page in the sandbox. The path of a program would lead out of it.
# Usage: run_code <code> <shell>...
run_code() {
  if grep -qE "(^|[[:space:]\"'])/[[:alnum:]]" <<<"$1"; then
    fail "the code names a path outside the home directory: $1"
    return 1
  fi
  in_sandbox "${@[2,-1]}" -c "$1"
  assert_equals "$RC" 0 "$OUT_END"
}

# Print each link in the sandbox's home directory that leads into the repository.
repository_links() {
  local link
  # The repository itself has links to the files that all sandboxes share.
  for link in "$SB_HOME"/{.*,.*/**/*}(DN@); do
    [[ "$link" != "$SB_REPO"/* && "$(readlink "$link")" == "$SB_REPO"/* ]] && print -r -- "$link"
  done
  return 0
}

# ---- Links ----

# Print the anchor of each heading of a page, as GitHub makes it.
anchors() {
  awk '
    /^```/ { fenced = !fenced }
    !fenced && sub(/^#+ /, "") {
      $0 = tolower($0)
      gsub(/[^[:alnum:] _-]/, "")
      gsub(/ /, "-")
      print
    }
  ' "$1"
}

test_links_resolve() {
  local page link target
  local -i count=0
  for page in "$PAGES"/*.md; do
    grep -oE '\]\([^)]+\)|href="[^"]+"' "$page" | sed -E 's/^(\]\(|href=")//; s/[)"]$//' \
      | while IFS= read -r link; do
        [[ "$link" == (http|https):* ]] && continue
        count+=1
        target="$page"
        [[ "$link" == \#* ]] || target="${page:h}/${link%%\#*}"
        if [[ ! -e "$target" ]]; then
          fail "${page:t} links to $link"
        elif [[ "$link" == *\#* ]]; then
          grep -qxF -- "${link#*\#}" <(anchors "$target") || fail "${page:t} links to $link"
        fi
      done
  done
  assert_greater_than $count 5 "the pages should have links"
}

test_the_first_page_links_the_others() {
  local page
  for page in "$PAGES"/*.md; do
    [[ "${page:t}" == README.md ]] && continue
    grep -qF "](${page:t}" "$PAGES/README.md" || fail "README.md does not link ${page:t}"
  done
}

# ---- Setup scripts ----

# With --help after them, known options only print the help.
test_setup_scripts_accept_the_options() {
  local page line script shell
  local -i count=0
  new_sandbox
  for page in "$PAGES"/*.md; do
    grep -oE '\b(bootstrap|install|symlinks|uninstall|update)\.sh( --[a-z-]+)*' "$page" | sort -u \
      | while IFS= read -r line; do
        count+=1
        script="src/setup/${line%% *}"
        assert_file_executable "$DOTFILES_DIR/$script" "${page:t}"
        shell=(zsh -f)
        [[ "$line" == bootstrap.sh* ]] && shell=(sh)
        in_sandbox "${shell[@]}" "$SB_REPO/$script" ${=line#${script:t}} --help
        assert_equals "$RC" 0 "${page:t}: $line: $OUT_END"
        assert_match "$OUT" "(USAGE|Usage):" "${page:t}: $line should have printed the help"
      done
  done
  assert_greater_than $count 10 "the pages should name the setup scripts"
}

# Print the names in the first column of the table whose first title is the given one.
# Usage: first_column <page> <title>
first_column() {
  awk -v title="$2" -F ' *[|] *' '
    !/^[|]/ { row = 0; next }
    ++row == 1 { wanted = ($2 == title) }
    row > 2 && wanted { gsub(/`/, "", $2); print $2 }
  ' "$PAGES/$1"
}

test_linux_package_managers_are_those_that_install_supports() {
  local manager
  local -a supported=()
  new_sandbox
  for manager in apt dnf yum zypper pacman apk emerge xbps-install flatpak snap; do
    run_install_code $manager core 'print -r -- "MANAGER $PKG_MANAGER"'
    supported+=(${(f)"$(print -r -- "$OUT" | sed -n 's/^MANAGER //p')"})
    rm "$SANDBOX/bin/${manager/#%apt/apt-get}"
  done
  assert_greater_than $#supported 0 "install.sh should find some package managers"
  assert_equals "$(first_column linux.md "Package manager" | sort)" "${(F)${(@o)supported}}"
}

# A new Linux system has neither zsh nor jq.
test_linux_quick_install_starts_without_zsh() {
  local code
  code="$(section linux.md Installation | awk '/^```/ { if (++fence > 2) exit } 1' | shell_code)"
  assert_contains "$code" "git clone" "the block should be found" || return
  new_sandbox zsh jq
  fake id 'echo 1000'
  fake apt-get
  # "Installing" the packages is what makes zsh available.
  fake zsh
  mv "$SANDBOX/bin/zsh" "$SANDBOX/zsh"
  fake sudo "case \"\$*\" in *zsh*) mv '$SANDBOX/zsh' '$SANDBOX/bin/zsh' ;; esac"
  run_code "$code" sh || return
  assert_equals "$(calls | tail -1)" "zsh $SB_REPO/src/setup/install.sh"
}

test_linux_packages_to_install_by_hand_are_those_of_bootstrap() {
  local manager documented installed
  for manager in apt-get dnf pacman; do
    new_sandbox zsh jq
    rm "$SANDBOX/bin/git" "$SANDBOX/bin/curl"
    fake id 'echo 1000'
    fake $manager
    in_sandbox sh "$SB_REPO/src/setup/bootstrap.sh"
    # Without the options, which differ: bootstrap.sh asks no questions.
    installed="$(calls | sed -n "/ zsh/s/^sudo $manager //p" | sed -E 's/(^| )-[^ ]+//g')"
    documented="$(shell_code <"$PAGES/linux.md" | sed -n "/ zsh/s/^sudo $manager //p" \
      | sed -E 's/(^| )-[^ ]+//g')"
    assert_not_empty "$installed" "$manager"
    assert_equals "$documented" "$installed" "$manager"
  done
}

# ---- Going back ----

test_rollback_puts_the_old_files_back() {
  local code file
  local -a originals=(.zshrc .gitconfig .config/kitty/kitty.conf)
  code="$(section migration.md "Rollback Plan" | shell_code)"
  assert_not_empty "$code" "the commands should be found" || return
  new_sandbox
  for file in $originals .config/other/settings; do
    write_file "$SB_HOME/$file" "my own ${file:t}"
  done
  in_sandbox zsh -f "$SB_REPO/src/setup/symlinks.sh"
  assert_equals "$RC" 0 "$OUT_END"
  assert_symlink_exists "$SB_HOME/.zshrc"

  run_code "$code" zsh -f || return
  for file in $originals .config/other/settings; do
    [[ -L "$SB_HOME/$file" || -L "$SB_HOME/${file:h}" ]] && fail "$file is still a link"
    assert_equals "$(cat "$SB_HOME/$file" 2>&1)" "my own ${file:t}" "$file"
  done
  assert_empty "$(repository_links)" "links left behind"
}

test_linux_uninstall_leaves_no_links_and_keeps_the_private_clone() {
  local code
  code="$(section linux.md Uninstallation | shell_code)"
  assert_not_empty "$code" "the commands should be found" || return
  new_sandbox
  fake uname 'echo Linux'
  write_file "$SB_REPO/.dotfiles.private/work" "not pushed"
  write_file "$SB_HOME/.config/other/settings" "my own"
  in_sandbox zsh -f "$SB_REPO/src/setup/symlinks.sh"
  assert_equals "$RC" 0 "$OUT_END"
  assert_symlink_exists "$SB_HOME/.config/i3/config"

  run_code "$code" zsh -f || return
  assert_empty "$(repository_links)" "links left behind"
  assert_file_exists "$SB_REPO/.dotfiles.private/work"
  assert_file_exists "$SB_HOME/.config/other/settings"
}

# ---- Neovim ----

# Each command on the pages that deletes files runs here, so that none of them can take what
# Neovim cannot download again.
test_deleting_commands_keep_notes_sessions_and_undo_history() {
  local line word
  local -a lines words
  local data file
  lines=(${(f)"$(cat "$PAGES"/*.md | shell_code | sed -E 's/ +#.*$//' \
    | grep -E '(^|&& *|; *)(rm|nvim-clean)( |$)')"})
  assert_greater_than $#lines 0 "the pages should delete something" || return

  new_sandbox
  data="$SB_HOME/.local/share/nvim"
  for file in undo/file scratch/note sessions/project lazy/plugin/init.lua; do
    write_file "$data/$file" "$file"
  done
  write_file "$SB_HOME/.cache/nvim/luac" "cache"

  for line in $lines; do
    # Only the sandbox may change, so a command has to name files below the home directory.
    words=(${(z)line})
    for word in ${words[2,-1]}; do
      [[ "$words[1]" == (rm|nvim-clean) && "$word" == (-*|\~/*) && "$word" != *..* ]] && continue
      fail "not a command that this test can run: $line"
      return
    done
    in_sandbox zsh -f -c 'source "$1"; eval "$2"' delete "$SB_REPO/src/zsh/aliases.zsh" "$line"
    assert_not_contains "$OUT" "command not found" "$line"
  done

  for file in undo/file scratch/note sessions/project; do
    assert_equals "$(cat "$data/$file" 2>&1)" "$file" "nothing can bring back ~/.local/share/nvim/"
  done
  [[ ! -e "$data/lazy" ]] || fail "the plugins should be deleted, to get them again"
  [[ ! -e "$SB_HOME/.cache/nvim" ]] || fail "the cache should be deleted"
}

# Each plugin that the page about other editors names is one that this repository installs. The
# first column of its tables has the names of the others.
test_plugins_are_installed() {
  local plugin name='[[:alnum:]-]+[.](nvim|cmp|vim)|vim-[[:alnum:]-]+'
  # Without the paths, which have the same endings.
  local -a named=(${(uf)"$(sed -E 's/^[|][^|]*[|]//' "$PAGES/migration.md" \
    | tr -s ' |,()`:' '\n' | sed 's/[.]$//' | grep -xE "$name")"})
  assert_greater_than $#named 5 "the page should name plugins"
  for plugin in $named; do
    jq -e --arg name "$plugin" 'has($name)' "$DOTFILES_DIR/src/neovim/lazy-lock.json" >/dev/null \
      || fail "$plugin is not in lazy-lock.json"
  done
}

# ---- Commands of the shell ----

# Print the names of the packages that install.sh installs.
package_names() {
  jq -r '.. | strings' "$DOTFILES_DIR/config/packages.json"
}

test_migration_commands_are_there() {
  local line name
  local -a names=() packages=(${(f)"$(package_names)"})
  shell_code <"$PAGES/migration.md" | grep -vE '^ *(#|$)' | while IFS= read -r line; do
    names+=("${line%%[[:space:]]*}")
  done
  assert_greater_than $#names 2 "the page should show commands"
  new_sandbox
  for name in ${(u)names}; do
    [[ "$name" == \~/.dotfiles/* && -x "$DOTFILES_DIR/${name#\~/.dotfiles/}" ]] && continue
    (( ${packages[(Ie)$name]} )) && continue
    in_sandbox zsh -f -c 'source "$1/src/zsh/aliases.zsh"; path+=("$1/src/scripts"); whence "$2"' \
      whence "$SB_REPO" "$name"
    assert_equals "$RC" 0 "nothing here installs or defines $name"
  done
}

# What a page installs with Homebrew is on the lists of install.sh, so that the configs use it.
test_homebrew_packages_are_those_of_install() {
  local name
  local -a installed=(${(f)"$(jq -r '.brew[][]' "$DOTFILES_DIR/config/packages.json")"})
  local -a names=(${(uf)"$(
    cat "$PAGES"/*.md | shell_code | sed -E 's/ +#.*$//' \
      | sed -nE 's/^.*brew (re)?install( --cask)? +([^<].*)$/\3/p' | tr ' ' '\n'
    grep -ohE '\bfont-[a-z0-9-]+' "$PAGES"/*.md
  )"})
  assert_greater_than $#names 1 "the pages should install something" || return
  for name in $names; do
    (( ${installed[(Ie)$name]} )) || fail "install.sh does not install $name"
  done
}

# ---- System settings ----

# Commands are for the settings that install.sh leaves alone.
test_settings_to_change_by_hand_are_not_those_of_install() {
  local code domain key
  code="$(section macos.md "System Settings" | shell_code)"
  assert_contains "$code" "defaults write" "the commands should be found" || return
  new_sandbox
  fake defaults
  run_code "$code" zsh -f -e || return
  calls | sed -n 's/^defaults write //p' | sed 's/^-g /NSGlobalDomain /' \
    | while read -r domain key _; do
      jq -e --arg domain "$domain" --arg key "$key" '.[$domain] | has($key) | not' \
        "$DOTFILES_DIR/config/macos-defaults.json" >/dev/null \
        || fail "install.sh sets $key"
    done
}

# ---- Fixes ----

# 256 is what macOS gives to a program that asks for nothing else.
test_open_files_fix_raises_the_limit() {
  local code
  code="$(section macos.md Troubleshooting | shell_code | grep ulimit)"
  assert_not_empty "$code" "the commands should be found" || return
  new_sandbox
  in_sandbox zsh -f -c "ulimit -S -n 256; $code"$'\nprint -r -- "LIMIT $(ulimit -n)"'
  assert_equals "$RC" 0 "$OUT_END"
  assert_greater_than "$(print -r -- "$OUT" | sed -n 's/^LIMIT //p')" 1024
}

# All of the prefix is too much: on an Intel Mac, /usr/local also has files of other programs.
test_homebrew_fixes_change_no_owners_and_add_no_taps() {
  local code
  code="$(section troubleshooting.md "Homebrew Problems" | shell_code | sed 's/<package>/fd/')"
  assert_contains "$code" brew "the commands should be found" || return
  new_sandbox
  # For "brew --prefix": a directory that has something in it
  fake brew 'echo "$HOME/.dotfiles"'
  fake arch
  fake whoami 'echo tester'
  run_code "$code" zsh -f -e || return
  assert_empty "$(calls | grep -E 'chown|brew tap')"
}

test_dns_fix_goes_back_to_the_servers_of_the_network() {
  local code
  local -a changes
  code="$(section troubleshooting.md "Network-Related Issues" | shell_code)"
  assert_contains "$code" networksetup "the commands should be found" || return
  new_sandbox
  local name
  for name in wifi-debug scutil brew pip; do fake $name; done
  run_code "$code" zsh -f -e || return
  changes=(${(f)"$(calls | grep -E '^sudo networksetup -setdnsservers ')"})
  assert_equals "${changes[-1]}" "sudo networksetup -setdnsservers Wi-Fi empty"
}

test_shell_profile_lists_functions() {
  local code
  code="$(section troubleshooting.md "Slow Shell Startup" | shell_code | grep zprof)"
  assert_not_empty "$code" "the command should be found" || return
  new_sandbox
  in_sandbox zsh -f "$SB_REPO/src/setup/symlinks.sh"
  assert_equals "$RC" 0 "$OUT_END"
  in_sandbox env DOTFILES_SKIP_ZINIT_INSTALL=1 zsh -f -c "$code"
  assert_match "$OUT" "calls +time +self" "$OUT_END"
  assert_match "$OUT" "compinit" "the functions of zshrc should be in the list"
}

# A directory that is not a clone, such as the content of a ZIP file, gets replaced by one.
test_complete_reset_makes_a_clone_and_keeps_your_files() {
  local code file private
  code="$(section troubleshooting.md "Complete Reset" | shell_code)"
  assert_contains "$code" "git clone" "the commands should be found" || return
  for private in with without; do
    new_sandbox
    cp -R "$SB_REPO" "$SANDBOX/upstream"
    write_file "$SANDBOX/upstream/.git/HEAD" "from the clone"
    rm "$SANDBOX/upstream/src/setup/install.sh"
    write_file "$SANDBOX/upstream/src/setup/install.sh" \
      $'#!/usr/bin/env zsh\nprint -r -- "${0:A}" >"$HOME/installed"'
    chmod +x "$SANDBOX/upstream/src/setup/install.sh"
    fake git "[ \"\$1\" != clone ] || cp -R '$SANDBOX/upstream' \"\$3\""
    write_file "$SB_REPO/src/my-change" "not pushed"
    [[ $private == with ]] && write_file "$SB_REPO/.dotfiles.private/work" "private"

    run_code "$code" zsh -f || return
    assert_file_exists "$SB_REPO/.git/HEAD"
    assert_equals "$(cat "$SB_HOME/installed" 2>&1)" "${SB_REPO:A}/src/setup/install.sh"
    file=("$SB_HOME"/.dotfiles*/src/my-change(N))
    assert_equals "$(cat $file </dev/null 2>&1)" "not pushed" "the old copy"
    if [[ $private == with ]]; then
      assert_equals "$(cat "$SB_REPO/.dotfiles.private/work" 2>&1)" "private" "the private clone"
    fi
  done
}

# Fail when one of the recorded calls ends tmux sessions.
assert_sessions_survive() {
  assert_empty "$(calls | grep -E '^tmux .*kill|^(kill|pkill|killall) ')" "$1 ends tmux sessions"
}

test_tmux_fixes_keep_the_sessions() {
  local code
  code="$(section troubleshooting.md "tmux Problems" | shell_code)"
  assert_contains "$code" tmux "the commands should be found" || return
  new_sandbox
  fake tmux
  run_code "$code" zsh -f -e
  assert_sessions_survive "the page"
}

# Damage the file of one application and run the commands of the page.
test_theme_fixes_repair_every_application() {
  local code file
  local -a files=(alacritty/theme.toml tmux/theme.conf theme/current-theme.sh)
  code="$(section troubleshooting.md "Theme Switching Problems" | shell_code)"
  assert_contains "$code" theme "the commands should be found" || return
  new_sandbox
  fake tmux
  fake pgrep 'exit 1'
  ln -s "$SB_REPO/src/scripts/theme" "$SANDBOX/bin/theme"
  # Without THEME_TTY, a switch changes the colors of the terminal that runs this test.
  in_sandbox env THEME_TTY=/dev/null theme storm
  assert_equals "$RC" 0 "$OUT_END"
  for file in $files; do
    assert_file_exists "$SB_HOME/.config/$file" || return
    print "damaged" >"$SB_HOME/.config/$file"
  done
  : >"$SB_CALLS"

  run_code "export THEME_TTY=/dev/null; $code" zsh -f -e
  for file in $files; do
    assert_not_contains "$(<"$SB_HOME/.config/$file")" damaged "$file"
  done
  assert_contains "$(calls)" "tmux source-file $SB_HOME/.config/tmux/theme.conf"
  assert_sessions_survive "the page"
}

test_partial_reset_repairs_the_links() {
  local code
  code="$(section troubleshooting.md "Partial Reset" | shell_code)"
  assert_not_empty "$code" "the commands should be found" || return
  new_sandbox
  fake tmux
  in_sandbox zsh -f "$SB_REPO/src/setup/symlinks.sh"
  assert_equals "$RC" 0 "$OUT_END"
  rm "$SB_HOME/.zshrc" "$SB_HOME/.tmux.conf" "$SB_HOME/.config/nvim"
  write_file "$SB_HOME/.zshrc" "my own zshrc"

  # eval: the aliases exist only when the code is read after them.
  in_sandbox zsh -f -c 'source "$1"; set -e; eval "$2"' reset "$SB_REPO/src/zsh/aliases.zsh" "$code"
  assert_equals "$RC" 0 "$OUT_END"
  assert_symlink_exists "$SB_HOME/.zshrc"
  assert_symlink_exists "$SB_HOME/.tmux.conf"
  assert_symlink_exists "$SB_HOME/.config/nvim"
  assert_equals "$(cat "$SB_HOME"/.dotfiles.backups/*/.zshrc(N) </dev/null)" "my own zshrc"
}

# ---- Local settings ----

test_local_files_are_read() {
  local file
  local -a files=(${(f)"$(section README.md Customization | grep -oE '^- `~/[^`]+`' | tr -d '`')"})
  assert_greater_than $#files 1 "the page should name files" || return
  new_sandbox
  in_sandbox zsh -f "$SB_REPO/src/setup/symlinks.sh"
  assert_equals "$RC" 0 "$OUT_END"
  for file in ${files#- \~/}; do
    case "$file" in
      *git*)
        write_file "$SB_HOME/$file" $'[user]\n  name = from the local file'
        assert_equals "$(env -i HOME="$SB_HOME" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 \
          git config --get user.name)" "from the local file" "$file"
        ;;
      *zsh*)
        write_file "$SB_HOME/$file" 'print -r -- "from the local file"'
        in_sandbox env DOTFILES_SKIP_ZINIT_INSTALL=1 zsh -f -c 'source ~/.zshenv; source ~/.zshrc'
        assert_contains "$OUT" "from the local file" "$file"
        ;;
      *) fail "this test does not know what reads $file" ;;
    esac
  done
}

# ---- Theme ----

test_theme_arguments_exist() {
  local help page line argument
  local -a words
  local -i count=0
  help="$(
    sandbox_theme
    zsh -f "$DOTFILES_DIR/src/theme/switch-theme.sh" --help
  )"
  for page in README.md linux.md; do
    # In a sentence, only the command with an argument says enough on its own.
    { shell_code <"$PAGES/$page"; grep -oE '`theme [^`]+`' "$PAGES/$page" | tr -d '`' } \
      | grep -E '^theme( |$)' | while IFS= read -r line; do
        count+=1
        words=(${=line%%\#*})
        argument="${words[2]:-}"
        if [[ -n "$argument" ]]; then
          [[ "$help" == *[[:space:]]"$argument"[[:space:],]* ]] \
            || fail "$page: unknown argument: $line"
        else
          # On a terminal, the bare command opens the picker and does not follow the system.
          [[ "$line" == *[Pp]ick* ]] || fail "$page: theme alone opens a picker: $line"
        fi
      done
  done
  assert_greater_than $count 3 "the pages should show the theme command"
}

run_test_functions
run_tests
