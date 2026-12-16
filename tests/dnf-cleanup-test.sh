#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

mkdir -p "$tmp_dir/bin"
cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$INSTALLED_VERSION"
EOF
cat > "$tmp_dir/bin/dnf5" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == '--disableplugin=actions history info last --json' ]]
cat "$HISTORY_JSON"
EOF
chmod +x "$tmp_dir/bin/rpm" "$tmp_dir/bin/dnf5"
export PATH="$tmp_dir/bin:$PATH" INSTALLED_VERSION=1.0 HISTORY_JSON="$tmp_dir/history.json"

source "$repo_dir/dnf/cleanup-repository.sh"

repository="$tmp_dir/repository"
mkdir -p "$repository/.repository.aaaaaaaa" "$repository/.repository.bbbbbbbb"
printf '2.0\n' > "$repository/.repository.bbbbbbbb/.version"
ln -s .repository.bbbbbbbb "$repository/current"
nevra='github-0:2.0-1.x86_64'
printf '[{"status":"Ok","packages":[{"nevra":"%s","action":"Upgrade"}]}]\n' "$nevra" > "$HISTORY_JSON"

cleanup_repository "$repository" U "$nevra"

[[ -d "$repository/.repository.aaaaaaaa" ]]
[[ -d "$repository/.repository.bbbbbbbb" ]]
[[ $(readlink "$repository/current") == .repository.bbbbbbbb ]]

printf '[{"status":"Error","packages":[{"nevra":"%s","action":"Upgrade"}]}]\n' "$nevra" > "$HISTORY_JSON"
INSTALLED_VERSION=2.0 cleanup_repository "$repository" U "$nevra"
[[ -d "$repository/.repository.aaaaaaaa" ]]

printf '[{"status":"Ok","packages":[{"nevra":"%s","action":"Upgrade"}]}]\n' "$nevra" > "$HISTORY_JSON"
INSTALLED_VERSION=2.0 cleanup_repository "$repository" U 'github-0:other-1.x86_64'
[[ -d "$repository/.repository.aaaaaaaa" ]]
INSTALLED_VERSION=2.0 cleanup_repository "$repository" R "$nevra"
[[ -d "$repository/.repository.aaaaaaaa" ]]

printf 'invalid json\n' > "$HISTORY_JSON"
if INSTALLED_VERSION=2.0 cleanup_repository "$repository" U "$nevra" 2>/dev/null; then
    echo "Invalid transaction history was accepted" >&2
    exit 1
fi
[[ -d "$repository/.repository.aaaaaaaa" ]]

printf '[{"status":"Ok","packages":[{"nevra":"%s","action":"Upgrade"}]}]\n' "$nevra" > "$HISTORY_JSON"
INSTALLED_VERSION=2.0 cleanup_repository "$repository" U "$nevra"
[[ ! -e "$repository/.repository.aaaaaaaa" ]]
[[ -d "$repository/.repository.bbbbbbbb" ]]
[[ $(readlink "$repository/current") == .repository.bbbbbbbb ]]

echo "DNF repository cleanup tests passed"
