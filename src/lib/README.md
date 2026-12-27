# ZSH Library System

A small collection of ZSH library modules used by the dotfiles install
scripts and CLI utilities under `src/scripts/`.

## Overview

This directory contains 6 modules. Four are loaded automatically by
`init.zsh` (the "core"); `config` and `installer` are opt-in via
`lib_load <name>`. Every function here is one that a script calls:
`test/unit/lib/callers_test.zsh` fails when a function has no caller.

## Quick Start

```zsh
# From a script under src/scripts/, src/setup/, etc:
source "$DOTFILES/src/lib/init.zsh"

# init.zsh auto-loads the four core modules: colors, utils, logging, die.
LOG INFO "Hello, world"
command_exists git || die "git is required"

# Opt-in module:
lib_load config
line_length=$(get_config standards.json .formatting.line_length 100)
```

## Available Libraries

### Core (auto-loaded by `init.zsh`)

#### colors.zsh

Terminal colors and styling.

```zsh
echo "${RED}Error${NC}"
colorize GREEN "Success"          # a name from COLORS or COLOR_ALIASES, or an escape code
supports_colors || echo "plain"   # stdout is a terminal that can show color
```

The variables (`$RED`, `$GREEN`, `$YELLOW`, `$BLUE`, `$MAGENTA`, `$CYAN`, `$WHITE`,
`$BOLD`, `$DIM`, `$NC`, `$RESET`) hold a real escape character, so they also work in
here-documents and with `printf '%s'`. With `NO_COLOR` set they are all empty, and
`colorize`, `LOG`, `warn` and `die` print plain text.

#### utils.zsh

OS detection and command checks.

```zsh
is_macos && brew install foo
is_linux && apt install foo
command_exists git || die "git is required"
is_numeric "$1" || die MISUSE "not a number: $1"
jobs=$(cpu_cores)
```

#### logging.zsh

Structured logging with levels.

```zsh
LOG INFO "Application started"
LOG ERROR "Failed to connect"
LOG DEBUG "x = $x"
```

`LOG_LEVEL` (default `INFO`) hides the levels below it. The message is printed as it is,
backslashes included.

#### die.zsh

Error handling and exit helpers. The first argument is an exit code, as a number or as
a name from `EXIT_CODES`; without one the code is 1.

```zsh
die 2 "Fatal error"
die CONFIG_ERROR "Cannot read the settings"
die "Something went wrong"
warn "Carrying on"                # prints to stderr, does not exit
DIE_TEMP_FILES+=("$tmp")          # removed by die
DIE_CLEANUP_FUNCTIONS+=(on_exit)  # called by die
DIE_STACK_TRACE=1                 # print the call stack after the message
```

`die` and `warn` always print their message, whatever `LOG_LEVEL` says. The call stack
also shows with `LOG_LEVEL=DEBUG`, unless `DIE_STACK_TRACE` is `0`.

### Opt-in modules (`lib_load <name>`)

| Module | Purpose |
|--------|---------|
| `config`    | JSON config reader (used by install scripts) |
| `installer` | Download/install helpers driven by `config/urls.json` (used heavily by `src/setup/install.sh` for homebrew, starship, rust, zinit, nvm) |

```zsh
lib_load config
load_config_array packages packages.json .brew.core   # empty when nothing is found
get_config_array packages.json .npm                    # one value per line
```

`get_config` returns the default for a missing key, a `null` or a file that does not
parse, and warns about the last. A configured `false` or `0` is returned as it is.

`installer_run <name> <interpreter>` needs a `<name>_sha256` key next to the URL: a hash,
or an explicit `null` for a script that upstream renders anew. It refuses to download
when the key is missing or malformed.

## Dependency Management

`lib.zsh` resolves dependencies automatically. For example,
`lib_load die` pulls in `colors` and `logging`.

The modules, and the `config/` files they read, come from the checkout that holds
`init.zsh`, whatever `$DOTFILES` says. A script in a worktree or a copy runs its own
library.

## Configuration

Environment variables:

- `LIB_DIR` — library directory (auto-detected)
- `LIB_VERBOSE` — print loader messages (`0`/`1`)
- `LIB_STRICT` — `lib_load` fails for a module that does not exist (default `1`);
  `0` skips it silently
- `NO_COLOR` — any value turns color off
- `LIB_AUTOLOAD` — auto-load core modules (`0`/`1`)

## Library Development

### Creating a new library

1. Create `src/lib/mylib.zsh`.
2. Use `lib_<name>_*` or `<lib>_*` function naming.
3. Register dependencies in `lib.zsh::LIB_DEPENDENCIES`.
4. Add a row to the table above.
5. Add a unit test under `test/unit/lib/`.
6. Add a function only together with its first caller.

### Conventions

- Functions are named consistently (snake_case, prefix-grouped).
- Validate inputs at the public boundary.
- Never `eval` a string that a caller passes in.
- Document any function whose behaviour is non-obvious.

## Compatibility

- Requires ZSH 5.0+.
- `config` and `installer` need `jq`; `installer` also needs `curl`.
- Tested on macOS and Linux.

## License

Part of the dotfiles repository — see the main `LICENSE` file.
