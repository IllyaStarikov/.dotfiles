# End-to-End Tests

These tests set up a new system from this repository and check the result.

## What They Check

`docker-e2e-test.zsh` runs inside a container, in these phases. It exits with 1 when one fails.

1. **System Information** - prints the system, the user and the shell
2. **Prepare Environment** - makes the scripts executable
3. **Run Setup Script** - `install.sh --core --skip-brew` succeeds
4. **Verify Installations** - git, zsh, tmux, nvim, starship, lazygit, gitleaks, ssh and less run.
   `install.sh` only warns when it could not install one of them
5. **Verify Symlinks** - `~/.zshrc`, `~/.gitconfig`, `~/.tmux.conf` and `~/.config/nvim` are links
   to the right files in this repository
6. **Test Shell Configuration** - an interactive zsh starts without errors, has the aliases, and
   finds `fd` and `bat` under these names
7. **Test Neovim** - Neovim is 0.12 or newer and loads the whole config without errors, except
   that plugins are missing: they are not installed when `CI` is set
8. **Verify Repository** - none of the phases before changed a file in the repository, where the
   links lead
9. **Run Unit Tests** - `test/runner.zsh --unit` passes
10. **Run Functional Tests** - `test/runner.zsh --functional` passes
11. **Verify Development Tools** - lists what else is there; it cannot fail

A failure in phase 3, 4 or 5 ends the run, because the later ones depend on them. The others run
all the same, and the summary at the end counts the failures.

Phases 9 and 10 stop their tests after 10 minutes each. The unit tests need 3 to 7 in CI.

Only the `--core` mode of `install.sh` is covered. Nothing runs the full installation, with
the terminals, Python, Node, Go, Ruby, the Neovim plugins and the git hooks, on a new system:
the unit tests in `test/unit/setup/` run its parts with fake package managers.

## Running Them

Docker has to be installed. The script tries to start it if it is not running.

```bash
./test/e2e/runner.zsh          # Up to 20 minutes, prints the end of the log on a failure
./test/e2e/runner.zsh --debug  # Up to 30 minutes, shows the output while it runs
```

This builds the Ubuntu image from the checkout, uncommitted changes included, and runs the
script above in it. The logs are in `test/logs/e2e_<timestamp>/`, or in `$E2E_LOG_DIR`:

- `main.log` - what `runner.zsh` did
- `test.log` - the output of the build and of the container
- `report.txt` - the result in one line

To look around in the image, which contains the repository but has not run the setup:

```bash
docker run --rm -it dotfiles-test:latest bash
```

CI also uses Arch Linux. Its image exists only for x86-64, hence the platform:

```bash
docker build --platform linux/amd64 -t dotfiles-test:arch -f test/e2e/Dockerfile.arch .
docker run --rm --platform linux/amd64 -e CI=true -e E2E_TEST=true dotfiles-test:arch \
  bash -c 'cd ~/.dotfiles && test/e2e/docker-e2e-test.zsh'
```

## In CI

`.github/workflows/e2e.yml` runs for pushes to main, for pull requests, every night and by hand:

- Arch Linux and Ubuntu 26.04 in Docker, with the script above (`e2e-tests`)
- macOS without Docker: `install.sh --core --skip-brew`, then `test/runner.zsh --quick`
  (`e2e-tests`)
- A bare Ubuntu 26.04 container with only `git`, which runs `bootstrap.sh --core` as root
  (`bootstrap`)
- macOS with all Neovim plugins, only every night and by hand: `test/runner.zsh --stress --e2e`,
  then the tests of fixy, kitty and WezTerm with the formatters and terminals installed
  (`nightly-tests`)

After the setup on macOS and on the bare Ubuntu, the same links as in phase 5 are checked, and
that the setup changed no file in the repository. All output is in the log of the job.

## Files

- `runner.zsh` - builds the Ubuntu image and runs the tests in it
- `docker-e2e-test.zsh` - the script inside the container
- `Dockerfile.ubuntu`, `Dockerfile.arch` - the images. Neither has an `ENTRYPOINT`, so the
  command after the name of the image has to start with a shell. The Ubuntu image has no Neovim,
  because installing one that is new enough is a job of `install.sh`
- `complete_workflows.zsh` - the `--e2e` category of `test/runner.zsh`. It runs on this machine,
  without Docker: `symlinks.sh` sets up an empty home directory, and in a private tmux server
  the linked zsh, Neovim and git edit a file, commit it and find it. Neovim has no plugins there

The images contain everything in the checkout that `.dockerignore` at the top of the repository
does not list. Docker does not read `.gitignore`, so add new kinds of private or generated files
to both. `e2e_image_test.zsh` fails when `.dockerignore` misses one that `.gitignore` has, or has a
line that no such file needs any more.

Tests of these scripts are in `test/unit/framework/`: `e2e_runner_test.zsh`,
`e2e_container_test.zsh` and `e2e_image_test.zsh`. They need no running Docker.

## Related Documentation

- [Test suite](../README.md)
- [Setup scripts](../../src/setup/README.md)
- [CI workflows](../../.github/workflows/README.md)
