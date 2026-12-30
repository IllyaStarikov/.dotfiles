# Utility Scripts

Custom productivity tools that automate daily development tasks.

## Scripts Overview

| Script               | Purpose                                  | Usage                 |
| -------------------- | ---------------------------------------- | --------------------- |
| **fixy**             | Universal code formatter (20+ languages) | `fixy file.py`        |
| **theme**            | System-wide theme switcher               | `theme dark`          |
| **tmux-utils**       | System monitoring for tmux status        | `tmux-utils battery`  |
| **tmux-auto**        | Create or enter a project's tmux session | `tmux-auto [path]`    |
| **scratchpad**       | Quick temporary file editor              | `scratchpad`          |
| **extract**          | Universal archive extractor              | `extract file.tar.gz` |
| **fetch-quotes**     | Inspirational quotes from APIs           | `fetch-quotes`        |
| **fallback**         | Run the first command that is installed  | `fallback nvim vim`   |
| **install-ruby-lsp** | Ruby LSP installer                       | `install-ruby-lsp`    |
| **bugreport**        | Comprehensive diagnostic report          | `bugreport`           |
| **censor-env**       | Environment variables without secrets    | `censor-env`          |
| **nvim-debug**       | Neovim diagnostic tool                   | `nvim-debug`          |
| **validate-configs** | Config standards validation              | `validate-configs`    |
| **cortex**           | Local AI assistant wrapper               | `cortex`              |
| **disp**             | Display sleep & wake control (macOS)     | `disp wake 8h`        |
| **wifi-debug**       | Read and test the current Wi-Fi (macOS)  | `wifi-debug`          |
| **common.sh**        | Compatibility wrapper around src/lib/    | Sourced by scripts    |

## Key Features

### fixy - Universal Formatter

```bash
fixy file.py              # Auto-detect and format
fixy --all src/           # Format with normalizations
fixy --dry-run file.rs    # Show what would run, change nothing
```

- Supports 20+ languages via priority system
- Parallel processing with CPU core detection
- Config-driven via `/config/fixy.json`
- Smart fallbacks and normalizations
- Exits 1 when a file is missing or cannot be formatted

### theme - Theme Synchronization

```bash
theme              # Pick from a list with a preview
theme --auto       # Follow the macOS appearance
theme dark         # Force dark mode
theme light        # Force light mode
```

Without a terminal or `fzf`, plain `theme` does what `theme --auto` does.

Synchronizes: Neovim, Alacritty, WezTerm, Kitty, tmux, Starship, bat, delta

### update - System Updater (alias for `src/setup/update.sh`)

```bash
update                    # Update everything
update --dry-run          # Show what would be updated
update --skip-system      # Leave out the App Store and Linux packages
update --skip-packages    # Leave out Homebrew
update --skip-languages   # Leave out Node, pipx, Ruby, Rust and Go
update --skip-tools       # Leave out Neovim, Zsh plugins and other tools
update --docker-prune     # Also delete unused Docker containers, images and volumes
```

Updates: Homebrew, Neovim plugins, Zsh plugins, pipx packages, LSPs and more.
The `update` shell alias resolves to `src/setup/update.sh` — there is no
script under `src/scripts/` by that name.

### tmux-utils - Status Bar Utilities

```bash
tmux-utils battery     # Battery status
tmux-utils cpu         # CPU usage
tmux-utils memory      # Memory usage
tmux-utils clock       # Time with a clock face
```

Smart icons, real-time monitoring, optimized for tmux status bar.

### extract - Archive Extractor

```bash
extract archive.tar.zst    # Unpack into the current directory
extract -v archive.zip     # List the files as they are unpacked
```

Handles tar (plain, gz, bz2, xz, zst), zip, 7z, rar and single gz, bz2, xz, zst and Z files,
whatever the case of the suffix. It exits non-zero when anything could not be extracted, so
`extract a.tgz && rm a.tgz` is safe.

### install-ruby-lsp - Ruby Language Server

Installs solargraph, rubocop and rufo with `gem`. It exits non-zero when solargraph cannot be
run afterwards, and prints the `PATH` line to add when that is the reason.

### nvim-debug - Neovim Diagnostics

```bash
nvim-debug file.lua    # Edit with verbose logging
nvim-debug --check     # Is the work configuration found, and which machine is this?
nvim-debug --test      # Start headless and print the work settings and LSP clients
nvim-debug --lsp       # List the enabled language servers and the active clients
nvim-debug --logs      # Show the recent Neovim and LSP logs
nvim-debug --clean     # Delete Neovim's cache; keeps shada, swap files and plugins
```

`--test` and `--lsp` exit non-zero when Neovim does not start or finish.

### censor-env - Environment Variables Without Secrets

```bash
censor-env           # Print them, safe to paste into an issue (alias: envs)
censor-env --copy    # Also copy them to the clipboard (alias: envsc)
```

