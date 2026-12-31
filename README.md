# Akatheon Turbo

Runs only the tests a pull request can affect, with cryptographically signed receipts of what ran, what was skipped
and why.

Start in **shadow** mode: your full suite still runs, and the job summary shows what Akatheon Turbo would have skipped,
whether skipping it would have missed a failure, and about how long the test step would have taken (estimated from the
run's own timings). Switch a job to **enforce** when you trust what you see.

## Use

The recommended workflow: the action pinned to a release's commit, a read-only token, signed certificates, every test
in the merge queue, and one required check.

```yaml
name: tests
on:
  push:
    branches: [main]
  pull_request:
  merge_group:               # with a merge queue: every test runs there (backstop below)

permissions:
  contents: read             # Turbo needs no write access

jobs:
  certificates:              # keeps the certificates of main current
    if: github.event_name == 'push'
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      # ... install your project as you do today ...
      - uses: akatheon/turbo@82afc48b98c85e6f20ac7035802b7e631d7fa70d # v1.5.5
        with:
          mode: refresh
          command: python -m pytest -n 4 tests
          signing-key: ${{ secrets.AKATHEON_RECEIPT_KEY }}   # signs the certificates and receipts
          license-key: ${{ secrets.AKATHEON_CI_TOKEN }}      # private repositories only

  tests:
    if: github.event_name != 'push'
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      # ... install your project as you do today ...
      - uses: akatheon/turbo@82afc48b98c85e6f20ac7035802b7e631d7fa70d # v1.5.5
        with:
          mode: shadow       # then: enforce
          command: python -m pytest -n 4 tests
          public-key: <the public key the certificates job's summary shows>   # not a secret
          backstop: merge-queue                                # merge_group: every test runs
          license-key: ${{ secrets.AKATHEON_CI_TOKEN }}        # private repositories only

  tests-done:                # the one required status check
    needs: tests
    if: always() && github.event_name != 'push'
    runs-on: ubuntu-24.04
    steps:
      - run: test "${{ needs.tests.result }}" = success
```

- **Pinning.** A full commit SHA never moves; each release's notes give it (and see "Pinning and verifying a release"
  below). To follow every 1.x release instead, use the moving tag:
  ```yaml
      - uses: akatheon/turbo@v1
  ```
- **Signed certificates, and who holds which key.** Signing is optional: a public repository needs no key and no secret,
  and a private one starts with one secret, `AKATHEON_CI_TOKEN`. To sign, make a key once (`openssl rand -hex 32`) and
  store it as the secret `AKATHEON_RECEIPT_KEY`. Only the certificates job, which runs on pushes to main, holds it. Its
  summary prints the key's public half, which goes in the pull request job's `public-key`: that is not a secret, so pull
  requests from forks check it too, and no pull request job holds anything that can sign certificates. Certificates the
  key did not sign, or that changed after, are not read, and every test runs. Each pull request job signs its own
  receipt with a key made for that run alone and held in memory, and the receipt carries that key's public half, so it
  can be checked on its own.
- **Merge queue.** With `merge_group` and `backstop: merge-queue`, every test runs on the merge queue's run, as the last
  check before a merge; pull requests still run the selection.
