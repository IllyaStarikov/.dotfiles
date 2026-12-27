# Tools Comparison

> **Where the modern tools behave differently from the ones they replace**

[Modern CLI Tools](modern-cli.md) lists the tools, and the names that run them here.

## What a Search Covers

Each command looks for `word` in a Git repository, with the configuration of these dotfiles. The
columns say whether it finds these files:

| Command                    | Ignored by Git | Hidden | Binary | In `node_modules` | Behind a link | Other case |
| -------------------------- | -------------- | ------ | ------ | ----------------- | ------------- | ---------- |
| `grep -r word .`           | yes            | yes    | yes    | yes               | no            | no         |
| `rg word`                  | no             | yes    | no     | no                | yes           | yes        |
| `rg -uuu word`             | yes            | yes    | yes    | no                | yes           | yes        |
| `rg --no-config -uuu word` | yes            | yes    | yes    | yes               | no            | no         |
| `find . -name '*word*'`    | yes            | yes    | yes    | yes               | no            | no         |
| `fd word`                  | no             | no     | yes    | no                | no            | yes        |
| `fd -u word`               | yes            | yes    | yes    | yes               | no            | yes        |

- `~/.gitignore` applies to every repository, and lists `node_modules`, caches and compiled files.
- `~/.ripgreprc` also excludes some directories, such as `node_modules`, `dist` and `build`.
  `rg --no-config -uuu` searches those too.
- With a capital in the pattern, `rg` and `fd` tell the case of letters apart too.

## Patterns and Results

- `grep 'a\|b'` is `rg 'a|b'`. `rg` searches subdirectories without a flag, and its `-r` is another
  one: `rg old -r new` prints the matches with `new` in place of `old`.
- `rg` cuts lines after 150 columns. `rg -M0` prints them whole.
- `find -name` compares a glob with the whole name, and `fd` a regular expression with any part of
  it: `find . -name '*.py'` is `fd '\.py$'`, `fd -g '*.py'` or `fd -e py`.
- `find -exec` runs a command for one file after the other, and `fd -x` for several at once.

`rg` and `fd` use all processor cores. How much that saves depends on the directory:

```bash
time grep -r TODO . >/dev/null
time rg TODO >/dev/null
```

## Arguments That Changed

These names run a modern tool, which takes other arguments:

| You type         | What happens                                        | For the usual result     |
| ---------------- | --------------------------------------------------- | ------------------------ |
| `ls -ltr`        | Error: the `-t` of eza wants the name of a date     | `ls -l -s modified`      |
| `cat -v file`    | Error: bat has no `-v`                              | `command cat -v file`    |
| `ps aux`         | Lists only the processes that have `aux` in them    | `command ps aux`         |
| `ps -ef`         | Error: procs has no `-e`                            | `command ps -ef`         |
| `top -o cpu`     | Error: htop has no `-o`                             | `cpu` (macOS)            |
| `ping -c 3 host` | Does not stop after 3: the `-c` of gping is a color | `command ping -c 3 host` |

In a pipe, `cat` prints a file as it is. Colors, line numbers and paging are for the terminal only.

## curl and xh

- `curl --json '{"name":"x"}' URL` is `xh URL name=x`. Both send JSON with POST.
- For a page that does not exist, `curl` prints what the server sent and succeeds, unless you add
  `-f`. `xh` prints it and fails, with exit code 4.
- In a terminal, `xh` indents and colors JSON.

## When to Use the Traditional Tools

- In scripts: containers, CI runners and other people's computers often lack the modern ones. A
  script that does use `rg` should pass `--no-config`, or `~/.ripgreprc` changes what it finds.
- For commands from a manual or an answer on the web, which have the traditional arguments.

## An Alias for a Tool That May Be Missing

```bash
command -v eza >/dev/null && alias ls="eza --group-directories-first"
```

Look for the tool when you define the alias, and not in the alias itself: in `eza || ls`, only `ls`
would get the arguments. `grep` and `find` have no such alias here, because `rg` and `fd` cannot
stand in for them.

---

<p align="center">
  <a href="README.md">← Back to Commands</a>
</p>
