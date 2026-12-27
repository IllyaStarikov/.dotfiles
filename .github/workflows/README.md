# GitHub Actions Workflows

CI/CD pipelines for testing, linting, security, and deployment.

## Workflow Files

- `e2e.yml` - End-to-end Docker matrix tests
- `license-year.yml` - Yearly pull request for the year in `LICENSE`
- `lint.yml` - Code quality checks
- `release.yml` - Automated releases
- `security.yml` - Secret scanning
- `test.yml` - Test suite execution

`../actions/` holds the steps that several jobs share: `setup-neovim` installs the Neovim release
named in `config/urls.json`, and `verify-setup` checks what `install.sh` left behind.

`test/unit/config/workflow_steps_test.zsh` runs the scripts of these jobs against fake commands.

## Action Pinning

Every action is pinned to a full commit SHA with its release tag in a trailing comment:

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
- `actions/github-script` v9: `require('@actions/github')` fails (ESM-only). Use the injected
  `getOctokit`, and never redeclare it with `const`/`let`.
- `anchore/scan-action` v6+ writes reports to a temp dir; read `steps.<id>.outputs.sarif`
  rather than a file in the workspace.
- `softprops/action-gh-release` v2.5+ creates the release as a draft and publishes it after
  the assets upload; with `generate_release_notes: true` a rerun replaces the notes, keeping
  `body_path` as the intro.

## Key Workflows

### Tests (`test.yml`)

Runs on every push/PR across multiple OS:

```yaml
matrix:
  os: [ubuntu-latest, macos-latest, macos-14]
```

- Unit, functional, integration tests
- < 5 minute execution
- Caches dependencies for speed

`neovim-plugins` is the one job with the Neovim plugins installed, at the commits in
`lazy-lock.json`. Tests that need them are skipped in the other jobs. It has no language servers
and no treesitter parsers besides those of Neovim.

### Linting (`lint.yml`)

Parallel checks for code quality:

- ShellCheck for shell scripts
- Stylua for Lua
- Ruff for Python
- Markdownlint for docs

### Security (`security.yml`)

Daily scans + every push:

- Gitleaks for secrets
- Dependency vulnerabilities
- SAST analysis

### E2E (`e2e.yml`)

Runs the dotfiles install + smoke tests inside Docker images (Ubuntu, Arch) and on a macOS
runner so we catch regressions that only surface on a clean machine. `bootstrap` starts from an
Ubuntu container with nothing but `sudo` and `git`.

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

**Always set timeouts** - Hung jobs consumed 1000+ minutes.

```yaml
timeout-minutes: 20
```

**Matrix testing essential** - Ubuntu passed, macOS failed.

**Cache aggressively** - 70% faster with proper caching.

**Submodules need explicit clone**:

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

Total CI time reduced from 15 to 5 minutes through optimization.
