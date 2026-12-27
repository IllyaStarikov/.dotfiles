# GitHub Actions Workflows

CI/CD pipelines for testing, linting, security, and deployment.

## Workflow Files

- `e2e.yml` - End-to-end Docker matrix tests
- `license-year.yml` - Yearly pull request for the year in `LICENSE`
- `lint.yml` - Code quality checks
- `release.yml` - Automated releases
- `security.yml` - Secret scanning
- `test.yml` - Test suite execution

`../actions/` holds the steps that several jobs share:

- `install-test-tools` installs the programs that the tests run
- `setup-neovim` installs the pinned Neovim and lazy.nvim, and with `plugins: true` all plugins
- `verify-setup` checks what `install.sh` left behind

`../release/install.sh` is the installer inside a release archive.

`test/unit/config/workflow_{lint,release,steps,test}_test.zsh` run the scripts of these jobs against
fake commands. A step that checks something must fail the job when it finds something: a step that
only prints a warning on a green run is read by nobody.

## Action Pinning

Every action is pinned to a full commit SHA with its release tag in a trailing comment.
`test/unit/config/workflows_test.zsh` rejects anything else, and versions too old for Node 24:

```yaml
uses: actions/checkout@<40-char sha> # v7.0.1
```

Dependabot (`../dependabot.yml`) proposes bumps weekly, in one pull request for all actions. It
also updates the styleguide submodule and the Docker base images. It pauses when nobody reacts to
its pull requests: resume it under Insights > Dependency graph > Dependabot.

To bump by hand, resolve the tag with `gh api repos/<owner>/<repo>/commits/<tag> --jq .sha` (this
dereferences annotated tags), read the release notes for breaking changes, then run `actionlint`
and `./test/runner.zsh --workflows`.

Behaviour to keep in mind with the current majors (all run on Node 24):

- `actions/checkout` v6+ stores persisted credentials under `$RUNNER_TEMP`, not in
  `.git/config`; v7 refuses fork-PR checkouts under `pull_request_target`/`workflow_run`
  unless `allow-unsafe-pr-checkout` is set.
- `softprops/action-gh-release` v2.5+ creates the release as a draft and publishes it after the
  assets upload. A prerelease is published at once, before its files are there. With
  `generate_release_notes: true` a rerun replaces the notes.

## Tokens and Input

`workflows_test.zsh` enforces two rules:

- A checkout sets `persist-credentials: false`, unless the job pushes. Every program that runs in
  the job, such as a package from npm, could read the token otherwise.
- A script gets values through `env`, never as `${{ ... }}`. GitHub puts those into the script
  before a shell reads it, so a name with quotes in it could add commands.

## Tool Versions

The linters in `lint.yml` and gitleaks in `security.yml` are pinned to the versions that Homebrew
and pyenv have installed locally, so that a file that is clean there is clean here. Dependabot does
not see these pins. When a local tool is updated, change them by hand:

- the version in the `env` block of the workflow (for gitleaks, of the step)
- for a download, the checksum: `gh api repos/<owner>/<repo>/releases/tags/<tag> --jq
  '.assets[] | [.name, .digest] | @tsv'`, or the checksum of the downloaded file for a release that
  has no digest, such as taplo 0.10.0

Every job tests the same Neovim. On Linux it is the release in `config/urls.json`, which
`install.sh` uses too. For macOS the version and the checksum are in
`../actions/setup-neovim/action.yml`; `workflow_test_test.zsh` fails when the two versions differ.
The Arch image of `e2e.yml` is the exception: it has the Neovim that Arch ships that day. In the
Ubuntu image and in `bootstrap`, `install.sh` installs the release from `config/urls.json`.

## Key Workflows

### Tests (`test.yml`)

Runs on every push and pull request:

| Job | System | Tests |
| --- | --- | --- |
| `unit-tests` | Ubuntu, macOS | `--unit` |
| `functional-tests` | Ubuntu, macOS | `--functional` |
| `neovim-plugins` | Ubuntu | Those that need the Neovim plugins |
| `integration-tests` | Ubuntu, macOS | `--integration --smoke --security`, setup, themes |

No job waits for another one, so that one run shows everything that is red.

`neovim-plugins` has the plugins at the commits in `lazy-lock.json`. Tests that need them are
skipped in the other jobs, so name a new file that needs them in its list. It has no language
servers and no treesitter parsers besides those of Neovim.

On macOS the tests run with the programs of the system. The GNU versions from Homebrew accept
options that these do not know, so they stay out of `PATH`.

