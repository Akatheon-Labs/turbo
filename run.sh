#!/usr/bin/env bash
# Akatheon Turbo: fetches the pinned release archive, checks its SHA-256, and runs it.
# Copyright (c) 2026 Beaverise Inc. ("Akatheon"). All rights reserved. Patent Pending - U.S. Provisional App. No. 64/178,842.
# Use is governed by LICENSE.
set -euo pipefail

VERSION=1.5.5
SHA256=2e4ab289d9e5b15c2710fcd20f6c704b093da5a8537fd84115d9fab21bb70506
URL=${AKATHEON_TURBO_URL:-https://dl.akatheon.com/turbo/$VERSION/akatheon-turbo-$VERSION-linux-x86_64.tar.gz}

ARG=${1:-}

# 1.5.5: what a command's text holds, read as the program reads it (form155.rs; the same cases hold both): FORM=empty, one or
# several. One is one simple command; its options may stand on lines of their own, which start with `-`. Any other text
# runs whole through bash, every test. S is the text, I the place in it.
form() {
  local c w start any='' named='' line=''
  S=$1 I=0 FORM=several
  while [ "$I" -lt "${#S}" ]; do
    c=${S:$I:1}
    case "$c" in
      ' ' | $'\t') I=$((I + 1)); continue ;;
      $'\n') line=$any; I=$((I + 1)); continue ;;
      '#') while [ "$I" -lt "${#S}" ] && [ "${S:$I:1}" != $'\n' ]; do I=$((I + 1)); done; continue ;;
      \\) if [ "${S:$((I + 1)):1}" = $'\n' ]; then I=$((I + 2)); continue; fi ;;
      [';&|<>()']) return 0 ;;
    esac
    [ -z "$line" ] || [ "$c" = - ] || return 0
    line='' any=1 start=$I
    while [ "$I" -lt "${#S}" ]; do
      case "${S:$I:1}" in
        [' ;&|<>()'] | $'\t' | $'\n') break ;;
      esac
      token || return 0
    done
    w=${S:$start:$((I - start))}
    w=${w//\\$'\n'/}
    if [ -z "$named" ] && ! [[ $w =~ ^[A-Za-z_][A-Za-z0-9_]*[+]?= ]]; then
      named=1
      case " ! { } [[ if then elif else fi for while until do done case esac select function coproc . : source eval exec export set unset shift ulimit umask trap command builtin shopt alias unalias declare typeset local readonly read wait hash let return exit cd pushd popd dirs mapfile readarray " in
        *" $w "*) return 0 ;;
      esac
    fi
  done
  FORM=empty
  [ -z "$named" ] || FORM=one
}
# past what starts at I: a character, an escaped one, a quoted text, a substitution (fails when it is not closed)
token() {
  case "${S:$I:2}" in
    \\*) I=$((I + 2)) ;;
    \'*) I=$((I + 1)); closed \' '' ;;
    '"'*) I=$((I + 1)); closed '"' '\$`' ;;
    '`'*) I=$((I + 1)); closed '`' '\' ;;
    '('*) I=$((I + 1)); closed ')' "\\'\"\`\$(" ;;
    '$(') I=$((I + 2)); closed ')' "\\'\"\`\$(" ;;
    '${') I=$((I + 2)); closed '}' "\\'\"\`\$" ;;
    "\$'") I=$((I + 2)); closed \' '\' ;;
    '$$') I=$((I + 2)) ;;
    *) I=$((I + 1)) ;;
  esac
}
# past the end $1, with what starts with one of $2 read whole on the way
closed() {
  local c
  while [ "$I" -lt "${#S}" ]; do
    c=${S:$I:1}
    if [ "$c" = "$1" ]; then I=$((I + 1)); return 0; fi
    case "$2" in
      *"$c"*) token || return 1 ;;
      *) I=$((I + 1)) ;;
    esac
  done
  return 1
}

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
  # 1.5.5: one simple command is read as its words, as the action reads them (a bash array). Any other text runs whole
  # through bash, as GitHub's own `shell: bash` runs a `run:` step: read as words, `npm ci` and `npm test` on two lines were
  # one command, no test ran and the step passed
  form "${AKCI_COMMAND:-}"
  case $FORM in
    empty) echo "Akatheon Turbo: no test command" >&2; exit 2 ;;
    # read as a `run:` step reads it: a variable that is not set, and a `$(...)` that fails, end no step there
    one) set +eu; CMD=(); eval "CMD=($AKCI_COMMAND
)"; set -eu ;;
    *) CMD=(bash -eo pipefail -c "$AKCI_COMMAND") ;;
  esac
  # words that came to nothing (`$TESTS`, not set) are no command: `env` alone would print and pass
  local word named=''
  for word in ${CMD[@]+"${CMD[@]}"}; do [[ $word =~ ^[A-Za-z_][A-Za-z0-9_]*[+]?= ]] || [ -z "$word" ] || named=1; done
  [ -n "$named" ] || { echo "Akatheon Turbo: no test command" >&2; exit 2; }
  # one job of a split suite may be alone here (its download failed) while the others run their shares of the selection:
  # its share of the whole suite is another cut, and a selected test could fall in neither. It runs every test, unsplit,
  # as the program does where it cannot select (action.rs, whole). A cause every job shares keeps the split
  if [ "${AKCI_MODE:-shadow}" = enforce ] && { [ "${2:-}" = alone ] || [ -n "${AKCI_BINS:-}" ]; }; then
    local keep=() i=0 o v had=${#CMD[@]}
    while [ "$i" -lt "${#CMD[@]}" ]; do
      case "${CMD[$i]}" in *=*) o=${CMD[$i]%%=*}; v=${CMD[$i]#*=} ;; *) o=${CMD[$i]}; v=${CMD[$((i + 1))]:-} ;; esac
      if [[ $o =~ ^--(splits|group|num-shards|shard-id)$ && $v =~ ^[0-9]+$ ]] || [[ $o = --splitting-algorithm ]] ||
         [[ $o = --shard && $v =~ ^[0-9]+/[0-9]+$ ]] || [[ $o = --partition && $v =~ ^([a-z]+:)?[0-9]+/[0-9]+$ ]]; then
        [ "$o" != "${CMD[$i]}" ] || i=$((i + 1))
      else
        keep+=("${CMD[$i]}")
      fi
      i=$((i + 1))
    done
    if [ "$FORM" = several ]; then
      keep=(bash -eo pipefail -c "$(printf '%s' "$AKCI_COMMAND" | sed -E 's#[[:space:]]--(splits|group|num-shards|shard-id)[=[:space:]]+[0-9]+##g; s#[[:space:]]--splitting-algorithm[=[:space:]]+[^[:space:]]+##g; s#[[:space:]]--shard[=[:space:]]+[0-9]+/[0-9]+##g; s#[[:space:]]--partition[=[:space:]]+([a-z]+:)?[0-9]+/[0-9]+##g')")
      [ "${keep[4]}" = "$AKCI_COMMAND" ] || had=0
    fi
    if [ "${#keep[@]}" != "$had" ]; then
      echo "::notice title=Akatheon Turbo::this job runs every test, without its split: another job's share of the selection is not this job's share of the whole suite"
      CMD=("${keep[@]}")
    fi
  fi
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
      fallback "the release archive is not installed at $AKATHEON_TURBO_ARCHIVE" alone
    fi
  elif ! curl -fsSL --proto '=https,file' --proto-redir '=https' --connect-timeout 15 --speed-limit 1024 --speed-time 20 --max-time 180 \
       --retry 3 --retry-delay 2 --retry-max-time 240 "$URL" -o "$DIR.tar.gz"; then
    rm -f "$DIR.tar.gz"
    WHY="the release archive could not be downloaded"
    command -v curl > /dev/null || WHY="$WHY (this job's system has no curl)"
    fallback "$WHY" alone
  fi
  # 1.5.3: the digest compared here: Alpine's sha256sum knows no --quiet, and a good archive was called a bad one
  if [ "$(sha256sum < "$DIR.tar.gz" | cut -d' ' -f1)" != "$SHA256" ]; then
    rm -f "$DIR.tar.gz"
    fallback "the downloaded archive does not match its pinned SHA-256, so none of it ran" alone
  fi
  if ! tar -xzf "$DIR.tar.gz" -C "$DIR" --strip-components=1; then
    rm -rf "$DIR" "$DIR.tar.gz"
    fallback "the release archive could not be unpacked" alone
  fi
  rm -f "$DIR.tar.gz"
  touch "$DIR/.verified"
fi

# 1.5.3: where the program cannot be started (a job's container with an older glibc, Alpine's musl, a temp folder mounted
# noexec), the tests run as written. Until 1.5.2 the step failed there and no test ran. Asked with no command, a program
# that starts exits with 2
STARTS=0
SAID=$("$DIR/bin/akatheon-ci" 2>&1) || STARTS=$?
if [ "$STARTS" != 2 ]; then
  HAS=$(getconf GNU_LIBC_VERSION 2>/dev/null) || HAS="no glibc"
  if [ "$STARTS" != 126 ] && { [ "$HAS" = "no glibc" ] || [[ $SAID == *GLIBC_* ]]; }; then
    fallback "Akatheon Turbo cannot be loaded on this job's system: it needs glibc 2.34 or later (Ubuntu 22.04, Debian 12, RHEL 9 or newer), and this one has $HAS"
  fi
  fallback "Akatheon Turbo could not be started from $DIR (exit $STARTS; 126 is a folder mounted noexec)"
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