- **One required check.** Require `tests-done` in the branch rule: its name never changes, whatever the jobs before it
  (a matrix, or `plan`'s shards below).
- **Turning it off.** `AKATHEON_TURBO_OFF=1` turns Turbo off without editing workflows. Add
  `env: AKATHEON_TURBO_OFF: ${{ vars.AKATHEON_TURBO_OFF }}` once to each workflow; the organisation variable is then the
  switch. With it set, nothing is downloaded, your test command runs as written, and `plan` answers every shard.
- **Dependency changes.** A change to a Python dependency manifest or lockfile (`requirements*.txt`, `pyproject.toml`,
  `setup.py`, `setup.cfg`, `Pipfile`, `uv.lock`, `poetry.lock`, `pdm.lock`) runs every test (a `pyproject.toml` change
  confined to the package's own version runs the tests that read the version). In a Vitest or Jest suite, a
  `package-lock.json` change runs only the tests that loaded a changed package, and every test when the change reaches
  a package the test runner itself loads (Vitest, Vite, esbuild, Jest, TypeScript, Babel). A `package.json` change
  runs every test that read the file, which in a Vitest suite is every test, so a dependency bump that edits
  `package.json` runs every test.

The first `refresh` on main records certificates for every test; later ones update only what each merge touched.
Upgrading from 1.5.4: nothing to change, and nothing is recorded again. From 1.5.0 to 1.5.3: nothing to change. Pull
requests go on selecting from the certificates there are, and main's next `refresh` records a pytest, Vitest or Jest suite
again, once, in full (see the release notes of 1.5.4). Coming from 1.5.2 or earlier, a repository with accents or other special characters in file
names runs every test on pull requests until then. Upgrading from 1.4.x or earlier: nothing to change. 1.5 writes certificates in a new format, which
names the suite:
certificates an earlier Turbo recorded are not read, so pull requests run every test, and say so, until main's next
`refresh` records the suite again (once, in full, and as long as a first recording takes). That refresh keeps the
earlier certificates beside the new ones as `certs.earlier.json`, scrubbed as every certificate Turbo writes is.
Rolling back to 1.4.4 works the same way in reverse (1.4.4 does not read 1.5's certificates). From 1.4.0: cache entries
1.4.0 saved for older commits keep the hashes of environment values it recorded (below, "What it downloads and what it
sends") until GitHub evicts them (7 days unused), or delete them now with `gh cache delete --all --repo OWNER/REPO`.
From 1.3.1 or 1.2: since 1.3.2 the cache key names the suite, so entries those versions saved are never restored;
GitHub evicts them after 7 days unused. Fixed along the way, with nothing to change: since 1.4.3 a Vitest or Jest
command that names its config in two words (`vitest --config vitest.config.mjs --run`, `jest -c jest.config.js`) works
as written, and since 1.4.4 a Jest or Vitest command that writes its own results file (`--outputFile`) no longer fails
pull request jobs with every test passing.
Recording sets up your session, package and module fixtures once per recording process, so a fixture that builds a
wheel or starts a server runs once per process, not once per test. When your command uses `-n` (pytest-xdist), each
recording process is one of xdist's workers, as your CI's are: its worker name and the `workerinput` xdist's controller
gives a worker (your plugins' `pytest_configure_node` included), so your conftest's guards and per-worker setup for
parallel workers still hold, and as many recording processes run as your command's `-n` asks (at most one per CPU;
`record-processes` sets another number). A command without `-n` recorded in several processes gives each its own
pytest-django test database. A test that cannot be recorded alongside others is recorded again on its own.
Certificates live in GitHub's Actions cache, one set per suite: the certificates folder, the runner's OS and
architecture, the `suite` input and your test command's own arguments name it, leaving out the options that only split
or parallelise a run (`--splits`, `--group`, `--num-shards`, `--shard-id`, `-n`, `--dist`). So the refresh, the plan and
every shard of one suite share certificates, and a second suite in the same repository keeps its own. A pull request
whose base has none (GitHub evicts cache entries unused for 7 days) runs the full suite and says so. A `certs.json`
committed in the repository is never read.

In a matrix of Python versions, give each version its own `suite` (for example `suite: py${{ matrix.python }}`) in its
refresh and its test jobs. Certificates recorded under one Python version select nothing under another: every test
runs, and the summary says so. Recording needs Python 3.12 or later, so a lane on 3.10 or 3.11 always runs every test.

## Inputs

| input | default | |
|---|---|---|
| `mode` | `shadow` | `shadow`, `enforce`, `record`, `refresh` or `plan` (below) |
| `command` | (required) | your test command, as you run it today: one command. Put everything else (`npm ci`, a build, `export`) in `run:` steps of their own. Several commands here run as written, every test, with a notice (below) |
| `working-directory` | | the folder the command runs in, from the workspace, as a `run:` step's `working-directory` (a `uses:` step cannot take GitHub's own key, and a job's `defaults.run.working-directory` does not reach it); the same in the suite's refresh, record, plan and test jobs. The other inputs' paths stay named from the repository's top level |
| `file-mode` | | `record` and `refresh`: test files to record whole, in one process, one per line (rarely needed: shared fixtures are set up once already) |
| `record-processes` | | `record` and `refresh` (pytest): how many recording processes run at once (default: one per CPU the job may use, never more than your command's own `-n N`) |
| `certs-dir` | `.akatheon-ci` | where certificates live on the runner |
| `suite` | | a name for this suite's certificates, the same in its refresh, plan and test jobs: one per Python version in a matrix, or one per suite when a repository has several |
| `base` | | override the revision the certificates describe |
| `signing-key` | | a private signing seed (64 hex characters) from a secret, to sign receipts with your own key; with `refresh` or `record` it also signs the certificates |
| `public-key` | | the public key of your `signing-key` (64 hex characters; the refresh job's summary shows it): certificates it did not sign, or that changed after, are not read and every test runs. It is not a secret, so pull requests from forks check it too |
| `license-key` | | your Akatheon Turbo key, from a secret; public repositories need none |
| `telemetry` | `on` | with a key: the run's numeric summary goes to Akatheon (below); `off` sends nothing (Enterprise keys; with Team and Growth keys it stays on) |
| `job-key` | | in a matrix workflow, `${{ toJSON(matrix) }}`, so each matrix job's summary counts once |
| `backstop` | `none` | `merge-queue`: on the merge queue's run (`merge_group`), every test runs, as the last check before a merge; pull requests still run the selection |
| `shards` | | `plan`: how many shard jobs the suite runs in today (default: pytest-split's `--splits N` or pytest-shard's `--num-shards N` in the command) |
| `one-job-max` | | `plan`: one job runs the selection when it holds at most this many tests (default: when it fits one shard's share, by pytest-split's `.test_durations` where you keep them, else by count) |
| `bins` | | sharded test jobs: the plan's `bins` output; each job runs its bin of the selection, by file, and a job that cannot select runs every test, unsplit (default: pytest-split's groups) |
| `bin` | | sharded test jobs with `bins`: this job's bin, `${{ matrix.bin }}` (default: the command's `--group` less one) |
| `setup-seconds` | `90` | `plan`: the seconds a test job spends before its first test (checkout, install); the plan picks the number of jobs billed the fewest runner minutes that ends no later than today |
| `runner-rate` | | `plan`: the price of one billed runner minute, to show the plan's estimate in money in the summary |
| `always-run` | | test files or test IDs, one per line, that run on every pull request (`*` and `**` as in paths) |
| `always-run-touching` | | file patterns, one per line (`auth/**`): every test that read, loaded or ran a matching file runs on every pull request |
| `full-suite-on` | `codeowners` | what else runs every test: `codeowners` (a change to CODEOWNERS), file patterns one per line, or `none`. A change to the running workflow, or to a Python dependency manifest or lockfile, always runs every test (npm: see "Dependency changes" above) |
| `test-removal` | `report` | `report`: the receipt lists the tests a change removes; `fail`: the job also fails when a change removes tests |
| `security` | `off` | `shadow`: TurboSec checks the change before the tests and reports; `enforce`: a high finding fails the step before any test runs (below) |

Outputs: `selected`, `known` (tests with certificates) and `receipt` (the signed receipt's path); with `plan`, also
`matrix`, `bins`, `fits-one-job`, `skip`, `basis`, `jobs` (how many test jobs the matrix starts) and `billed-minutes`
(the runner minutes the plan and its jobs are estimated to bill, where test times are known).
With `security`, also `security-verdict` (`passed`, `failed`, `error` or `skipped`), `security-high`, `security-sarif`
(the SARIF log's path) and `security-summary` (the signed summary's path).

## Your team's rules

Rules you set beside what a change selects. They only ever add tests.
- `always-run`: tests that run on every pull request, such as a smoke or contract test.
- `always-run-touching`: an area you want covered on every pull request (`auth/**`, `billing/**`): every test that read,
  loaded or ran a file there runs.
- `full-suite-on`: by default a change to CODEOWNERS (in any of its three places) runs every test; list file patterns to
  add your own, or `none`.
- The receipt and the job summary say how many tests each rule added. They also list the tests a change removes (a
  deleted test file's tests, and tests pytest no longer collects from a file it still collects); with
  `test-removal: fail` the job fails when there are any.

## Pre-test security checks: `security`

Since 1.5.2, with `security: shadow` or `security: enforce`, TurboSec checks what a change brings in before this step
runs any test, on the runner, with no model and no network call:
- **packages a lockfile adds** (npm, pnpm, Yarn, uv, Poetry, Pipenv, `requirements*.txt` and the files it takes in with
  `-r`, Cargo): a name one letter from a popular package of the same registry, a popular name with an affix added, a name
  popular only on another registry, an install script, a source outside the registry; an entry that installs another
  package's archive, or moves to another host, under a name you already use; a package index the change adds; a lockfile
  that cannot be read;
- **agent and MCP configuration**: servers run from an unpinned package, over plain HTTP or a tunnel, a secret written
  into the file, hooks that download and run;
- **secrets** in the lines the change adds, and key files that hold a private key;
- **CI workflows**: text an outsider writes (a title, a branch name, a comment) that reaches a script, followed through
  environment variables, outputs, reusable workflows and the repository's own actions; a workflow with the project's own
  rights (`pull_request_target`, a comment, a finished run) that runs a pull request's code; actions not pinned to a
  commit; write-all or inherited tokens;
- **binaries** the change adds: PIE, RELRO, a non-executable stack, stack protection, CET or BTI, and 16 KB segment
  alignment (Android).

The change is the pull request's (from its base commit), the merge queue group's, or a push's (from the commit before);
a run with no such change (a new branch, a manual run) checks nothing and says so. `shadow` reports in the job summary,
as warnings on the lines, and in the outputs, and never changes the job. `enforce` fails the step on a high finding
before any test runs; it needs a licensed run (a valid key, or a public repository), and otherwise reports as `shadow`.
The step runs where your workflow puts it: what an earlier step installed has already run its install scripts.

A change is judged by what it brings in: a finding that was already in a file the change edits is listed as a note and
blocks nothing. A file is judged under every name a symbolic link gives it. A file the check cannot finish reading is
itself a high finding (`not-checked`), and so is a change it cannot finish within two minutes, so one odd file cannot
switch the check off. What lies outside the change (a base commit that cannot be fetched) never fails the job in either
mode: the summary says so and the tests run. These are checks of names, sources and shapes: they do not read what a
package's code does.

A finding your team has looked at and accepts goes in `.github/turbosec-allow.txt`, one per line: `package NAME` (a
lockfile finding about that package; one about several needs each of them listed), `rule ID` (every finding of a rule) or
`path PATH` (every finding in that file, or in that folder); `#` starts a comment. The file is read at the change's base
only, so a pull request cannot accept its own findings: an accepted finding is still listed, as a note that says so, and
no longer fails `enforce`.

Findings name a rule, a file and a line in fixed words, never the text they matched. Each run writes a SARIF 2.1.0 log
(`security-sarif`), for GitHub code scanning:

```yaml
      - uses: akatheon/turbo@v1
        id: turbo
        with:
          command: python -m pytest tests
          security: shadow
      - uses: github/codeql-action/upload-sarif@v4
        if: always() && steps.turbo.outputs.security-sarif != ''
        with:
          sarif_file: ${{ steps.turbo.outputs.security-sarif }}
```

(`upload-sarif` needs `security-events: write`.) Each run also writes a verification summary of the checked commit
(`security-summary`): an in-toto statement (SLSA verification summary v1) in a DSSE envelope, signed with the receipt's
key, which says whether the commit passed and whether the verdict was enforced. The check's only other process is
`git`, on your repository, with the licence key, the signing key and the job's token removed from its environment.

## Sharded jobs: `plan`

A suite split across shard jobs (pytest-split, pytest-shard) can ask Turbo first how many jobs a pull request needs. The
plan job installs nothing and runs no test. It answers with one job when the selection fits one shard's share, every
shard otherwise (and on every path where it cannot tell), and `skip: true` when nothing is selected, every collected
test has a certificate, and the change touches no test file, conftest or pytest setting. Without pytest-split's
`.test_durations` it sizes by the test times the certificates recorded. The plan's certificates do not depend on the
Python version, so it can run before `actions/setup-python`; in a Python matrix, give it the same `suite` as the lane
whose shards it sizes.

When the selection does not fit one job, the plan packs its test files, longest first by the recorded durations, and
chooses the number of jobs by what the runner bills: each job is billed by the started minute and pays its setup
(`setup-seconds`) again. It takes the number of jobs billed the fewest minutes whose longest job ends no later than one
shard does today (never more jobs than shards; a tie goes to fewer jobs), and gives the packing as `bins`. The summary
shows the estimate against every shard today. Pass it to every test job with that job's `bin`: each job runs the selected tests of its own
files, and pytest-split's options are taken out of its command. A test file the plan did not see (new in the pull
request) has its bin by a hash of its path, the same in every job. A job that cannot select (no certificates, a
refusal) runs every test, unsplit, so no test is left to a job that did not run it. Without `bins` the jobs keep
pytest-split's groups as before. `AKCI_14_BINS=0` on the plan job turns the packing off. A packing of many files
travels compressed (the file map's JSON, zlib, base64), and one too long for a single environment variable even then
(over 120,000 bytes; Linux refuses one over 131,072) keeps pytest-split's groups, and the plan's `basis` says so.

```yaml
jobs:
  plan:
    if: github.event_name == 'pull_request'
    runs-on: ubuntu-24.04
    outputs:
      matrix: ${{ steps.plan.outputs.matrix }}
      bins: ${{ steps.plan.outputs.bins }}
      skip: ${{ steps.plan.outputs.skip }}
    steps:
      - uses: actions/checkout@v4
      - id: plan
        uses: akatheon/turbo@v1
        with:
          mode: plan
          command: python -m pytest --splits 4 --group 1 tests
          license-key: ${{ secrets.AKATHEON_CI_TOKEN }}   # private repositories only

  tests:
    needs: plan
    if: needs.plan.outputs.skip != 'true'
    strategy:
      matrix: ${{ fromJSON(needs.plan.outputs.matrix) }}
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      # ... install your project as you do today ...
      - uses: akatheon/turbo@v1
        with:
          mode: enforce
          command: python -m pytest --splits ${{ matrix.splits }} --group ${{ matrix.group }} tests
          bins: ${{ needs.plan.outputs.bins }}
          bin: ${{ matrix.bin }}
          job-key: ${{ toJSON(matrix) }}
          license-key: ${{ secrets.AKATHEON_CI_TOKEN }}

  tests-done:        # make this the required status check: the shard jobs' names change with the plan
    needs: [plan, tests]
    if: always() && github.event_name == 'pull_request'
    runs-on: ubuntu-24.04
    steps:
      - run: |
          test "${{ needs.plan.result }}" = success
          test "${{ needs.tests.result }}" = success || test "${{ needs.tests.result }}" = skipped
```

A branch rule that requires each shard job by name ("tests (1)", "tests (2)", ...) waits forever for shards the plan
did not run. Require one job that needs them all, as `tests-done` above.

A shard job that cannot run the selection while others may (no certificates in that job, a failed fetch of their
commit) runs every test, without its split, and says so: another shard's share of the selection is not its share of
the whole suite, so a selected test could otherwise run in neither.

## What it selects, and the strict switch

Turbo runs the tests whose recorded inputs a change can reach: the executed code structure, configuration files, data
fixtures, environment keys, and child processes each test depends on. A test none of whose inputs a change reaches is
skipped; when Turbo cannot tell, the test runs.

For diagnostics, set `AKATHEON_STRICT_MODE: 1` in the step's `env`: every narrowing is turned off and each test file with
a selected test runs whole, so a run never selects fewer tests than the default.

## Compatibility

- **Self-Serve GA Today:** pytest on Python 3.12 or later, and Vitest or Jest on Node 22 or later, on Linux x86_64
  GitHub Actions runners (checked on Ubuntu 22.04 and 24.04). A lane on Python 3.10 or 3.11 runs every test, safely.
- A job in a container (`container:`) needs `bash`, `git` and `curl` in its image, and glibc 2.34 or later (Ubuntu 22.04,
  Debian 12, RHEL 9, Amazon Linux 2023 or newer). On an older system, and on Alpine, your command runs as written, every
  test, and the summary says why.
- **Guided Design-Partner Preview (CLI):** Playwright, Rust, Go, Ruby RSpec, CircleCI, Buildkite, and Mobile CI
  Gatekeeper, with Akatheon's help ([turbo.akatheon.com](https://turbo.akatheon.com)).
- `actions/checkout`'s default one-commit checkout is enough: the action fetches the commit its certificates describe
  from `origin`, and runs the full suite (saying so in the summary) if it cannot.
- A pytest config in a subfolder (for example `backend/pytest.ini`, with the command run from the repository root, as
  `python -m pytest backend/tests` or `python -m pytest -c backend/pytest.ini backend/tests`): Turbo names the tests from
  the repository root by adding `--rootdir` to the command when it has none; the config's own folder still decides what
  its paths mean.
- A test step that runs in a package folder: Vitest, Jest and pytest record and select there. The folder is read from
  the `working-directory` input, one leading `cd <folder> &&` in the command, a step that starts below the top level, or
  one package manager's one-package form (`pnpm --filter <package>`, `pnpm -C <folder>`, `yarn --cwd <folder>`,
  `yarn workspace <package>`, `npm --prefix <folder>`, `npm -w <package>`). Package scripts come from the package.json
  nearest the folder, and every path in certificates, receipts and the other inputs is named from the repository's top
  level. pytest runs in the folder as your workflow runs it, with the root, config and `testpaths` its own config gives
  it, so tests that open files by paths relative to the folder find them and your options see the test names they
  always did; Turbo names tests and files from the top level. Go, RSpec and Playwright in a package folder, and a
  command there that is not a test runner's own (a script, a make target), run every test and keep no certificates,
  and a notice says why.
- A `command` of several commands, or with shell syntax (a second line, `&&`, `|`, `;`, `>`), runs as written through
  `bash -eo pipefail`, GitHub's own `shell: bash`: every test runs, the step fails at the first command that fails, no
  certificates are kept, and a notice says why. Turbo selects for one command, which may stand on several lines (a `\` at
  a line's end, comments, option lines that start with `-`), or follow one `cd <folder> &&`.
- Forms Turbo does not follow run as written, with every test, and a notice names the form: a command for every package
  (`pnpm -r`, `npm --workspaces`), a package pattern or more than one package, a shell form beyond one leading `cd`, and
  a form two versions of a package manager read differently (pnpm 9 and 10 read `pnpm test -- <words>` and
  `pnpm test -t <name>` differently: name your pnpm in package.json's `packageManager`, or write
  `pnpm run test <words>`), `npm --prefix <folder> exec`, which runs in the step's own folder, and a program after
  pnpm's folder flag or filter (`pnpm --filter web vitest`, which runs nothing: write `pnpm --filter web exec vitest`).
- `--` in your command is read as your package manager hands it on and as the runner reads it. npm, `npm exec` and Yarn 1
  strip the first `--` and read the options before it as their own (Turbo then runs the command as written, saying so);
  pnpm's `run`, a script or program named directly, `pnpm exec`, `npx`, pnpm 10's `test` and Yarn 2 or later hand it to
  the runner. Vitest then ignores every word after it, and so does Turbo, saying so; Jest reads them as test
  path patterns, which Turbo does not follow (the step runs as written). Since 1.4.4 a recording's certificates name the
  runner words it ran, and a pull request whose command reads to other words runs every test.
- pytest-dependency: a test file whose tests declare `depends=` is recorded whole, in its own order, and a pull request
  job keeps your command's paths and runs each selected test's prerequisites with it. Not followed: a prerequisite named
  at run time through a helper module, a conftest.py fixture or a plugin, or a test of another file named at run time;
  the dependent test then skips when its prerequisite is not selected, as in your own run when it is missing.
- Django with pytest-django: the recording keeps the options your addopts give to set up the tests (such as `--ds`),
  gives each recording process its own test database as your pytest-xdist workers have, and pull request jobs keep
  pytest-django's order (database tests, then transactional ones, then the rest).
- Vitest: Turbo records what each test file runs through Vitest's coverage package. When the project has none, the
  recording installs the one matching your Vitest into the runner's temp folder (your package.json and lockfile are not
  touched; npm, pnpm and Yarn classic layouts), which needs the npm registry; to skip that download, add it yourself
  (`npm install --save-dev @vitest/coverage-v8@<your vitest version>`). When it cannot be installed (no network, a
  registry that refuses), the refresh still passes, says why, and those test files run on every pull request. Jest
  needs nothing more. Yarn Plug'n'Play (no `node_modules` folder) is not recorded yet: the refresh says so and passes,
  and every test runs; `nodeLinker: node-modules` in `.yarnrc.yml` gives Turbo certificates.
- A recording in which no test file runs a single test (a config that does not load, a missing setup file) passes, as
  before, and since 1.4.3 its summary says so and quotes the runner: those files run on every pull request until their
  tests can run in the recording. A refresh in which Vitest or Jest lists no test file fails and quotes the runner.
- Self-hosted runners: the action restores and saves certificates with `actions/cache` v5, which runs on Node 24 and
  needs GitHub Actions runner 2.327.1 or later. GitHub-hosted runners already qualify.

## Licence keys

- **Public repositories:** free, in every mode, with no key. Public means GitHub says so: without a valid key, the
  action asks GitHub's API about the repository before the tests (with the job's own token), and if GitHub cannot be
  reached the run counts as private.
- **Private repositories:** a key from [turbo.akatheon.com](https://turbo.akatheon.com), stored as the secret
  `AKATHEON_CI_TOKEN`. A trial key runs `shadow`, `record` and `refresh` (a trial's `enforce` runs as `shadow`); Team,
  Growth and Enterprise keys run everything. An upgrade or a renewal takes effect without changing the secret.
- **Without a valid key** (none, expired, another organization's, or a subscription that ended), every test runs and the
  job summary says why. The job's result is always your tests' result: Turbo never fails a build over its licence.

## What it downloads and what it sends

The action downloads one release archive from `dl.akatheon.com`, pinned by SHA-256 in `run.sh`, and runs nothing that
does not match. When the archive cannot be downloaded or does not match, none of it runs: your test command runs as
written, every test, and the job summary says why. Akatheon never blocks a build. To keep even that download inside
your network, mirror the archive and set `AKATHEON_TURBO_URL` to it in the step's `env` (an `https://` address, or a
file on the runner); the SHA-256 check still applies. A Vitest project with no `@vitest/coverage-v8` also has the
recording fetch that one package from the npm registry your project and runner are configured for. The `security` check
opens no connection; on a shallow checkout it fetches the change's base commit from your repository's own remote, as
the selection does. Zero source code, secrets, test names, or logs ever leave your runner (the optional numeric receipt
summary is turned off with `telemetry: off`, which an Enterprise key allows). Certificates stay in your repository's
Actions cache, and receipts on the runner and in your job's summary.

The licence key is checked on the runner, against Akatheon's public key, with no network call. With a valid key, and
unless `telemetry` is `off`, the action makes two calls to `turbo.akatheon.com`, each authenticated with that key
(Akatheon's own credential), limited to 5 seconds and never able to fail the job. Before the tests, it asks about the
subscription without waiting for the answer: the tests start when they are ready, and an answer that comes later applies
at the end of the run (a cancellation) or on the next run (an upgrade). After the tests, it sends the run's numeric
summary:
- test counts and seconds;
- the commit and the receipt's SHA-256 and signature;
- GitHub's numeric repository ID, run ID and pull request number, and a hash of the job's name (and of `job-key`);
- the same numbers in a canonical form, signed with the receipt's key, so they can be checked without the receipt.

What certificates keep of your environment: the names of the variables each test read, and, for what code reads while
modules are imported, a short hash of the value only for runtime flags (`PYTHONHASHSEED`, `PYTHONPATH`,
`PYTHONWARNINGS`, `TZ`, `LANG`, `LC_*`, `PYTEST_*`, `CI`, `NODE_ENV`, `FORCE_COLOR`, `NO_COLOR`), and `set` for every
other variable, whatever its name (since 1.4.1). A listed flag whose value holds a URL with a user part, a key, a
token, a password or a secret is `set` too. The services check keeps a digest of each service setting (`DATABASE_URL`,
`REDIS_HOST`, ...): for a URL, of its address alone (scheme, host, port and database name; never its user part, query
or parameters), and never of a variable whose name holds a secret's word.

Without a key, or with `telemetry: off`, nothing is sent to Akatheon. Model API keys (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`,
`GOOGLE_API_KEY`, `AZURE_API_KEY`), the licence key and the signing key are removed from the test processes it starts,
so a run never bills a model. Since 1.3.2 the licence key, the signing key and the job's GitHub token are also out of
every process environment a test can read, its parents' included, and since 1.3.3 the receipt key is held in memory
only, never written to disk, and no request to Akatheon is in flight while tests run. Turbo refuses to run on `pull_request_target` when
the checkout is not the base commit: that event runs with your repository's secrets and cache, so a pull request's own
code must not run there. Use `pull_request`.

## Pinning and verifying a release

From 1.3.3 on, each release is a GitHub Release, immutable once published: its tag and its assets can never change, and
GitHub attests them. For a reference that can never move, pin the release's full commit SHA, which its release notes
give:

```yaml
      - uses: akatheon/turbo@82afc48b98c85e6f20ac7035802b7e631d7fa70d # v1.5.5
```

`v1` moves to each 1.x release, and `v1.5` to each 1.5.x release, only after that release has passed Akatheon's release
checks and a live check on GitHub's runners; only a repository administrator can move them, and a release's own tag
(`v1.5.5`) can never move or be deleted. Each release also carries the archive `run.sh` downloads, its `SHA256SUMS`, and
a statement, signed by this repository's release workflow, that this archive (built by Akatheon) is the release's
(`*.intoto.jsonl`). To check an archive you downloaded:

```sh
gh release verify-asset v1.5.5 akatheon-turbo-1.5.5-linux-x86_64.tar.gz --repo Akatheon/turbo
gh attestation verify akatheon-turbo-1.5.5-linux-x86_64.tar.gz --repo Akatheon/turbo \
  --predicate-type https://akatheon.com/attestations/turbo-release/v1
```

## Security

Report a vulnerability privately: GitHub's [private vulnerability reporting](https://github.com/Akatheon/turbo/security/advisories/new)
on this repository, or security@akatheon.com. See [SECURITY.md](SECURITY.md).

## See it run

Public forks with Akatheon Turbo beside their full suites, each with demo pull requests:
[akatheon-labs/fastapi](https://github.com/akatheon-labs/fastapi) and
[akatheon-labs/transformers](https://github.com/akatheon-labs/transformers).

## Licence

Proprietary: see [LICENSE](LICENSE). You may run it in your CI during an authorized evaluation, on Akatheon's free
tier for open-source projects, or with a paid subscription. The licence also lets you inspect the release archive for
your own security review (checksums, attestations, scanners, an SBOM), keep an internal mirror of it for your own
runners (`AKATHEON_TURBO_URL`), and publicly report a reproducible missed failure on a public open-source repository.
Patent pending.

Copyright (c) 2026 Beaverise Inc. ("Akatheon").
