#!/usr/bin/env zsh
# Unit tests for src/setup/update.sh.
#
# Every case runs a copy of the script in a private HOME. PATH holds only fake
# package managers, which record their arguments, and links to the few base tools
# the script needs. No real package manager, sudo or git can be reached.

export TEST_DIR="${TEST_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"
source "$TEST_DIR/lib/test_helpers.zsh"

command_exists jq || { echo "jq is not installed"; exit 77; }

typeset -ra ONLY_LANGUAGES=(--skip-system --skip-packages --skip-tools)
typeset -ra ONLY_PACKAGES=(--skip-system --skip-languages --skip-tools)
typeset -ra ONLY_SYSTEM=(--skip-packages --skip-languages --skip-tools)
typeset -ra ONLY_TOOLS=(--skip-system --skip-packages --skip-languages)
typeset -ra SKIP_ALL=(--skip-system --skip-packages --skip-languages --skip-tools)

# Give the case an empty HOME, a fresh copy of the script and no package managers.
# Usage: new_sandbox [darwin|linux]
new_sandbox() {
  local os="${1:-darwin}"
  SANDBOX="$(mktemp -d "$TEST_TMP_DIR/update.XXXXXX")" || return 1
  mkdir -p "$SANDBOX"/{home,stubs,core,repo/src/setup,repo/config}
  cp "$DOTFILES_DIR/src/setup/update.sh" "$SANDBOX/repo/src/setup/"
  cp -R "$DOTFILES_DIR/src/lib" "$SANDBOX/repo/src/lib"
  echo '{"npm": ["neovim", "@fsouza/prettierd"]}' >"$SANDBOX/repo/config/packages.json"
  : >"$SANDBOX/calls"

  local tool
  for tool in zsh sh cat head tail sort grep sed awk find xargs rm mkdir mv dirname basename \
    date tr id jq; do
    ln -s "$(whence -p "$tool")" "$SANDBOX/core/$tool"
  done
  # The library reads the platform from OSTYPE, which zsh sets itself.
  echo "OSTYPE=$os" >>"$SANDBOX/repo/src/lib/utils.zsh"
  stub uname "echo ${(C)os}"
  stub df
  stub du
}

# Usage: stub <command> [shell code to run after the call is recorded]
stub() {
  stand_in "$SANDBOX/stubs/$1" <<<"echo \"$1 \$*\" >>'$SANDBOX/calls'
${2:-}"
}

# `fnm exec` starts `which` as a program to find out where npm comes from.
stub_which() { stub which "echo '$SANDBOX/stubs/'\"\$1\""; }

# Run the script. Sets OUTPUT (stdout and stderr), RC and CALLS.
run_update() {
  OUTPUT="$(env -i HOME="$SANDBOX/home" TERM=dumb DOTFILES="$SANDBOX/repo" \
    PATH="$SANDBOX/stubs:$SANDBOX/core" \
    zsh -f "$SANDBOX/repo/src/setup/update.sh" "$@" 2>&1 </dev/null)"
  RC=$?
  CALLS="$(<"$SANDBOX/calls")"
}

seed_home() {
  local state="$SANDBOX/home/.local/state/nvim"
  mkdir -p "$state/swap" "$state/logs"
  touch "$state/swap/draft.swp" "$SANDBOX/home/.zcompdump-host"
  # In reverse order of names the old log comes first, before all the recent ones.
  touch "$state"/{a,b,c,d,e}.log "$state/logs/f.log"
  touch -t 202001010000 "$state/swap/old.swp" "$state/zz_old.log" "$state/logs/old.log"
  # A log of 11 MB
  dd if=/dev/zero of="$state/huge.log" bs=1024 seek=11263 count=1 2>/dev/null
}

home_files() { (cd "$SANDBOX/home" && find . | sort) }

