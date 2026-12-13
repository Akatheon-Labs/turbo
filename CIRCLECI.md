# Akatheon Turbo on CircleCI (including air-gapped runners)

`run-circleci.sh` runs the same step as the GitHub Action, on CircleCI. It needs no network: the release archive is
installed beforehand, and the licence key is checked offline.

## What you need

- **The release archive.** Bake it into your job's image, or keep it in a cache or workspace your jobs restore. Point
  `AKATHEON_TURBO_ARCHIVE` at it. The archive is copied, never downloaded, and checked against the SHA-256 pinned in
  `run.sh`. If it is missing or does not match, your test command runs as written (every test), and the summary says
  why.
- **`run.sh` and `run-circleci.sh`** from this repository, at the release you pin.
- **A licence key** in a CircleCI context, as `AKCI_LICENSE_KEY`. Off GitHub, every repository counts as private, so a
  key is needed.

## A sample configuration

Record on your main branch, and select on pull requests from main's latest certificates.

```yaml
version: 2.1
jobs:
  tests:
    docker:
      - image: your-image-with-the-archive   # holds /opt/akatheon/turbo.tar.gz, run.sh, run-circleci.sh
      - image: pgvector/pgvector:pg16        # your services, as today
    steps:
      - checkout
      - run: bundle install && bundle exec rake db:create db:schema:load   # your setup, as today
      - restore_cache:
          keys:
            - akatheon-turbo-main-   # newest certificates recorded on main
      - run:
          name: Tests (Akatheon Turbo)
          no_output_timeout: 60m
          environment:
            AKATHEON_TURBO_ARCHIVE: /opt/akatheon/turbo.tar.gz
            AKCI_COMMAND: bundle exec rspec
            AKCI_OUT_DIR: /tmp/akatheon-turbo
          command: |
            if [ "$CIRCLE_BRANCH" = main ]; then export AKCI_MODE=refresh; else export AKCI_MODE=enforce; fi
            bash /opt/akatheon/run-circleci.sh
      - save_cache:
          key: akatheon-turbo-{{ .Branch }}-{{ .Revision }}
          paths: [.akatheon-ci]
      - store_artifacts:
          path: /tmp/akatheon-turbo
workflows:
  main:
    jobs:
      - tests:
          context: akatheon-turbo   # holds AKCI_LICENSE_KEY
```

The first run on main records every test (`AKCI_MODE=record`, or a refresh with no certificates). Each later run on main
refreshes them. A pull request restores main's newest certificates and runs only the tests its change can reach. What
did not pass when recorded, and every test the certificates do not know, runs too.

## How it maps CircleCI to the step

- It removes every GitHub variable, so the step makes no call to GitHub.
- It writes the summary and the outputs to files in `AKCI_OUT_DIR` (keep them with `store_artifacts`).
- It sets `RUNNER_OS=Linux` and `RUNNER_ARCH=X64`, GitHub's values: the same command's certificates mean the same tests
  on either system.
- It takes the repository owner from `CIRCLE_PROJECT_USERNAME` when no git remote names it.
- A job whose `working_directory` is a package folder below the repository's top level (or a command that starts with
  `cd <folder> &&`): Vitest and Jest record and select there, every path named from the top level, as on GitHub (1.5).
  Other lanes there run every test.
- It prints a line every `AKCI_HEARTBEAT_S` seconds (default 300), so a long recording is not killed by
  `no_output_timeout`.
- With `CIRCLECI=true` (CircleCI sets it), the running CI definition is `.circleci/config.yml`: a change to it runs every
  test.

The base of a pull request is never taken from CircleCI. The step selects against the commit its certificates describe,
and the cache keys above only choose which certificates come back.

## Know before you turn it on

- **Secrets reach every step of a job.** A CircleCI context applies to the whole job, so `AKCI_LICENSE_KEY` is visible
  to your setup steps too (dependency installs run the pull request's code). Keep **"Pass secrets to builds from forked
  pull requests" off**, and keep the key out of `BASH_ENV`.
- **No plan mode yet, and no parallel nodes.** Run the Turbo step with `parallelism: 1`, or in a job of its own. Plan
  mode (packing a selection into fewer jobs) is GitHub-only for now.
- **Certificates do not move between systems freely.** The environment the services ran in is part of each
  certificate (service settings, the runner's image), so certificates recorded on GitHub and used on CircleCI, or the
  other way round, select every test that talks to a local service once. Record on the system that selects.
- **Telemetry.** With no network, the step's calls to Akatheon fail fast and never change your result.

## Checked on

An air-gapped run (a Docker network with no route out) of a Rails app's test sample, through both launchers on the
same archive: both recorded every example, and on the same one-method change both selected the same 20 of 271
examples.
