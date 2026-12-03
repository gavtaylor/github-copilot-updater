#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

for command in dnf rpmbuild createrepo_c jq; do
    command -v "$command" >/dev/null || { echo "Missing $command" >&2; exit 1; }
done
if rpm -q github >/dev/null 2>&1; then
    :
else
    echo "This test requires an installed github RPM" >&2
    exit 1
fi

mkdir -p "$tmp_dir"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS,bin,config/actions.d,repos,repository}
chmod 755 "$tmp_dir"
cat > "$tmp_dir/fixture.spec" <<'EOF'
Name: github
Version: 999.0
Release: 1
Summary: Disposable repository test fixture
License: MIT
%description
Disposable package for DNF repository tests.
%install
mkdir -p %{buildroot}/usr/share/github-test
echo test > %{buildroot}/usr/share/github-test/test
%files
/usr/share/github-test/test
EOF
rpmbuild -bb --define "_topdir $tmp_dir" "$tmp_dir/fixture.spec" >/dev/null 2>&1
fixture="$tmp_dir/RPMS/x86_64/github-999.0-1.x86_64.rpm"
digest=$(sha256sum "$fixture" | cut -d ' ' -f 1)
cat > "$tmp_dir/release.json" <<EOF
{"tag_name":"v999.0","assets":[{"name":"GitHub-Copilot-linux-x64.rpm","digest":"sha256:$digest","browser_download_url":"https://github.com/github/app/releases/download/v999.0/GitHub-Copilot-linux-x64.rpm"}]}
EOF
cat > "$tmp_dir/bin/curl" <<EOF
#!/usr/bin/env bash
echo request >> "$tmp_dir/requests"
if [[ "\$*" == *releases/latest* ]]; then
    cat "$tmp_dir/release.json"
else
    while [[ "\$1" != "-o" ]]; do shift; done
    cp "$fixture" "\$2"
fi
EOF
chmod +x "$tmp_dir/bin/"*
cat > "$tmp_dir/refresh" <<EOF
#!/usr/bin/env bash
export PATH="$tmp_dir/bin:\$PATH"
source "$repo_dir/dnf/refresh-repository.sh"
if [[ "\${2:-}" == "github-copilot-local.enabled=1" ]]; then
    refresh_repository "$tmp_dir/repository" "\$1"
fi
EOF
chmod +x "$tmp_dir/refresh"
printf '[main]\nname=actions\nenabled=1\n' > "$tmp_dir/config/actions.conf"
printf '%s\n' "repos_configured::::$tmp_dir/refresh \${conf.cacheonly} \${conf.github-copilot-local.enabled}" > "$tmp_dir/config/actions.d/test.actions"
cat > "$tmp_dir/repos/copilot.repo" <<EOF
[github-copilot-local]
name=Disposable Copilot repository
baseurl=file://$tmp_dir/repository/current
enabled=1
metadata_expire=0
gpgcheck=0
EOF
options=(--setopt="pluginconfpath=$tmp_dir/config"
    --setopt="plugin_conf_dir=$tmp_dir/config" --setopt="reposdir=$tmp_dir/repos")
if dnf "${options[@]}" --assumeno upgrade github > "$tmp_dir/output" 2>&1; then
    echo "The disposable upgrade unexpectedly proceeded" >&2
    exit 1
fi
grep -q 'github.*999.0-1.*github-copilot-local' "$tmp_dir/output"
[[ $(wc -l < "$tmp_dir/requests") == 2 ]]

if dnf "${options[@]}" --assumeno upgrade github > "$tmp_dir/output" 2>&1; then
    echo "The disposable upgrade unexpectedly proceeded" >&2
    exit 1
fi
grep -q 'github.*999.0-1.*github-copilot-local' "$tmp_dir/output"
[[ $(wc -l < "$tmp_dir/requests") == 3 ]]

rm "$tmp_dir/release.json"
if dnf "${options[@]}" --assumeno upgrade github > "$tmp_dir/output" 2>&1; then
    echo "The disposable upgrade unexpectedly proceeded" >&2
    exit 1
fi
grep -q 'failed to fetch the latest release' "$tmp_dir/output"
grep -q 'github.*999.0-1.*github-copilot-local' "$tmp_dir/output"
[[ $(wc -l < "$tmp_dir/requests") == 4 ]]

dnf "${options[@]}" --cacheonly repolist >/dev/null
dnf "${options[@]}" --disablerepo='*' repolist >/dev/null
[[ $(wc -l < "$tmp_dir/requests") == 4 ]]
echo "DNF integration test passed"
