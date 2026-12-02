#!/usr/bin/env bash

run_after_dnf() {
    local transaction_pid="$1" updater="$2" lock_file="$3"

    if [[ "$transaction_pid" =~ ^[1-9][0-9]*$ ]]; then
        while kill -0 "$transaction_pid" 2>/dev/null; do
            sleep 1
        done
    else
        echo "Invalid DNF process ID: $transaction_pid" >&2
        return 1
    fi

    exec 9>"$lock_file" || return 1
    flock -x 9 || return 1
    COPILOT_DNF_HOOK=1 "$updater"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    if [[ "${1:-}" == "--run-after" ]]; then
        run_after_dnf "${2:-}" \
            /usr/local/libexec/github-copilot-updater/update-copilot \
            /run/lock/github-copilot-updater.lock
    elif [[ "${1:-}" =~ ^[1-9][0-9]*$ ]]; then
        systemd-run --quiet --collect --no-block \
            --unit="github-copilot-updater-$1" \
            /usr/local/libexec/github-copilot-updater/dnf-hook --run-after "$1" >&2
    else
        echo "Expected a DNF process ID" >&2
        exit 1
    fi
fi
