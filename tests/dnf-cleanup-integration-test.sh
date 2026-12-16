#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

for command in dnf5 rpmbuild jq; do
    command -v "$command" >/dev/null || { echo "Missing $command" >&2; exit 1; }
done
if [[ "$EUID" -ne 0 ]]; then
    echo "Run in an isolated root environment, e.g. unshare -Ur bash $0" >&2
    exit 1
fi

mkdir -p "$tmp_dir"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS,bin,config/actions.d,root,repository/.repository.aaaaaaaa,repository/.repository.bbbbbbbb}
cat > "$tmp_dir/fixture.spec" <<'EOF'
Name: github
Version: 2.0
Release: 1
Summary: Disposable cleanup test fixture
License: MIT
BuildArch: noarch
%description
Disposable package for DNF cleanup tests.
%install
mkdir -p %{buildroot}/usr/share/github-cleanup-test
echo test > %{buildroot}/usr/share/github-cleanup-test/test
%files
/usr/share/github-cleanup-test/test
EOF
rpmbuild -bb --define "_topdir $tmp_dir" "$tmp_dir/fixture.spec" >/dev/null 2>&1
sed 's/Version: 2.0/Version: 1.0/' "$tmp_dir/fixture.spec" > "$tmp_dir/older.spec"
rpmbuild -bb --define "_topdir $tmp_dir" "$tmp_dir/older.spec" >/dev/null 2>&1
sed 's/github/other-package/g' "$tmp_dir/fixture.spec" > "$tmp_dir/other.spec"
rpmbuild -bb --define "_topdir $tmp_dir" "$tmp_dir/other.spec" >/dev/null 2>&1
printf '2.0\n' > "$tmp_dir/repository/.repository.bbbbbbbb/.version"
ln -s .repository.bbbbbbbb "$tmp_dir/repository/current"
export TEST_ROOT="$tmp_dir/root" TEST_REPOSITORY="$tmp_dir/repository" TEST_REPO_DIR="$repo_dir"
cat > "$tmp_dir/bin/dnf5" <<'EOF'
#!/usr/bin/env bash
exec /usr/bin/dnf5 --installroot="$TEST_ROOT" --use-host-config "$@"
EOF
cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
exec /usr/bin/rpm --root "$TEST_ROOT" "$@"
EOF
cat > "$tmp_dir/cleanup" <<EOF
#!/usr/bin/env bash
export PATH="$tmp_dir/bin:\$PATH"
source "$repo_dir/dnf/cleanup-repository.sh"
cleanup_repository "\$TEST_REPOSITORY" "\$@"
EOF
chmod +x "$tmp_dir/bin/dnf5" "$tmp_dir/bin/rpm" "$tmp_dir/cleanup"
printf '[main]\nname=actions\nenabled=1\n' > "$tmp_dir/config/actions.conf"
printf '%s\n' "post_transaction:github:in:enabled=installroot-only:$tmp_dir/cleanup \${pkg.action} \${pkg.full_nevra}" > "$tmp_dir/config/actions.d/test.actions"

options=(--installroot="$TEST_ROOT" --use-host-config --releasever=44
    --setopt="pluginconfpath=$tmp_dir/config" --setopt="plugin_conf_dir=$tmp_dir/config"
    --disablerepo='*' --nogpgcheck)
dnf5 "${options[@]}" -y install "$tmp_dir/RPMS/noarch/other-package-2.0-1.noarch.rpm" \
    > "$tmp_dir/output" 2>&1 || { cat "$tmp_dir/output" >&2; exit 1; }
[[ -d "$TEST_REPOSITORY/.repository.aaaaaaaa" ]]
dnf5 "${options[@]}" -y install "$tmp_dir/RPMS/noarch/github-1.0-1.noarch.rpm" \
    > "$tmp_dir/output" 2>&1 || { cat "$tmp_dir/output" >&2; exit 1; }
[[ -d "$TEST_REPOSITORY/.repository.aaaaaaaa" ]]
if dnf5 "${options[@]}" --assumeno upgrade "$tmp_dir/RPMS/noarch/github-2.0-1.noarch.rpm" \
    > "$tmp_dir/output" 2>&1; then
    echo "The aborted transaction unexpectedly succeeded" >&2
    exit 1
fi
[[ -d "$TEST_REPOSITORY/.repository.aaaaaaaa" ]]
dnf5 "${options[@]}" -y upgrade "$tmp_dir/RPMS/noarch/github-2.0-1.noarch.rpm" \
    > "$tmp_dir/output" 2>&1 || { cat "$tmp_dir/output" >&2; exit 1; }
[[ ! -e "$TEST_REPOSITORY/.repository.aaaaaaaa" ]]
[[ -d "$TEST_REPOSITORY/.repository.bbbbbbbb" ]]
echo "DNF cleanup integration test passed"
