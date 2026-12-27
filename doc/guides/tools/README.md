# Tool Guides

> **The code formatter, the files with the shell settings, and how to add a tool**

[Tool References](../../usage/tools/README.md) has a page for each larger tool.
[Modern CLI Tools](../../usage/commands/modern-cli.md) lists the ones that replace traditional
commands.

## Universal Code Formatter (fixy)

`fixy` cleans up the whitespace of a file and runs the formatter for its language.

```bash
fixy file.py main.lua     # Format files
fixy src/                 # Format the files in a directory, without those that Git ignores
fixy --dry-run file.py    # Show what it would do
fixy --help               # List all options and file types
```

Without a file, `fixy` formats every file that the current repository tracks.

It uses the first of these formatters that is installed:

| Language               | Formatters                                            |
| ---------------------- | ----------------------------------------------------- |
| Python                 | `yapf`, `ruff`, `black`, `autopep8`, and then `isort` |
| Lua                    | `stylua`                                              |
| JavaScript, TypeScript | `prettier`, `eslint`                                  |
| C, C++                 | `clang-format`, `astyle`                              |
| Shell, Bash, Zsh       | `shfmt`, `beautysh`                                   |
| Go                     | `goimports`, `gofmt`                                  |
| Rust                   | `rustfmt`                                             |

`config/fixy.json` sets them, also for the other languages, and which files `fixy` leaves alone.

## Shell Settings

| What                                         | File                  |
| -------------------------------------------- | --------------------- |
| Aliases and functions                        | `src/zsh/aliases.zsh` |
| Options, keys, plugins, `EDITOR`             | `src/zsh/zshrc`       |
| Variables that scripts also need             | `src/zsh/zshenv`      |
| Anything for this machine only               | `~/.zshrc.local`      |
| API keys and other secrets, also for scripts | `~/.env.zsh`          |

The last two are not in this repository. [Shell Commands](../../usage/commands/shell.md) and
[Git Commands](../../usage/commands/git.md) list the aliases.

## Adding a Tool

1. Add its package to `config/packages.json`, where `install.sh` looks for it.
2. Put its config into `src/`, add a `create_link` line for it to `src/setup/symlinks.sh`, and add
   the link to the list in `src/README.md`.
3. If it can take its colors from the theme, see
   [Adding an Application](../terminal/theme-system.md#adding-an-application).
4. Write a page for it in `doc/usage/tools/`, and link the page from the README there and from
   `doc/usage/README.md`.

The tests compare the links and the pages with these lists.

## Other Tools

- [Cortex](../editor/cortex.md) downloads, serves and chats with local AI models.
- The background services have a private repository of their own, in `~/services`. Its
  `doc/services.md` describes the services manager.

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