`install-test-tools` installs eza, markdownlint and starship on macOS only. The checks that need one
of them are skipped in the Linux jobs of `test.yml`. The images of `e2e.yml` have starship, which
`install.sh` installs there, so its checks run in them.

`e2e.yml` runs `--stress --e2e` every night, and the tests of fixy, kitty and WezTerm with the
formatters and the terminals installed. `performance/performance_test.zsh` runs nowhere: its limits
are for a real Mac, not for a virtual one that is shared. `workflow_test_test.zsh` fails when any
other test file is in no job, or when one that needs the plugins is in no job that has them.
`smoke/code_quality_test.zsh` skips StyLua, shfmt, ruff and taplo here, because `lint.yml` runs them
in pinned versions.

Checks that need a program which no job has run only on a real machine. The summary at the end of
each run lists what it skipped. The largest groups:

- completion and diagnostics with a language server (`functional/lsp_completion_test.zsh`,
  `functional/nvim_lsp_attach_test.zsh`)
- latexmk (`unit/config/language_test.zsh`)

### Linting (`lint.yml`)

One job for each kind of file, and every job is blocking:

- the syntax of all shell scripts, each with its own shell (`test/lib/check_shell_syntax.zsh`), and
  that shfmt can read them, because fixy formats them with it
- the syntax of all Lua files, and their formatting with StyLua
- ruff for Python, and the tests of cortex
- taplo for TOML, markdownlint for Markdown, and a parser for YAML and JSON
- actionlint for the workflows
- ShellCheck for the scripts inside the workflows and for the few bash and sh scripts. It cannot
  read zsh, which most scripts are written in
- trailing whitespace, tabs and Windows line endings

### Security (`security.yml`)

Runs on every push and pull request, and weekly. gitleaks scans the whole history, because a secret
that a later commit deletes is published all the same. `.gitleaks.toml` has the rules of gitleaks
and one of its own, for values that are assigned to a key, a token, a secret or a password.
`.gitleaksignore` lists the findings in old commits that are no secrets.

### Release (`release.yml`)

Runs for a `v*` tag, or by hand. The version has to look like `v1.2.3` or `v1.2.3-rc.1`. The
archives hold the repository as `git archive` writes it, without the styleguide submodule, plus
`install.sh` in the root. GitHub writes the notes: the pull requests merged since the last release,
and a link to all commits. A version with a hyphen becomes a prerelease, which GitHub never shows as
the latest release. Started by hand, the workflow tags the commit that it packed.

### E2E (`e2e.yml`)

Runs `install.sh --core` in Docker images (Ubuntu, Arch) and on a macOS runner, checks the result
and runs the unit tests there, so we catch regressions that only surface on a clean machine. The
images also run the functional tests; a user with `sudo` runs the setup there. `bootstrap` starts
from an Ubuntu container with nothing but `git`, and runs as root without `sudo`. It checks that the
installed programs start, because `install.sh` goes on when a download or its checksum fails.
`nightly-tests` runs the stress and workflow tests on macOS with all Neovim plugins, and then the
tests of fixy and the terminals. It is skipped on a push; start the workflow by hand to run it
earlier. A pull request from a fork skips the images and macOS; the workflow says why.
`test-summary` accepts skipped jobs, but no failed or cancelled ones.

## Performance Optimizations

### Caching

- The e2e images use the GitHub Actions cache of BuildKit, with one scope per image. The nightly
  run ignores it, so that it tests the packages of that day.
- `neovim-plugins` caches the installed plugins under the hash of `plugins.lua` and
  `lazy-lock.json`. There are no `restore-keys`: nothing would update an older set.

### Concurrency Control

```yaml
concurrency:
  group: test-${{ github.ref }}
  cancel-in-progress: true
```

Prevents redundant runs.

## Lessons Learned

**Always set timeouts** - GitHub stops a job that hangs only after six hours. `workflows_test.zsh`
fails for a job without one.

```yaml
timeout-minutes: 20
```

**Matrix testing essential** - Ubuntu passed, macOS failed.

**Submodules need explicit clone** - The lint jobs do without, because they do not check the
styleguide.

```yaml
with:
  submodules: true
```

## Common Issues

**Homebrew slow**: Set `HOMEBREW_NO_AUTO_UPDATE=1`.

**Wrong directory**: Use `DOTFILES_DIR: ${{ github.workspace }}`.

## Monitoring

- Check status: Actions tab in GitHub
- Badges: `![Tests](../../workflows/test/badge.svg)`
- Logs: Click any workflow run