### scratchpad - Temporary File

`scratchpad [EXTENSION]` opens a new file in the temp directory with `$EDITOR`, which may include
arguments (`code --wait`). It exits with the editor's status.

### validate-configs - Config Standards

Compares the terminal, formatter and Neovim configs with `/config/standards.json`. It exits 1 when
a value differs or a setting cannot be found. A comment does not count, and the last of two lines
that set the same thing does. The WezTerm config is run with a stand-in for WezTerm's module, so it
does not matter where in the file the font is named.

It needs `jq`, and `lua` or `nvim` for the WezTerm config. After moving or renaming a setting that
it checks, update the check too.

### fetch-quotes - Daily Inspiration

`fetch-quotes [COUNT]` prints COUNT quotes (default 5) from two public APIs. It needs `curl` and
`jq`. It exits 1 when neither API sent a quote, and 2 when COUNT is not a positive integer.

### disp - Display Sleep & Wake Control (macOS)

```bash
disp wake 8h                 # Keep display awake for 8 hours, then stop
disp wake -- make -j8 test   # Keep display awake until a command finishes
disp wake --pid 48210        # Keep display awake while PID 48210 runs
disp sleep                   # Keep screen off in a loop (10s quit window)
disp sleep 8h -k             # Keep only the display asleep for 8 hours
disp off                     # Put display to sleep once and exit immediately
disp status                  # Show power timers, idle time, and assertions
```

Unified display power CLI (`wake`/`awake`, `sleep`, `off`, `status`) that avoids
shadowing ImageMagick's `display` or GNU `screen`. `disp wake` pulses a 1s
`UserIsActive` assertion to wake dimmed screens and blocks directly on
`caffeinate` with zero shell polling. `disp sleep` loops `pmset displaysleepnow`
and watches `HIDIdleTime` with a wake countdown (or `--idle-resleep`), optional
`--keep-awake`, and a 30s heartbeat re-sleep (`-r`, at least 4s). Both accept human
durations (`45s`, `30m`, `8h`, `1h30m`, `1.5h`) positionally or via `-d`/`-f`/`--for`.

macOS lets only the user who is logged in at the Mac's own screen put the display to sleep. At
the login window, for example over SSH after a logout, `pmset` prints `error 1004`: `disp off`
then exits 1, and `disp sleep` says so once and tries again at every heartbeat.

### wifi-debug - Read and Test the Current Wi-Fi (macOS)

```bash
wifi-debug                        # Test the Wi-Fi this Mac is on (about a minute)
wifi-debug --minutes 10           # Watch longer, for problems that come and go
wifi-debug --sudo                 # Add firewall, driver and address-handshake data
wifi-debug serve                  # On a second computer: be the speed test's far end
wifi-debug --peer 192.168.50.20   # Separate upload and download to that computer
```

One pass, no questions. It prints the connection details (addresses, router, DNS, channel,
signal, VPN), tests each hop (radio, address, router, modem, internet, DNS, web) and names the
nearest thing that fails. It works without internet, so run it on the broken Wi-Fi itself.

- Output: `${XDG_STATE_HOME:-~/.local/state}/wifi-debug/<time>/`, newest linked as `latest`.
  It holds IP and MAC addresses, so treat it as private.
- Needs only python3 and built-in macOS tools. macOS hides the network's name from scripts.
- The speed test is full-size pings between the Mac and the router, so it is a floor on the
  rate in both directions at once. Use `serve`/`--peer` for upload and download separately.
- Nothing is uploaded. It does ping 1.1.1.1 and 8.8.8.8, look up a few names and load
  captive.apple.com; `--lan-only` skips those. `--internet-speed` (off by default) uses Apple's
  servers.
- With a VPN on, ordinary checks go through the tunnel even when tied to the Wi-Fi interface.
  Only `traceroute -i` and questions to the router itself skip it.

## Quick Start

```bash
# Daily workflow
theme                  # Pick a theme
update                 # Update everything
fixy --all src/        # Format code

# Development
scratchpad             # Quick notes
extract archive.tar.gz # Extract files
```

## Configuration

- `/config/fixy.json` - Formatter priorities

## Performance

- fixy: about 30ms per file, plus the formatter itself
- theme: < 500ms switching
- update: 1-5 minutes
- scratchpad: < 50ms

## Troubleshooting

**fixy not formatting**: Check formatter installed with `which <formatter>`

**theme not switching**: Check the log `${XDG_CACHE_HOME:-$HOME/.cache}/theme/theme-switch.log`

**update failing**: Verify network and credentials

## Testing

```bash
./test/runner.zsh unit/scripts         # The tests of all scripts
./test/runner.zsh unit/scripts/fixy
./test/runner.zsh --unit disp_test.zsh
./test/runner.zsh --unit wifi_debug_test.zsh
```
