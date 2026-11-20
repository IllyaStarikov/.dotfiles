# Utility Scripts

Custom productivity tools that automate daily development tasks.

## Scripts Overview

| Script               | Purpose                                  | Usage                 |
| -------------------- | ---------------------------------------- | --------------------- |
| **fixy**             | Universal code formatter (20+ languages) | `fixy file.py`        |
| **theme**            | System-wide theme switcher               | `theme dark`          |
| **tmux-utils**       | System monitoring for tmux status        | `tmux-utils battery`  |
| **tmux-auto**        | Auto-create/attach tmux sessions         | `tmux-auto [path]`    |
| **scratchpad**       | Quick temporary file editor              | `scratchpad`          |
| **extract**          | Universal archive extractor              | `extract file.tar.gz` |
| **fetch-quotes**     | Inspirational quotes from APIs           | `fetch-quotes`        |
| **fallback**         | Command fallback handler                 | Internal use          |
| **install-ruby-lsp** | Ruby LSP installer                       | `install-ruby-lsp`    |
| **bugreport**        | Comprehensive diagnostic report          | `bugreport`           |
| **nvim-debug**       | Neovim diagnostic tool                   | `nvim-debug`          |
| **validate-configs** | Config standards validation              | `validate-configs`    |
| **cortex**           | Local AI assistant wrapper               | `cortex`              |
| **disp**             | Display sleep & wake control (macOS)     | `disp wake 8h`        |
| **common.sh**        | Compatibility wrapper around src/lib/    | Sourced by scripts    |

## Key Features

### fixy - Universal Formatter

```bash
fixy file.py              # Auto-detect and format
fixy --all src/           # Format with normalizations
fixy --check file.rs      # Check without modifying
```

- Supports 20+ languages via priority system
- Parallel processing with CPU core detection
- Config-driven via `/config/fixy.json`
- Smart fallbacks and normalizations

### theme - Theme Synchronization

```bash
theme              # Auto-detect from macOS
theme dark         # Force dark mode
theme light        # Force light mode
```

Synchronizes: Neovim, Alacritty, WezTerm, Kitty, tmux, Starship, bat, delta

### update - System Updater (alias for `src/setup/update.sh`)

```bash
update             # Update everything
update --brew      # Only Homebrew packages
update --nvim      # Only Neovim plugins
```

Updates: Homebrew, Neovim plugins, Zsh plugins, tmux plugins, pip packages, LSPs.
The `update` shell alias resolves to `src/setup/update.sh` — there is no
script under `src/scripts/` by that name.

### tmux-utils - Status Bar Utilities

```bash
tmux-utils battery     # Battery status
tmux-utils cpu         # CPU usage
tmux-utils memory      # Memory usage
```

Smart icons, real-time monitoring, optimized for tmux status bar.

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
`--keep-awake`, and a 30s heartbeat re-sleep. Both accept human durations (`45s`,
`30m`, `8h`, `1h30m`, `1.5h`) positionally or via `-d`/`-f`/`--for`.

## Quick Start

```bash
# Daily workflow
theme                  # Set theme
update                 # Update everything
fixy --all src/        # Format code

# Development
scratchpad             # Quick notes
extract archive.tar.gz # Extract files
```

## Configuration

- `/config/fixy.json` - Formatter priorities

## Performance

- fixy: < 100ms per file
- theme: < 500ms switching
- update: 1-5 minutes
- scratchpad: < 50ms

## Troubleshooting

**fixy not formatting**: Check formatter installed with `which <formatter>`

**theme not switching**: Check lockfile `${XDG_CACHE_HOME:-$HOME/.cache}/theme/theme-switch.lock`

**update failing**: Verify network and credentials

## Testing

```bash
./test/runner.zsh unit/scripts/fixy
./test/runner.zsh --unit disp_test.zsh
./test/runner.zsh functional/scripts
```
