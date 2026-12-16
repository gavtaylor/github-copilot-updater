#!/usr/bin/env bash

cleanup_repository() (
    local repo_root="$1" action="$2" nevra="$3"
    local current installed current_version snapshot history expected_action status

    [[ -d "$repo_root" ]] || return 0

    case "$action" in
        I) expected_action=Install ;;
        U) expected_action=Upgrade ;;
        *) return 0 ;;
    esac

    exec 9>"$repo_root/.lock" || return 1
    flock -x 9 || return 1

    if ! history=$(dnf5 --disableplugin=actions history info last --json); then
        echo "Copilot repository cleanup: failed to read transaction history" >&2
        return 1
    fi
    if jq -e --arg nevra "$nevra" --arg action "$expected_action" \
        'length == 1 and .[0].status == "Ok" and
         any(.[0].packages[]; .nevra == $nevra and .action == $action)' \
        <<< "$history" >/dev/null; then
        :
    else
        status=$?
        if [[ "$status" -ne 1 ]]; then
            echo "Copilot repository cleanup: invalid transaction history" >&2
            return 1
        fi
        return 0
    fi

    if ! installed=$(rpm -q --qf '%{VERSION}\n' github 2>/dev/null); then
        return 0
    fi
    if [[ ! -L "$repo_root/current" ]]; then
        echo "Copilot repository cleanup: current repository is not a symlink" >&2
        return 1
    fi
    current=$(readlink -- "$repo_root/current") || return 1
    if [[ ! "$current" =~ ^\.repository\.[[:alnum:]]{8}$ ]] ||
        [[ ! -d "$repo_root/$current" ]] || [[ -L "$repo_root/$current" ]]; then
        echo "Copilot repository cleanup: invalid current repository target" >&2
        return 1
    fi
    [[ -f "$repo_root/$current/.version" ]] || return 0
    if ! current_version=$(cat "$repo_root/$current/.version"); then
        echo "Copilot repository cleanup: failed to read current version" >&2
        return 1
    fi
    if [[ "$current_version" != "$installed" ]]; then
        return 0
    fi

    shopt -s nullglob
    for snapshot in "$repo_root"/.repository.*; do
        [[ -d "$snapshot" && ! -L "$snapshot" ]] || continue
        [[ "${snapshot##*/}" == "$current" ]] && continue
        rm -rf -- "$snapshot" || return 1
    done
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    if [[ $# -ne 2 ]]; then
        echo "Usage: $0 PACKAGE_ACTION PACKAGE_NEVRA" >&2
        exit 1
    fi
    cleanup_repository /var/lib/github-copilot-updater/repository "$1" "$2"
fi
