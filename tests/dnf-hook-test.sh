#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

source "$repo_dir/dnf/dnf-hook.sh"

cat > "$tmp_dir/updater" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$COPILOT_DNF_HOOK" > "$RESULT_FILE"
EOF
chmod +x "$tmp_dir/updater"
export RESULT_FILE="$tmp_dir/result"

sleep 1 &
transaction_pid=$!
run_after_dnf "$transaction_pid" "$tmp_dir/updater" "$tmp_dir/lock" &
worker_pid=$!
sleep 0.1
if [[ -e "$RESULT_FILE" ]]; then
    echo "Updater started before the DNF process exited" >&2
    exit 1
fi
wait "$transaction_pid"
wait "$worker_pid"
[[ $(cat "$RESULT_FILE") == 1 ]]
if run_after_dnf invalid "$tmp_dir/updater" "$tmp_dir/lock" 2>/dev/null; then
    echo "Invalid transaction PID was accepted" >&2
    exit 1
fi

mkdir "$tmp_dir/bin"
cat > "$tmp_dir/bin/systemd-run" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$SERVICE_ARGS"
EOF
chmod +x "$tmp_dir/bin/systemd-run"
export PATH="$tmp_dir/bin:$PATH" SERVICE_ARGS="$tmp_dir/service-args"
bash "$repo_dir/dnf/dnf-hook.sh" 12345
grep -q '^--unit=github-copilot-updater-12345$' "$SERVICE_ARGS"
grep -q '^--run-after$' "$SERVICE_ARGS"
grep -q '^12345$' "$SERVICE_ARGS"
if bash "$repo_dir/dnf/dnf-hook.sh" invalid 2>/dev/null; then
    echo "Hook accepted an invalid transaction PID" >&2
    exit 1
fi

cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
cat "$VERSION_FILE"
EOF
cat > "$tmp_dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *releases/latest* ]]; then
    printf '{"tag_name":"v2"}\n'
fi
EOF
cat > "$tmp_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "-v" ]]; then
    exit 0
fi
printf '%s\n' "$*" > "$DNF_ARGS"
echo 2 > "$VERSION_FILE"
EOF
chmod +x "$tmp_dir/bin/"*
export VERSION_FILE="$tmp_dir/version" DNF_ARGS="$tmp_dir/dnf-args"
echo 1 > "$VERSION_FILE"
COPILOT_DNF_HOOK=1 bash "$repo_dir/update-copilot.sh" >/dev/null
grep -q '^dnf --disable-plugin=actions install -y ' "$DNF_ARGS"

echo 1 > "$VERSION_FILE"
COPILOT_DNF_HOOK=0 bash "$repo_dir/update-copilot.sh" >/dev/null
grep -q '^dnf install -y ' "$DNF_ARGS"
echo "DNF hook tests passed"
