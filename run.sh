#!/usr/bin/env bash
# Akatheon Turbo: fetches the pinned release archive, checks its SHA-256, and runs it.
# Copyright (c) 2026 Beaverise Inc. ("Akatheon"). All rights reserved. Patent Pending - U.S. Provisional App. No. 64/178,842.
# Use is governed by LICENSE.
set -euo pipefail

VERSION=1.5.2
SHA256=f99272a84b2364f35d1f9ac9571f255c4b042f86157b329b2930918473dc9b29
URL=${AKATHEON_TURBO_URL:-https://dl.akatheon.com/turbo/$VERSION/akatheon-turbo-$VERSION-linux-x86_64.tar.gz}

ARG=${1:-}

# 1.3.3: Akatheon never blocks a build. When the archive cannot be used (no download, a SHA-256 that does not match, a
# runner it does not support), nothing of it runs: the test command runs as written, every test, and the step says
# why. The licence key, the signing key, the job's token and model API keys stay out of the tests' environment.
# 1.5 (step folder): the command runs in the folder it was written for: the `working-directory` input's (from where
# the step starts, as a `run:` step's), and a leading `cd <folder> &&` is bash's to follow.
fallback() {
  local why=$1
  if [ "$ARG" = key ]; then
    [ -n "${GITHUB_OUTPUT:-}" ] && echo "id=unavailable" >> "$GITHUB_OUTPUT"
    exit 0
  fi
  if [ -n "${AKCI_WORKING_DIRECTORY:-}" ] && ! CDPATH='' cd -- "$AKCI_WORKING_DIRECTORY" 2>/dev/null; then
    # run as written elsewhere, the command could pass with no test run: the step fails, as a `run:` step whose
    # working-directory is missing fails (and as the action's own step does)
    local missing="the step's folder \`$AKCI_WORKING_DIRECTORY\` does not exist, so the step fails, as a \`run:\` step whose working-directory is missing fails"
    echo "::error title=Akatheon Turbo::$missing"
    [ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '### Akatheon Turbo: %s\n' "$missing" >> "$GITHUB_STEP_SUMMARY"
    exit 2
  fi
  local then="the test command runs as written (every test)"
  [ "${AKCI_MODE:-shadow}" = plan ] && then="every shard runs, as without Turbo"
  echo "::warning title=Akatheon Turbo::$why; $then"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    printf '### Akatheon Turbo: %s; %s\n' "$why" "$then" >> "$GITHUB_STEP_SUMMARY"
  fi
  if [ "${AKCI_MODE:-shadow}" = plan ]; then
    local n=${AKCI_SHARDS:-}
    [ -n "$n" ] || n=$(printf '%s\n' "${AKCI_COMMAND:-}" | grep -oE -- '--(splits|num-shards)[= ]+[0-9]+' | grep -oE '[0-9]+$' | head -1 || true)
    case "$n" in ''|*[!0-9]*|0) n=1 ;; esac
    local m
    m=$(awk -v n="$n" 'BEGIN { printf "{\"include\":["; for (g = 1; g <= n; g++) printf "%s{\"group\":%d,\"splits\":%d}", (g > 1 ? "," : ""), g, n; printf "]}" }')
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
      { echo "matrix=$m"; echo "fits-one-job=$([ "$n" = 1 ] && echo true || echo false)"; echo "skip=false"
        echo "basis=archive_unavailable"; } >> "$GITHUB_OUTPUT"
    fi
    exit 0
  fi
  [ -n "${AKCI_COMMAND:-}" ] || { echo "Akatheon Turbo: no test command" >&2; exit 2; }
  # the command's words as the action reads them (a bash array, as akatheon-ci does). One that starts with a folder
  # change (`cd web && npm test`) runs through bash: the array cannot take `&&`, and under set -e its eval ended the step
  # with exit 2
  local line=${AKCI_COMMAND#"${AKCI_COMMAND%%[![:space:]]*}"}
  case "$line" in
    cd | pushd | cd[[:space:]]* | pushd[[:space:]]*) CMD=(bash -c "$AKCI_COMMAND") ;;
    *) eval "CMD=($AKCI_COMMAND)" ;;
  esac
  exec env -u AKCI_LICENSE_KEY -u AKATHEON_CI_TOKEN -u AKCI_SIGNING_KEY -u AKCI_GITHUB_TOKEN -u ANTHROPIC_API_KEY \
    -u OPENAI_API_KEY -u GEMINI_API_KEY -u GOOGLE_API_KEY -u AZURE_API_KEY "${CMD[@]}"
}

