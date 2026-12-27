#!/usr/bin/env zsh
# How long the things take that somebody waits for: a new shell, an editor, a
# theme switch. The limits are two to four times what an Apple Silicon Mac needs.
#
# startup_structure_test.zsh checks without a clock what a start of Neovim loads.
# unit/config/zsh_startup_test.zsh and unit/scripts/tmux_utils_test.zsh do the
# same for the caches of the shell and of the tmux status line.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"
zmodload zsh/datetime

describe "Performance"
setup_test

# --- Measuring --------------------------------------------------------------

# Print how many milliseconds a command takes. When it fails, print its output and
# return its status: the time of a command that gave up early means nothing.
# Usage: elapsed <command> [argument...]
elapsed() {
  local -F start=$EPOCHREALTIME
  local output rc
  output="$("$@" 2>&1 </dev/null)"
  rc=$?
  local -i ms=$(( (EPOCHREALTIME - start) * 1000 ))
  (( rc )) && print -r -- "${output[-500,-1]}" || print -r -- "$ms"
  return $rc
}

# Measure five times and compare the middle value with a limit, so that neither
# one slow nor one fast run decides. A run before these fills the caches.
# Usage: assert_median_below <limit> <unit> <command that prints a whole number>
assert_median_below() {
  local limit="$1" unit="$2" value rc
  local -a values
  shift 2
  local label="${${*#elapsed }//$TEST_TMP_DIR\//}"
  repeat 6; do
    value="$("$@")"
    rc=$?
    if [[ $rc -ne 0 || "$value" != <1-> ]]; then
      fail "No measurement of $label (exit status $rc): ${value:-no output}"
      return 1
    fi
    values+=("$value")
  done
  shift values
  echo "  $label: $values $unit (limit: $limit)"
  values=("${(@n)values}")
  assert_less_than "$values[3]" "$limit" "The median of $label is too high, in $unit"
}

# --- Neovim -----------------------------------------------------------------

# Run Neovim with the configuration of this checkout until its start is complete.
# It fails when a part of the configuration did not load, because that would make
# the start faster. The proxy is a closed port: lazy.nvim downloads plugins that
# are missing.
run_nvim() {
  https_proxy=http://127.0.0.1:9 nvim --headless -i NONE \
    -u "$DOTFILES_DIR/src/neovim/init.lua" "$@" \
    -c 'lua if not vim.deep_equal(vim.g.dotfiles_load_errors, {}) then vim.cmd("cquit") end' \
    -c 'autocmd VimEnter * qa!'
}

# Usage: needs_nvim || return
needs_nvim() {
  command -v nvim >/dev/null && nvim_plugins_synced && return
  skip "Neovim or its plugins are not installed"
  return 77
}

# Print the time in milliseconds to load plugins that wait for their first use.
plugin_load_time() {
  run_nvim -c 'lua
    local names = {
      "LuaSnip", "codecompanion.nvim", "gitsigns.nvim", "nvim-dap", "telescope.nvim",
      "trouble.nvim",
    }
    local plugins = require("lazy.core.config").plugins
    for _, name in ipairs(names) do
      assert(plugins[name], name .. " is not in the configuration")
      assert(not plugins[name]._.loaded, name .. " was loaded at startup")
    end
    local start = vim.uv.hrtime()
    require("lazy").load({ plugins = names })
    local ms = (vim.uv.hrtime() - start) / 1e6
    for _, name in ipairs(names) do
      assert(plugins[name]._.loaded, name .. " did not load")
    end
    io.write(math.ceil(ms))'
}

# Print the most memory in MB that Neovim used until it had a file open.
peak_memory() {
  run_nvim "$TEST_TMP_DIR/example.lua" \
    -c 'lua io.write(math.ceil(vim.uv.getrusage().maxrss / 1024))'
}

test_neovim_starts() {
  needs_nvim || return
  assert_median_below 225 ms elapsed run_nvim
}

test_neovim_opens_a_file() {
  needs_nvim || return
  print 'local x = 1' >"$TEST_TMP_DIR/example.lua"
  assert_median_below 300 ms elapsed run_nvim "$TEST_TMP_DIR/example.lua"
}

test_neovim_loads_plugins() {
  needs_nvim || return
  assert_median_below 250 ms plugin_load_time
}

test_neovim_memory() {
  needs_nvim || return
  print 'local x = 1' >"$TEST_TMP_DIR/example.lua"
  assert_median_below 100 MB peak_memory
}

# --- Shell, theme and scripts -----------------------------------------------

# Run a script of this checkout. Through zsh, because macOS checks a new or changed
# script for malware when it is first started by its path. That can take seconds.
# Usage: run_script <path below src/> [argument...]
run_script() {
  zsh "$DOTFILES_DIR/src/$1" "${@:2}"
}

# Start an interactive shell on a terminal. Without one it has no line editor, and leaves
# out what needs it, such as fzf. Fails unless zshrc was read and the widget is there.
# Usage: start_zsh <widget>
start_zsh() {
  local output
  # Nothing but zshrc sets this variable in the sandbox.
  output="$(sandbox_terminal_zsh -ic \
    'print -r -- "RESULT ${FZF_DEFAULT_OPTS:+read} $+widgets[$1]"' zsh "$1")"
  [[ "$output" == *"RESULT read 1"* ]] && return
  print -r -- "zshrc was not read, or it did not make the widget $1: $output"
  sandbox_errors
  return 1
}

test_zsh_starts() {
  new_sandbox startup
  # The runner puts the installed zinit plugins there. They are part of a start.
  local -a SANDBOX_ENV=(${XDG_DATA_HOME:+XDG_DATA_HOME="$XDG_DATA_HOME"})
  local widget=self-insert
  # An fzf older than 0.48 cannot print the code that makes its widgets.
  sandbox_env fzf --zsh >/dev/null 2>&1 && widget=fzf-file-widget
  assert_median_below 200 ms elapsed start_zsh "$widget"
}

# Switch from one theme to another, in a home directory of its own.
switch_theme() {
  sandbox_theme
  local state="$XDG_CONFIG_HOME/theme/current-theme.sh" theme=tokyonight_moon
  [[ -f "$state" && "$(<"$state")" == *"$theme"* ]] && theme=tokyonight_day

  run_script theme/switch-theme.sh "$theme" || return
  [[ "$(source "$state" && print -r -- "$MACOS_THEME")" == "$theme" ]] && return
  print -r -- "$state does not name $theme"
  return 1
}

test_theme_switches() {
  assert_median_below 750 ms elapsed switch_theme
}

# Compute the segments of the tmux status line at the same time, as tmux does.
refresh_status_line() {
  local segment pid
  local -a pids
  local -x XDG_RUNTIME_DIR="$TEST_TMP_DIR/status-line" # where tmux-utils has its cache
  rm -rf "$XDG_RUNTIME_DIR"
  for segment in cpu memory battery clock; do
    run_script scripts/tmux-utils "$segment" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    wait "$pid" || return
  done
}

test_status_line_refreshes() {
  assert_median_below 250 ms elapsed refresh_status_line
}

test_scripts_start() {
  local script
  for script in scripts/fixy scripts/scratchpad scripts/tmux-utils setup/update.sh; do
    assert_median_below 200 ms elapsed run_script "$script" --help
  done
}

run_test_functions
cleanup_test
run_tests
