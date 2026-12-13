#!/usr/bin/env bash
# Akatheon Turbo on CircleCI, including air-gapped runners: maps CircleCI's environment to the step's, then runs run.sh
# beside this script (one pinned archive, one set of fallback rules).
# Copyright (c) 2026 Beaverise Inc. ("Akatheon"). All rights reserved. Patent Pending - U.S. Provisional App. No. 64/178,842.
# Use is governed by LICENSE.
#
# Inputs: the step's own (AKCI_MODE record|refresh|enforce|shadow, AKCI_COMMAND, AKCI_CERTS_DIR, AKCI_LICENSE_KEY from a
# CircleCI context, AKCI_BASE only to assert the commit the certificates describe), plus:
#   AKATHEON_TURBO_ARCHIVE  the release archive installed beforehand (a path; copied, never downloaded: air-gapped)
#   AKCI_OUT_DIR            where the summary (summary.md) and the outputs (outputs.env) go, for store_artifacts
#                           (default: a new folder under $TMPDIR, printed)
#   AKCI_HEARTBEAT_S        a line every this many seconds while the step runs (default 300): a recording can be quiet
#                           for longer than CircleCI's no_output_timeout
# What it sets for the step:
#   - no GitHub variable (GITHUB_ACTIONS, GITHUB_REPOSITORY, the event, the workflow reference, a GitHub token): the
#     step makes no call to GitHub, and the repository counts as private, so a licence key is needed (checked offline);
#   - RUNNER_OS=Linux and RUNNER_ARCH=X64, GitHub's values: the suite's identity and the environment's seal are the same
#     as on GitHub, so the same command's certificates mean the same tests on either system;
#   - the repository owner from CIRCLE_PROJECT_USERNAME when no git remote names it;
#   - CIRCLECI=true is left as CircleCI sets it: the running CI definition is then .circleci/config.yml.
# The base for a pull request is never taken from CircleCI: the step selects against the commit its certificates
# describe (their own record), and CircleCI's base revision only chooses which certificates restore_cache brings.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
RUN_SH=${AKCI_RUN_SH:-$HERE/run.sh}
OUT=${AKCI_OUT_DIR:-}
if [ -z "$OUT" ]; then
  OUT=$(mktemp -d "${TMPDIR:-/tmp}/akatheon-turbo-out.XXXXXX")
else
  mkdir -p "$OUT"
fi
chmod 700 "$OUT" 2>/dev/null || true
echo "Akatheon Turbo: summary and outputs in $OUT"
unset GITHUB_ACTIONS GITHUB_REPOSITORY GITHUB_REPOSITORY_ID GITHUB_EVENT_PATH GITHUB_EVENT_NAME GITHUB_WORKFLOW_REF GITHUB_SHA \
  GITHUB_RUN_ID GITHUB_RUN_ATTEMPT GITHUB_JOB AKCI_GITHUB_TOKEN
export GITHUB_OUTPUT="$OUT/outputs.env" GITHUB_STEP_SUMMARY="$OUT/summary.md"
: > "$GITHUB_OUTPUT"
: > "$GITHUB_STEP_SUMMARY"
RT=$(mktemp -d "${TMPDIR:-/tmp}/akatheon-turbo-rt.XXXXXX")
export RUNNER_TEMP="$RT" RUNNER_OS=Linux RUNNER_ARCH=X64
if [ -z "${GITHUB_REPOSITORY_OWNER:-}" ] && [ -n "${CIRCLE_PROJECT_USERNAME:-}" ]; then
  GITHUB_REPOSITORY_OWNER=$(printf '%s' "$CIRCLE_PROJECT_USERNAME" | tr '[:upper:]' '[:lower:]')
  export GITHUB_REPOSITORY_OWNER
fi
if [ -n "${AKATHEON_TURBO_ARCHIVE:-}" ]; then
  export AKATHEON_TURBO_ARCHIVE
  unset AKATHEON_TURBO_URL
fi
if [ -n "${CIRCLE_SHA1:-}" ] && [ "$(git rev-parse HEAD 2>/dev/null)" != "$CIRCLE_SHA1" ]; then
  echo "Akatheon Turbo: the checkout is not at CIRCLE_SHA1; the step reads the commit checked out"
fi
HB=${AKCI_HEARTBEAT_S:-300}
case "$HB" in ''|*[!0-9]*|0) HB=300 ;; esac
( while sleep "$HB"; do echo "Akatheon Turbo: still working ($(date -u +%H:%M:%S) UTC)"; done ) &
BEAT=$!
bash "$RUN_SH" "$@"
rc=$?
kill "$BEAT" 2>/dev/null
wait "$BEAT" 2>/dev/null
rm -rf "$RT"
[ -s "$GITHUB_STEP_SUMMARY" ] && cat "$GITHUB_STEP_SUMMARY"
exit "$rc"
