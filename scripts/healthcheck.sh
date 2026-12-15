#!/usr/bin/env bash
# healthcheck.sh - verify the running application answers HTTP 200.
#
# Usage: ./scripts/healthcheck.sh [URL]
#   URL defaults to http://localhost:8080
#
# Environment (optional):
#   HEALTHCHECK_TIMEOUT  seconds to wait for a response (default 5)
#
# Exit codes:
#   0  the URL returned HTTP 200
#   1  the URL returned another status, or could not be reached
#   2  bad usage or curl is not installed

# The body uses POSIX sh syntax only. The shebang is bash because dash
# (/bin/sh on Debian and Ubuntu) rejects "set -o pipefail".
set -euo pipefail

url="${1:-http://localhost:8080}"
timeout="${HEALTHCHECK_TIMEOUT:-5}"

case "$url" in
    http://*|https://*) ;;
    *)
        printf 'healthcheck: FAIL - "%s" is not an http(s) URL\n' "$url" >&2
        printf 'usage: %s [http://host:port/path]\n' "$0" >&2
        exit 2
        ;;
esac

if ! command -v curl >/dev/null 2>&1; then
    printf 'healthcheck: FAIL - curl is required but not installed\n' >&2
    exit 2
fi

headers=$(mktemp)
errors=$(mktemp)
trap 'rm -f "$headers" "$errors"' EXIT

set +e
status=$(curl --silent --show-error --output /dev/null \
              --dump-header "$headers" \
              --max-time "$timeout" \
              --write-out '%{http_code}' \
              "$url" 2>"$errors")
curl_rc=$?
set -e

if [ "$curl_rc" -ne 0 ]; then
    printf 'healthcheck: FAIL - %s unreachable (curl exit %s): %s\n' \
        "$url" "$curl_rc" "$(cat "$errors")" >&2
    exit 1
fi

if [ "$status" != "200" ]; then
    printf 'healthcheck: FAIL - %s returned HTTP %s, expected 200\n' "$url" "$status" >&2
    exit 1
fi

build=$(awk 'tolower($1) == "x-build-sha:" { sub(/\r$/, "", $2); print $2 }' "$headers")
printf 'healthcheck: OK - %s returned HTTP 200 (build %s)\n' "$url" "${build:-unknown}"
