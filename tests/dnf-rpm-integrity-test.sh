#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
    echo "Usage: $0 <copilot-rpm> <github-release-json>" >&2
    exit 1
fi
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

export FIXTURE=$(realpath "$1") RELEASE_JSON=$(realpath "$2")
mkdir -p "$tmp_dir"/{bin,valid,corrupt}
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
    cp "$FIXTURE" "$2"
fi
EOF
cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "-q" ]]; then
    echo 0.1
else
    /usr/bin/rpm "$@"
fi
EOF
chmod +x "$tmp_dir/bin/"*
export PATH="$tmp_dir/bin:$PATH"
source "$repo_dir/dnf/refresh-repository.sh"

refresh_repository "$tmp_dir/valid" none
[[ -f "$tmp_dir/valid/current/GitHub-Copilot-linux-x64.rpm" ]]

head -c 65536 "$FIXTURE" > "$tmp_dir/truncated.rpm"
export FIXTURE="$tmp_dir/truncated.rpm"
if refresh_repository "$tmp_dir/corrupt" none 2>"$tmp_dir/corrupt-error"; then
    echo "A corrupted RPM was accepted" >&2
    exit 1
fi
grep -q 'RPM digest verification failed' "$tmp_dir/corrupt-error"
[[ ! -e "$tmp_dir/corrupt/current/GitHub-Copilot-linux-x64.rpm" ]]
echo "Copilot RPM integrity test passed"
