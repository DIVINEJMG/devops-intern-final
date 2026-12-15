#!/usr/bin/env bash
# sysinfo.sh - report the host environment.
#
# Prints the current user and effective UID, hostname and kernel release,
# the date in ISO-8601 (UTC), disk usage, memory usage and whether the
# Docker daemon is reachable. It is a report, so a missing tool or a
# stopped Docker daemon is shown in the output rather than failing the run.
#
# Usage: ./scripts/sysinfo.sh

# The body uses POSIX sh syntax only. The shebang is bash because dash
# (/bin/sh on Debian and Ubuntu) rejects "set -o pipefail".
set -euo pipefail

section() {
    printf '\n== %s ==\n' "$1"
}

have() {
    command -v "$1" >/dev/null 2>&1
}

section "User"
printf 'User:           %s\n' "$(id -un)"
printf 'Effective UID:  %s\n' "$(id -u)"

section "Host"
host_name=$(hostname 2>/dev/null || uname -n)
printf 'Hostname:       %s\n' "$host_name"
printf 'Kernel release: %s\n' "$(uname -r)"

section "Date"
printf 'Date (ISO-8601, UTC): %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

section "Disk usage"
if ! df -h 2>/dev/null; then
    # df -h is not in POSIX; fall back to the POSIX 1K-block format.
    df -kP
fi

section "Memory usage"
if have free; then
    free -h
elif [ -r /proc/meminfo ]; then
    awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/ {
             printf "%-14s %8.1f MiB\n", $1, $2 / 1024
         }' /proc/meminfo
else
    printf 'Memory usage: unavailable (no free command and no /proc/meminfo)\n'
fi

section "Docker"
if ! have docker; then
    printf 'Docker daemon: unknown (docker CLI not installed)\n'
elif server_version=$(docker info --format '{{.ServerVersion}}' 2>/dev/null); then
    printf 'Docker daemon: running (server version %s)\n' "$server_version"
else
    printf 'Docker daemon: not running or not reachable by user %s\n' "$(id -un)"
fi
