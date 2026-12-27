#!/usr/bin/env zsh
# Run the Neovim config in a sandbox: a private HOME, no plugins, no network.
#
# nvim_sandbox_init builds a dotfiles tree whose src/neovim links to the real modules,
# except for plugins.lua, which is empty. The tests therefore run the same everywhere,
# whether or not lazy.nvim has installed anything.
#
# Source test_helpers.zsh first. Lua files that a test runs can load the helpers of
# $NVIM_SANDBOX/ui.lua, which drives a Neovim that has a real terminal UI.

# Sets NVIM_SANDBOX. Returns 77 when Neovim is not installed.
nvim_sandbox_init() {
  if ! command -v nvim >/dev/null; then
    skip "nvim is not installed"
    return 77
  fi

  # The runner stops a file with SIGTERM, and zsh runs the EXIT trap, which removes the directory,
  # only when it exits by itself. timeout(1) sends the signal twice, and only the first one counts.
  # A trap must not replace itself with `trap ""` for that: when the second signal is handled inside
  # the first one, zsh 5.9 goes on with a trap that is gone, and crashes.
  typeset -gi NVIM_SANDBOX_SIGNALS=0
  trap '(( NVIM_SANDBOX_SIGNALS++ )) || exit 130' INT
  trap '(( NVIM_SANDBOX_SIGNALS++ )) || exit 143' TERM

  # Short on purpose: Unix socket paths are limited to about 100 characters.
  NVIM_SANDBOX="$(mktemp -d /tmp/nvim-sandbox.XXXXXX)" || return 1
  NVIM_SANDBOX="${NVIM_SANDBOX:A}"

  local config="$NVIM_SANDBOX/dotfiles/src/neovim" entry
  mkdir -p "$config" "$NVIM_SANDBOX/dotfiles/src/scripts" "$NVIM_SANDBOX/work"
  mkdir -p "$NVIM_SANDBOX"/home/{.config,.cache,.local/share,.local/state}
  for entry in "$DOTFILES_DIR"/src/neovim/*; do
    [[ "${entry:t}" == plugins.lua ]] || ln -s "$entry" "$config/${entry:t}"
  done
  print 'return {}' >"$config/plugins.lua"
  ln -s "$config" "$NVIM_SANDBOX/home/.config/nvim"

  cat >"$NVIM_SANDBOX/ui.lua" <<'LUA'
-- Starts Neovim in a pseudo terminal and talks to it over its socket.
local M = {}

function M.wait_for(what, condition)
  if not vim.wait(10000, condition, 20) then
    error("timed out waiting for " .. what, 0)
  end
end

function M.start(args)
  local ui = { socket = vim.env.NVIM_SANDBOX .. "/s" .. vim.uv.hrtime() }
  local cmd = { "nvim", "-i", "NONE", "--listen", ui.socket }
  vim.cmd("enew")
  ui.job = vim.fn.jobstart(vim.list_extend(cmd, args or {}), { term = true })

  function ui.connect()
    M.wait_for("the Neovim UI", function()
      local ok, chan = pcall(vim.fn.sockconnect, "pipe", ui.socket, { rpc = true })
      if ok and chan > 0 then
        ui.chan = chan
        local ready, entered = pcall(ui.lua, "return vim.v.vim_did_enter")
        if ready and entered == 1 then
          return true
        end
        pcall(vim.fn.chanclose, chan)
      end
      return false
    end)
  end

  function ui.lua(code, ...)
    return vim.rpcrequest(ui.chan, "nvim_exec_lua", code, { ... })
  end

  function ui.stop()
    pcall(vim.rpcnotify, ui.chan, "nvim_command", "qall!")
    if vim.fn.jobwait({ ui.job }, 3000)[1] == -1 then
      vim.fn.jobstop(ui.job)
    end
  end

  ui.connect()
  return ui
end

return M
LUA
}

nvim_sandbox_cleanup() {
  trap '' INT TERM # also for rm, which a signal to the process group would stop
  [[ "${NVIM_SANDBOX:-}" == */nvim-sandbox.* ]] && rm -rf "$NVIM_SANDBOX"
}

# Run nvim with the sandbox environment, in the directory $NVIM_SANDBOX/work.
#
# --foreground leaves nvim in the process group of the test file, so that the signal which stops the
# file also ends nvim. The traps of the file have to wait for that, and the runner follows up with
# SIGKILL after five seconds, so an nvim that does not react is killed before.
nvim_sandbox_exec() {
  local home="$NVIM_SANDBOX/home"
  (
    cd "$NVIM_SANDBOX/work" || exit 1
    unset NVIM NVIM_APPNAME NVIM_DEBUG NVIM_DEBUG_WORK NVIM_LOG_LEVEL CI CI_MODE GITHUB_ACTIONS
    unset TMUX SSH_TTY MACHINE_TYPE HOSTNAME
    HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_CACHE_HOME="$home/.cache" \
      XDG_DATA_HOME="$home/.local/share" XDG_STATE_HOME="$home/.local/state" \
      DOTFILES="$NVIM_SANDBOX/dotfiles" NVIM_SANDBOX="$NVIM_SANDBOX" TERM=xterm-256color \
      timeout --foreground --kill-after=2 60 nvim -i NONE "$@" 2>&1
  )
}

# Load the config headless, then run the Lua code on stdin. It reports a failure with
# error() or assert(). Extra arguments go to nvim.
nvim_sandbox_config() {
  _nvim_sandbox_lua --headless "$@"
}

# Run the Lua code on stdin in a bare Neovim that starts others through ui.lua.
nvim_sandbox_driver() {
  _nvim_sandbox_lua --clean --headless "$@"
}

_nvim_sandbox_lua() {
  local script="$NVIM_SANDBOX/script.lua" output
  cat >"$script"
  output="$(nvim_sandbox_exec "$@" \
    -c "lua local ok, err = xpcall(dofile, debug.traceback, '$script')
        io.stdout:write(ok and '\nSCRIPT-OK\n' or '\nSCRIPT-FAILED: ' .. tostring(err) .. '\n')" \
    -c 'qa!')"
  if [[ "$output" == *SCRIPT-OK* ]]; then
    return 0
  fi
  fail "${output##*SCRIPT-FAILED: }"
}
