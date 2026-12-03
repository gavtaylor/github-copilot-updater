#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

mkdir "$tmp_dir/bin" "$tmp_dir/repository"
cat > "$tmp_dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ " $* " != *" --proto =https "* || " $* " != *" --proto-redir =https "* ]]; then
    echo "HTTPS-only transport and redirects are required" >&2
    exit 1
fi
if [[ "$*" == *releases/latest* ]]; then
    cat "$RELEASE_JSON"
else
    while [[ "$1" != "-o" ]]; do shift; done
    cp "$RPM_FIXTURE" "$2"
    echo download >> "$DOWNLOADS"
fi
EOF
cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    -q) cat "$INSTALLED_VERSION" ;;
    -qp) printf 'github\n2.0\nx86_64\n' ;;
    --eval)
        if [[ "$2" == '%{_host_cpu}' ]]; then
            echo x86_64
        else
            printf '%s\n' "$COMPARISON"
        fi
        ;;
esac
EOF
cat > "$tmp_dir/bin/createrepo_c" <<'EOF'
#!/usr/bin/env bash
mkdir -p "$1/repodata"
echo metadata > "$1/repodata/repomd.xml"
EOF
chmod +x "$tmp_dir/bin/"*
export PATH="$tmp_dir/bin:$PATH"
export RELEASE_JSON="$tmp_dir/release.json" RPM_FIXTURE="$tmp_dir/package.rpm"
export INSTALLED_VERSION="$tmp_dir/installed" DOWNLOADS="$tmp_dir/downloads"
echo 'test package' > "$RPM_FIXTURE"
digest=$(sha256sum "$RPM_FIXTURE" | cut -d ' ' -f 1)
cat > "$RELEASE_JSON" <<EOF
{"tag_name":"v2.0","assets":[{"name":"GitHub-Copilot-linux-x64.rpm","digest":"sha256:$digest","browser_download_url":"https://github.com/github/app/releases/download/v2.0/GitHub-Copilot-linux-x64.rpm"}]}
EOF

source "$repo_dir/dnf/refresh-repository.sh"

echo 2.0 > "$INSTALLED_VERSION"
export COMPARISON=0
refresh_repository "$tmp_dir/repository" none
[[ -f "$tmp_dir/repository/current/repodata/repomd.xml" ]]
[[ ! -e "$DOWNLOADS" ]]

echo 1.0 > "$INSTALLED_VERSION"
export COMPARISON=-1
refresh_repository "$tmp_dir/repository" none
[[ $(wc -l < "$DOWNLOADS") == 1 ]]
[[ -f "$tmp_dir/repository/current/GitHub-Copilot-linux-x64.rpm" ]]
refresh_repository "$tmp_dir/repository" none
[[ $(wc -l < "$DOWNLOADS") == 1 ]]

old_target=$(readlink "$tmp_dir/repository/current")
sed -i "s/$digest/$(printf '%064d' 0)/" "$RELEASE_JSON"
if refresh_repository "$tmp_dir/repository" none; then
    echo "A release with an invalid digest was accepted" >&2
    exit 1
fi
[[ $(readlink "$tmp_dir/repository/current") == "$old_target" ]]

sed -i 's/"v2.0"/"v1.0"/' "$RELEASE_JSON"
export COMPARISON=1
refresh_repository "$tmp_dir/repository" none
[[ ! -e "$tmp_dir/repository/current/GitHub-Copilot-linux-x64.rpm" ]]

rm "$RELEASE_JSON"
refresh_repository "$tmp_dir/repository" all
echo "DNF repository tests passed"