# A fake fnm that switches the default from version $1 to $2, and a fake npm
# whose global packages are directories below the version it runs under.
stub_node() {
  echo "$1" >"$SANDBOX/default_node"
  stub fnm "case \"\$1\" in
    default)
      [ -n \"\$2\" ] && echo '$2' >'$SANDBOX/default_node'
      cat '$SANDBOX/default_node' ;;
    exec)
      version=\"\${2#--using=}\"; shift 2
      [ \"\$version\" = default ] && read -r version <'$SANDBOX/default_node'
      NODE_VERSION=\"\$version\" exec \"\$@\" ;;
  esac"
  stub npm "echo \"  under \${NODE_VERSION:-the shell node}\" >>'$SANDBOX/calls'
  [ \"\$1\" = root ] && echo \"$SANDBOX/node/\$NODE_VERSION/lib/node_modules\"
  exit 0"
  stub_which
}

add_global() { mkdir -p "$SANDBOX/node/$1/lib/node_modules/$2"; }

# ---- Options --------------------------------------------------------------

test_help_exits_without_running_anything() {
  new_sandbox
  stub brew
  run_update --help
  assert_equals "$RC" 0
  assert_contains "$OUTPUT" "Usage: update.sh"
  assert_contains "$OUTPUT" "--docker-prune"
  assert_empty "$CALLS"
}

test_help_names_only_tools_that_an_update_runs() {
  # The command behind a name in the help, where the two differ
  local -A command_of=(Neovim nvim "Zsh plugins" "zsh -ic" dotfiles git)
  new_sandbox
  mkdir -p "$SANDBOX/repo/.git" "$SANDBOX/home/.local/share/zinit"
  run_update --help
  local -a names
  names=(${(s:, :)"$(print -r -- "$OUTPUT" | sed -nE 's/^ +(Languages|Tools): +/, /p' |
    tr -d '\n')"})
  assert_contains "${(j:, :)names}" "cargo"
  assert_contains "${(j:, :)names}" "Neovim"

  local name
  for name in "${names[@]}"; do stub "${${command_of[$name]:-$name}%% *}"; done
  stub_which
  # The script itself needs a zsh that runs.
  stub zsh "[ \"\$1\" = -ic ] || exec '$SANDBOX/core/zsh' \"\$@\""
  run_update --skip-system --skip-packages
  assert_equals "$RC" 0
  for name in "${names[@]}"; do
    assert_contains $'\n'"$CALLS" $'\n'"${command_of[$name]:-$name} " "The help names $name"
  done
}

test_unknown_option_is_an_error() {
  new_sandbox
  run_update --no-such-option
  assert_equals "$RC" 1
  assert_contains "$OUTPUT" "Unknown option: --no-such-option"
}

test_each_skip_flag_skips_only_its_own_step() {
  # One tool stands for each step.
  local -A tool_of=(--skip-system mas --skip-packages brew --skip-languages rustup
    --skip-tools nvim)
  local flag tool ran
  local -a expected
  for flag in none ${(k)tool_of}; do
    new_sandbox
    for tool in softwareupdate ${(v)tool_of}; do stub "$tool"; done
    run_update ${flag:#none}
    assert_equals "$RC" 0 "$flag"
    ran="$(awk '{print $1}' "$SANDBOX/calls" | grep -xE 'mas|brew|rustup|nvim' | sort -u)"
    expected=(${(ov)tool_of})
    expected=(${expected:#${tool_of[$flag]:-}})
    assert_equals "$ran" "${(F)expected}" "$flag"
  done
}

test_the_operating_system_is_named_once() {
  local os name
  for os name in darwin macOS linux Linux freebsd Unknown; do
    new_sandbox "$os"
    run_update "${SKIP_ALL[@]}"
    assert_equals "$RC" 0 "$os"
    assert_contains "$OUTPUT" $'\nOS: '"$name"$'\n' "$os"
    assert_equals "$(print -r -- "$OUTPUT" | grep -cxE '(OS: )?(macOS|Linux|Unknown)')" 1 \
      "$os"
  done
}

# ---- Dry run --------------------------------------------------------------

test_dry_run_changes_nothing() {
  new_sandbox
  seed_home
  local tool
  for tool in softwareupdate mas brew fnm pipx gem rustup cargo go nvim yarn pnpm pyenv \
    ollama docker sudo; do
    stub "$tool"
  done
  # npm reports outdated packages through its exit code.
  stub npm '[ "$1" = outdated ] && exit 1; exit 0'
  stub_which
  # Without a default, fnm leaves npm to the shell's own Node.
  stub fnm 'exit 1'
  local before="$(home_files)"

  run_update --dry-run --docker-prune

  assert_equals "$RC" 0
  assert_contains "$OUTPUT" "DRY RUN COMPLETE"
  assert_not_contains "$OUTPUT" "Update complete!"
  assert_equals "$(home_files)" "$before" "A dry run must leave HOME alone"
  assert_contains "$CALLS" "npm outdated -g"

  # Anything outside this list of read-only queries is a change.
  local unexpected
  unexpected="$(grep -vE -e '^(uname|df|du|which) ' \
    -e '^softwareupdate -l$' -e '^mas outdated$' -e '^brew outdated$' \
    -e '^fnm default$' -e '^npm (outdated|root) -g$' "$SANDBOX/calls")"
  assert_empty "$unexpected"
}

test_dry_run_on_linux_survives_the_update_probes() {
  local manager probe
  for manager probe in \
    dnf 'dnf check-update' pacman 'pacman -Qu' apt-get 'apt list --upgradable'; do
    new_sandbox linux
    stub sudo
    stub apt 'exit 1'
    stub "$manager" 'exit 100'
    run_update --dry-run "${ONLY_SYSTEM[@]}"
    assert_equals "$RC" 0 "$manager"
    assert_contains "$OUTPUT" "DRY RUN COMPLETE" "$manager"
    assert_contains "$CALLS" "$probe"
    assert_not_contains "$CALLS" "sudo"
  done
}

# ---- Linux packages -------------------------------------------------------

test_linux_updates_need_no_answer() {
  local manager expected
  for manager expected in \
    apt-get $'sudo apt-get update\nsudo apt-get upgrade -y\nsudo apt-get autoremove -y' \
    dnf $'sudo dnf upgrade -y\nsudo dnf autoremove -y' \
    pacman 'sudo pacman -Syu --noconfirm'; do
    new_sandbox linux
    stub sudo
    stub "$manager"
    run_update "${ONLY_SYSTEM[@]}"
    assert_equals "$RC" 0 "$manager"
    assert_equals "$(grep -E "^(sudo|$manager) " "$SANDBOX/calls")" "$expected" "$manager"
  done
}

# A container or a minimal system can be used as root, without a sudo command.
test_only_root_can_do_without_sudo() {
  local manager expected
  for manager expected in \
    apt-get $'apt-get update\napt-get upgrade -y\napt-get autoremove -y' \
    dnf $'dnf upgrade -y\ndnf autoremove -y' \
    pacman 'pacman -Syu --noconfirm'; do
    new_sandbox linux
    stub "$manager"
    stub id 'echo 0'
    run_update "${ONLY_SYSTEM[@]}"
    assert_equals "$RC" 0 "$manager"
    assert_equals "$(grep "^$manager " "$SANDBOX/calls")" "$expected" "$manager"

    : >"$SANDBOX/calls"
    stub id 'echo 1000'
    run_update "${ONLY_SYSTEM[@]}"
    assert_equals "$RC" 1 "$manager"
    assert_not_contains "$CALLS" "$manager" "$manager was started without its rights"
    assert_contains "$OUTPUT" "UPDATE COMPLETED WITH WARNINGS" "$manager"
  done
}

# ---- Cleanup --------------------------------------------------------------

test_cleanup_goes_by_the_age_and_size_of_logs() {
  new_sandbox
  seed_home
  run_update "${SKIP_ALL[@]}"
  assert_equals "$RC" 0
  local state="$SANDBOX/home/.local/state/nvim"
  assert_file_exists "$state/swap/draft.swp"
  assert_file_exists "$state/swap/old.swp"
  local -a logs=("$state"/**/*.log(N))
  logs=("${(@)logs#$state/}")
  assert_equals "${(oj: :)logs}" "a.log b.log c.log d.log e.log logs/f.log"
  assert_empty "$(print -l "$SANDBOX"/home/.zcompdump*(N))"
}

test_cleanup_is_quiet_when_there_is_nothing_to_remove() {
  new_sandbox
  run_update "${SKIP_ALL[@]}"
  assert_equals "$RC" 0
  assert_not_contains "$OUTPUT" "no matches found"
}

test_interrupt_prints_the_summary_and_deletes_nothing() {
  new_sandbox
  seed_home
  stub brew '[ "$1" = upgrade ] && kill -INT $PPID; exit 0'
  local before="$(home_files)"
  run_update "${ONLY_PACKAGES[@]}"
  assert_equals "$RC" 130
  assert_equals "$(home_files)" "$before" "Ctrl-C must leave HOME alone"
  assert_contains "$OUTPUT" "INTERRUPTED"
  assert_contains "$OUTPUT" "✓ Homebrew update"
  assert_not_contains "$OUTPUT" "COMPLETED"
}

# ---- Homebrew -------------------------------------------------------------

test_homebrew_upgrades_everything_once_and_uninstalls_nothing() {
  new_sandbox
  stub brew '[ "$1" = outdated ] &&
    echo "Error: foo has been disabled because it is deprecated upstream!"
  exit 0'
  stub pyenv
  run_update --skip-system --skip-languages
  assert_equals "$RC" 0
  # Without a name, `brew upgrade` covers formulae (pyenv too) and casks.
  assert_equals "$(grep '^brew upgrade' "$SANDBOX/calls")" "brew upgrade"
  assert_not_contains "$CALLS" "uninstall"
}

test_homebrew_never_asks_for_confirmation() {
  new_sandbox
  stub brew "echo \"  ask-off=\${HOMEBREW_NO_ASK:-no}\" >>'$SANDBOX/calls'"
  run_update "${ONLY_PACKAGES[@]}"
  assert_equals "$RC" 0
  # On a terminal, `brew upgrade` waits for an answer unless this variable is set.
  assert_contains "$CALLS" $'brew upgrade\n  ask-off=1'
}

test_dry_run_lists_outdated_packages_once() {
  new_sandbox
  stub brew "echo \"  auto-update-off=\${HOMEBREW_NO_AUTO_UPDATE:-no}\" >>'$SANDBOX/calls'"
  run_update --dry-run "${ONLY_PACKAGES[@]}"
  assert_equals "$RC" 0
  # Without an option, `brew outdated` lists formulae and casks. Without the variable, it
  # runs `brew update` first.
  assert_equals "$(grep -A1 '^brew' "$SANDBOX/calls")" $'brew outdated\n  auto-update-off=1'
}

test_skip_packages_keeps_homebrew_out_of_the_pyenv_step() {
  new_sandbox
  stub brew
  stub pyenv
  run_update "${ONLY_TOOLS[@]}"
  assert_equals "$RC" 0
  assert_contains "$CALLS" "pyenv rehash"
  assert_not_contains "$CALLS" "brew"
}

# ---- Caches ---------------------------------------------------------------

test_caches_that_would_be_rebuilt_are_kept() {
  new_sandbox
  mkdir -p "$SANDBOX"/home/{.cache/nvim/luac,.local/share/nvim/lazy/readme}
  touch "$SANDBOX/home/.cache/nvim/luac/module.luac"
  stub nvim
  stub go
  local before="$(home_files)"
  run_update --skip-system --skip-packages
  assert_equals "$RC" 0
  assert_equals "$(home_files)" "$before"
  assert_contains "$CALLS" "nvim --headless +Lazy! sync +qa"
  assert_contains "$CALLS" "go install golang.org/x/tools/gopls@latest"
  assert_not_contains "$CALLS" "go clean"
}

# ---- Result ---------------------------------------------------------------

test_brew_doctor_warnings_are_not_a_failed_step() {
  new_sandbox
  stub brew '[ "$1" = doctor ] && { echo "Warning: from doctor"; exit 1; }; exit 0'
  run_update "${ONLY_PACKAGES[@]}"
  assert_equals "$RC" 0
  assert_contains "$OUTPUT" "Warning: from doctor"
  assert_contains "$OUTPUT" "UPDATE COMPLETED SUCCESSFULLY"
  assert_contains "$OUTPUT" "✅ Update complete!"
}

test_a_failed_step_is_reported_and_later_steps_still_run() {
  new_sandbox
  stub_which
  stub gem '[ "$1" = update ] && exit 1; exit 0'
  stub rustup
  run_update "${ONLY_LANGUAGES[@]}"
  assert_equals "$RC" 1
  assert_contains "$OUTPUT" "UPDATE COMPLETED WITH WARNINGS"
  assert_contains "$OUTPUT" "⚠ gem update"
  assert_contains "$OUTPUT" "✓ rustup update"
  assert_not_contains "$OUTPUT" "Update complete!"
}

test_gem_update_leaves_the_commands_in_local_bin_alone() {
  new_sandbox
  stub_which
  stub gem
  run_update "${ONLY_LANGUAGES[@]}"
  assert_equals "$RC" 0
  # The update covers every gem. With --bindir ~/.local/bin, each updated one would
  # write its commands there, over files of the same name.
  assert_equals "$(grep '^gem' "$SANDBOX/calls")" $'gem update\ngem cleanup'
}

test_the_gems_of_the_system_ruby_are_left_alone() {
  new_sandbox
  stub gem
  # `which` is a builtin of zsh, so a program of that name in PATH would not be asked.
  echo 'which() { echo "/usr/bin/$1" }' >>"$SANDBOX/repo/src/lib/utils.zsh"
  run_update "${ONLY_LANGUAGES[@]}"
  assert_equals "$RC" 0
  assert_contains "$OUTPUT" "Skipping gem updates"
  assert_empty "$(grep '^gem' "$SANDBOX/calls")"
}

test_failures_in_fzf_and_ollama_reach_the_summary() {
  new_sandbox
  mkdir -p "$SANDBOX/home/.fzf"
  stub git 'exit 1'
  stub ollama 'case "$1" in
    list) printf "NAME ID\nllama 1\nqwen 2\n" ;;
    pull) [ "$2" = llama ] && exit 1 ;;
  esac
  exit 0'
  stand_in "$SANDBOX/home/.fzf/install" <<<'exit 0'
  run_update "${ONLY_TOOLS[@]}"
  assert_equals "$RC" 1
  assert_contains "$OUTPUT" "⚠ fzf update"
  assert_contains "$OUTPUT" "✓ fzf install"
  assert_contains "$OUTPUT" "⚠ Ollama pull llama"
  assert_contains "$OUTPUT" "✓ Ollama pull qwen"
}

test_an_empty_pyenv_list_does_not_end_the_run() {
  new_sandbox
  stub pyenv '[ "$1" = versions ] && exit 1; exit 0'
  run_update "${ONLY_TOOLS[@]}"
  assert_equals "$RC" 0
  assert_contains "$CALLS" "pyenv rehash"
  assert_contains "$OUTPUT" "UPDATE COMPLETED SUCCESSFULLY"
}

# ---- Docker ---------------------------------------------------------------

test_docker_is_left_alone_by_default() {
  new_sandbox
  stub docker
  run_update "${ONLY_TOOLS[@]}"
  assert_equals "$RC" 0
  assert_not_contains "$CALLS" "prune"
}

test_docker_prune_flag_removes_unused_resources() {
  new_sandbox
  stub docker
  run_update "${SKIP_ALL[@]}" --docker-prune
  assert_equals "$RC" 0
  assert_contains "$CALLS" "docker container prune -f"
  assert_contains "$CALLS" "docker image prune -a --filter until=168h -f"
  assert_contains "$CALLS" "docker volume prune -f"
  assert_contains "$CALLS" "docker network prune -f"
}

test_docker_prune_needs_a_running_daemon() {
  new_sandbox
  stub docker '[ "$1" = info ] && exit 1; exit 0'
  run_update "${SKIP_ALL[@]}" --docker-prune
  assert_equals "$RC" 0
  assert_contains "$OUTPUT" "Docker daemon not running"
  assert_not_contains "$CALLS" "prune"
}

# ---- TeX Live -------------------------------------------------------------

test_texlive_error_is_shown() {
  new_sandbox
  stub tlmgr 'echo "tlmgr: Local TeX Live (2023) is older than remote repository (2026)." >&2
  exit 1'
  run_update "${ONLY_TOOLS[@]}"
  assert_contains "$OUTPUT" "TeX Live check failed"
  assert_contains "$OUTPUT" "is older than remote repository (2026)"
  assert_not_contains "$OUTPUT" "No TeX Live updates"
  assert_equals "$RC" 0 "The check changes nothing, so it is not a failed step"
}

test_texlive_updates_are_counted() {
  new_sandbox
  # Lines may end in CRLF. "d" and "r" mean gone or older on the server.
  stub tlmgr 'printf "location-url\thttps://example.org\ntotal-bytes\t9\nend-of-header\n"
  printf "amsmath\tu\t1\t2\t5\t00:00\t00:00\r\nnewpkg\ta\t-\t2\t4\t00:00\t00:00\r\n"
  printf "gone\td\t1\t-\t-\nlocal\tr\t3\t2\t-\nend-of-updates\nother\tu\n"'
  run_update "${ONLY_TOOLS[@]}"
  assert_contains "$OUTPUT" "TeX Live updates available: 2."
}

test_texlive_without_updates() {
  new_sandbox
  stub tlmgr 'printf "location-url\thttps://example.org\nend-of-header\nend-of-updates\n"'
  run_update "${ONLY_TOOLS[@]}"
  assert_contains "$OUTPUT" "No TeX Live updates available."
}

# ---- Node -----------------------------------------------------------------

test_npm_packages_are_updated_under_the_new_default_node() {
  new_sandbox
  stub_node v22 v26
  local package
  for package in npm lighthouse @scope/tool neovim; do add_global v22 "$package"; done
  for package in npm neovim @fsouza/prettierd; do add_global v26 "$package"; done
  run_update --skip-system --skip-packages
  assert_equals "$RC" 0
  assert_contains "$CALLS" $'npm update -g\n  under v26'
  assert_contains "$CALLS" $'npm install -g npm@latest\n  under v26'
  assert_contains "$OUTPUT" "default Node changed from v22 to v26"
  assert_contains "$OUTPUT" \
    "fnm exec --using=default npm install -g lighthouse @scope/tool"$'\n'
}

test_missing_npm_packages_are_named_but_not_installed() {
  new_sandbox
  stub_node v26 v26
  add_global v26 neovim
  run_update "${ONLY_LANGUAGES[@]}"
  assert_equals "$RC" 0
  assert_not_contains "$CALLS" "fnm install"
  assert_not_contains "$OUTPUT" "default Node changed"
  assert_contains "$OUTPUT" \
    "fnm exec --using=default npm install -g @fsouza/prettierd"$'\n'
  assert_not_contains "$CALLS" "prettierd"

  add_global v26 @fsouza/prettierd
  run_update "${ONLY_LANGUAGES[@]}"
  assert_not_contains "$OUTPUT" "prettierd"
}

test_npm_runs_directly_when_fnm_has_no_default() {
  new_sandbox
  stub_node v26 v26
  stub fnm 'exit 1'
  run_update "${ONLY_LANGUAGES[@]}"
  assert_equals "$RC" 0
  assert_contains "$CALLS" $'npm update -g\n  under the shell node'
}

describe "update.sh"
setup_test
run_test_functions
cleanup_test
run_tests