# 1.4.1: the kill switch. AKATHEON_TURBO_OFF=1 (or true), set once where the workflow reads it (for an organisation:
# `env: AKATHEON_TURBO_OFF: ${{ vars.AKATHEON_TURBO_OFF }}`), turns Turbo off with no other change: nothing is downloaded,
# the test command runs as written (every test), plan answers every shard
case "${AKATHEON_TURBO_OFF:-}" in
  1|true|TRUE|True|yes|on) fallback "turned off by AKATHEON_TURBO_OFF" ;;
esac

if [ "$(uname -s)-$(uname -m)" != Linux-x86_64 ]; then
  fallback "Akatheon Turbo runs on Linux x86_64 runners (this one is $(uname -s)-$(uname -m))"
fi

DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/akatheon-turbo-$VERSION"
if [ ! -f "$DIR/.verified" ]; then
  rm -rf "$DIR" "$DIR.tar.gz"
  mkdir -p "$DIR"
  # 1.4.1: bounded: a connection that does not open in 15 s, or a transfer slower than 1 KB/s for 20 s, is a failed
  # attempt, and all attempts together stop after 4 minutes (1.4.0 waited on a stalled server for ever)
  if [ -n "${AKATHEON_TURBO_ARCHIVE:-}" ]; then
    # 1.5: air-gapped (run-circleci.sh): the archive installed beforehand, copied (no curl, no network), checked below
    if ! cp "$AKATHEON_TURBO_ARCHIVE" "$DIR.tar.gz" 2>/dev/null; then
      rm -f "$DIR.tar.gz"
      fallback "the release archive is not installed at $AKATHEON_TURBO_ARCHIVE"
    fi
  elif ! curl -fsSL --proto '=https,file' --proto-redir '=https' --connect-timeout 15 --speed-limit 1024 --speed-time 20 --max-time 180 \
       --retry 3 --retry-delay 2 --retry-max-time 240 "$URL" -o "$DIR.tar.gz"; then
    rm -f "$DIR.tar.gz"
    fallback "the release archive could not be downloaded"
  fi
  if ! echo "$SHA256  $DIR.tar.gz" | sha256sum -c --quiet - ; then
    rm -f "$DIR.tar.gz"
    fallback "the downloaded archive does not match its pinned SHA-256, so none of it ran"
  fi
  if ! tar -xzf "$DIR.tar.gz" -C "$DIR" --strip-components=1; then
    rm -rf "$DIR" "$DIR.tar.gz"
    fallback "the release archive could not be unpacked"
  fi
  rm -f "$DIR.tar.gz"
  touch "$DIR/.verified"
fi

# the certificates folder is never part of the change under test. 1.5 (step folder): info/exclude reads a pattern with
# a slash in it from the top level, so a step started below it (in pkg/) names such a folder (ci/certs) from there
CERTS=${AKCI_CERTS_DIR:-.akatheon-ci}
LINE="$CERTS/"
NAMED=${CERTS%/}; NAMED=${NAMED#./}
case "$NAMED" in
  /* | *..*) ;;
  */*)
    PREFIX=$(git -c safe.directory='*' rev-parse --show-prefix 2>/dev/null || true)
    if [ -n "$PREFIX" ]; then LINE="$PREFIX$NAMED/"; fi
    ;;
esac
if EXCLUDE=$(git -c safe.directory='*' rev-parse --git-path info/exclude 2>/dev/null) && ! grep -qxF "$LINE" "$EXCLUDE" 2>/dev/null; then
  mkdir -p "$(dirname "$EXCLUDE")"
  echo "$LINE" >> "$EXCLUDE"
fi

export AKCI_PLUGIN_DIR="$DIR/poly"
export AKCI_RT_LIB="$DIR/lib/libak_rt.so"
# 1.4.1: a key the workflow did not give is an empty variable; its name goes too, so no process here holds a key's name
for k in AKCI_LICENSE_KEY AKATHEON_CI_TOKEN AKCI_SIGNING_KEY AKCI_GITHUB_TOKEN; do
  [ -n "${!k:-}" ] || unset "$k"
done
exec "$DIR/bin/akatheon-ci" action "$@"
