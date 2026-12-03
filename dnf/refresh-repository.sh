#!/usr/bin/env bash

refresh_repository() (
    local repo_root="$1" cacheonly="$2"
    local stage="" link="" installed release tag version digest url comparison package_info architecture
    trap '[[ -z "$stage" ]] || rm -rf -- "$stage"; [[ -z "$link" ]] || rm -f -- "$link"' EXIT

    publish_empty_repository() {
        stage=$(mktemp -d "$repo_root/.repository.XXXXXXXX") || return 1
        chmod 755 "$stage" || return 1
        createrepo_c "$stage" >/dev/null || return 1
        link="$repo_root/.current.$$"
        ln -s "$(basename "$stage")" "$link" || return 1
        mv -Tf "$link" "$repo_root/current" || return 1
        stage="" link=""
    }

    if [[ "$cacheonly" != "none" ]]; then
        return 0
    fi

    mkdir -p "$repo_root" || return 1
    exec 9>"$repo_root/.lock" || return 1
    flock -x 9 || return 1

    if [[ ! -f "$repo_root/current/repodata/repomd.xml" ]]; then
        publish_empty_repository || return 1
    fi

    if ! installed=$(rpm -q --qf '%{VERSION}\n' github 2>/dev/null); then
        return 0
    fi
    architecture=$(rpm --eval '%{_host_cpu}') || return 1
    if [[ "$architecture" != "x86_64" ]]; then
        echo "Copilot repository: unsupported architecture $architecture" >&2
        return 1
    fi
    if [[ ! "$installed" =~ ^[0-9A-Za-z._+~-]+$ ]]; then
        echo "Copilot repository: invalid installed RPM version" >&2
        return 1
    fi
    if ! release=$(curl -fsSL --proto '=https' --proto-redir '=https' \
        --connect-timeout 10 --max-time 30 \
        https://api.github.com/repos/github/app/releases/latest); then
        echo "Copilot repository: failed to fetch the latest release" >&2
        return 1
    fi
    tag=$(jq -er '.tag_name | select(type == "string")' <<< "$release") || {
        echo "Copilot repository: missing release tag" >&2
        return 1
    }
    if [[ ! "$tag" =~ ^v[0-9][0-9A-Za-z._+~-]*$ ]]; then
        echo "Copilot repository: invalid release tag" >&2
        return 1
    fi
    version=${tag#v}
    comparison=$(rpm --eval "%{lua: print(rpm.vercmp('$installed', '$version'))}") || return 1
    if [[ "$comparison" != "-1" ]]; then
        if [[ -f "$repo_root/current/.version" ]] &&
            [[ $(cat "$repo_root/current/.version") != "$version" ]]; then
            publish_empty_repository || return 1
        fi
        return 0
    fi
    digest=$(jq -er '.assets | map(select(.name == "GitHub-Copilot-linux-x64.rpm")) |
        if length == 1 then .[0].digest else empty end' <<< "$release") || {
        echo "Copilot repository: missing or ambiguous RPM digest" >&2
        return 1
    }
    if [[ ! "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
        echo "Copilot repository: invalid RPM digest" >&2
        return 1
    fi
    url=$(jq -er '.assets | map(select(.name == "GitHub-Copilot-linux-x64.rpm")) |
        if length == 1 then .[0].browser_download_url else empty end' <<< "$release") || {
        echo "Copilot repository: missing RPM URL" >&2
        return 1
    }
    if [[ "$url" != "https://github.com/github/app/releases/download/$tag/GitHub-Copilot-linux-x64.rpm" ]]; then
        echo "Copilot repository: unexpected RPM URL" >&2
        return 1
    fi
    if [[ -f "$repo_root/current/.digest" ]] &&
        [[ $(cat "$repo_root/current/.digest") == "$digest" ]]; then
        return 0
    fi

    echo "Copilot repository: downloading release $tag before the DNF transaction" >&2
    stage=$(mktemp -d "$repo_root/.repository.XXXXXXXX") || return 1
    if ! curl -fsSL --proto '=https' --proto-redir '=https' \
        --connect-timeout 10 --max-time 1800 "$url" \
        -o "$stage/GitHub-Copilot-linux-x64.rpm"; then
        echo "Copilot repository: RPM download failed" >&2
        return 1
    fi
    chmod 755 "$stage" || return 1
    chmod 644 "$stage/GitHub-Copilot-linux-x64.rpm" || return 1
    if ! echo "${digest#sha256:}  $stage/GitHub-Copilot-linux-x64.rpm" | sha256sum -c --status; then
        echo "Copilot repository: RPM digest verification failed" >&2
        return 1
    fi
    package_info=$(rpm -qp --qf '%{NAME}\n%{VERSION}\n%{ARCH}\n' \
        "$stage/GitHub-Copilot-linux-x64.rpm") || return 1
    if [[ "$package_info" != "$(printf 'github\n%s\nx86_64' "$version")" ]]; then
        echo "Copilot repository: unexpected RPM identity" >&2
        return 1
    fi
    printf '%s\n' "$digest" > "$stage/.digest" || return 1
    printf '%s\n' "$version" > "$stage/.version" || return 1
    createrepo_c "$stage" >/dev/null || return 1
    link="$repo_root/.current.$$"
    ln -s "$(basename "$stage")" "$link" || return 1
    mv -Tf "$link" "$repo_root/current" || return 1
    stage="" link=""
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    if [[ "$EUID" -eq 0 && "${2:-}" == "github-copilot-local.enabled=1" ]]; then
        refresh_repository /var/lib/github-copilot-updater/repository "${1:-none}"
    fi
fi
