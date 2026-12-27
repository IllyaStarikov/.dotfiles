# Performance Tests

Keep the shell, Neovim and the theme switch fast.

```bash
./test/runner.zsh --performance
./test/runner.zsh performance/performance_test.zsh -v   # Also show the times
```

## Test Files

- `performance_test.zsh` - Measures how long things take and compares that with a limit
- `startup_structure_test.zsh` - Checks what a start of Neovim loads, without a clock

The caches that keep other things fast are checked next to the tests of the code they
belong to: `unit/config/zsh_startup_test.zsh` for the shell and
`unit/scripts/tmux_utils_test.zsh` for the tmux status line.

## Limits

| What is measured | Limit | Typical |
| --- | --- | --- |
| Neovim: start without a file | 225 ms | 75 ms |
| Neovim: start with a Lua file | 300 ms | 120 ms |
| Neovim: load six plugins that wait for their first use | 250 ms | 65 ms |
| Neovim: most memory used with a Lua file open | 100 MB | 25 MB |
| Zsh: start of an interactive shell on a terminal, with warm caches | 200 ms | 95 ms |
| Theme switch, without the reload of running applications | 750 ms | 150 ms |
| tmux status line: all segments, nothing cached | 250 ms | 65 ms |
| `fixy`, `scratchpad`, `tmux-utils` and `update.sh`: `--help` | 200 ms | 10-35 ms |

The typical values are from an Apple Silicon Mac that was busy with other work. A
limit has to be far enough above them that a busy machine does not reach it, and low
enough that a mistake such as a cache that is never used does.

At most eight plugins may load when Neovim starts without a file.

## How Times Are Measured

Everything is measured six times. The first run fills the caches and does not count,
and the middle one of the other five is compared with the limit. A command that
fails, or a Neovim that did not load its whole configuration, is a failed test and
not a fast one.

The runner starts these tests one at a time. The checks of Neovim are skipped where
its plugins are not installed.

## Adding a Test

Use `assert_median_below` in `performance_test.zsh`:

```bash
test_my_script_is_fast() {
  assert_median_below 200 ms elapsed run_script scripts/my-script --some-option
}
```

Before choosing a limit, look at the times with `-v`. Then break the code on purpose,
for example with a `sleep`, and check that the test fails.
