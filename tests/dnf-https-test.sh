#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp_dir=$(mktemp -d)
server_pid=""
trap 'if [[ -n "$server_pid" ]]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi; rm -rf "$tmp_dir"' EXIT

mkdir "$tmp_dir/bin" "$tmp_dir/repository-api" "$tmp_dir/repository-rpm"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=localhost' \
    -keyout "$tmp_dir/key.pem" -out "$tmp_dir/cert.pem" >/dev/null 2>&1
cat > "$tmp_dir/server.py" <<'EOF'
import http.server
import json
import ssl
import sys

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/api-ok":
            body = json.dumps({
                "tag_name": "v2.0",
                "assets": [{
                    "name": "GitHub-Copilot-linux-x64.rpm",
                    "digest": "sha256:" + "0" * 64,
                    "browser_download_url": "https://github.com/github/app/releases/download/v2.0/GitHub-Copilot-linux-x64.rpm",
                }],
            }).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(302)
            self.send_header("Location", "http://127.0.0.1:1/insecure")
            self.send_header("Content-Length", "0")
            self.end_headers()

    def log_message(self, format, *args):
        pass

server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
server.socket = context.wrap_socket(server.socket, server_side=True)
with open(sys.argv[3], "w") as port:
    port.write(str(server.server_port))
server.serve_forever()
EOF
python3 "$tmp_dir/server.py" "$tmp_dir/cert.pem" "$tmp_dir/key.pem" "$tmp_dir/port" &
server_pid=$!
for _ in {1..100}; do
    [[ -s "$tmp_dir/port" ]] && break
    sleep 0.1
done
[[ -s "$tmp_dir/port" ]]
export TEST_PORT=$(cat "$tmp_dir/port")

cat > "$tmp_dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
args=("$@")
for ((index=0; index<${#args[@]}; index++)); do
    if [[ "${args[$index]}" == https://api.github.com/* ]]; then
        args[$index]="https://127.0.0.1:$TEST_PORT/api-$API_MODE"
    elif [[ "${args[$index]}" == https://github.com/* ]]; then
        args[$index]="https://127.0.0.1:$TEST_PORT/rpm"
    fi
done
exec /usr/bin/curl --insecure "${args[@]}"
EOF
cat > "$tmp_dir/bin/rpm" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    -q) echo 1.0 ;;
    --eval)
        if [[ "$2" == '%{_host_cpu}' ]]; then echo x86_64; else echo -1; fi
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
source "$repo_dir/dnf/refresh-repository.sh"

export API_MODE=redirect
if refresh_repository "$tmp_dir/repository-api" none 2>"$tmp_dir/api-error"; then
    echo "An HTTP API redirect was accepted" >&2
    exit 1
fi
if ! grep -qiE 'protocol.*http.*disabled' "$tmp_dir/api-error"; then
    cat "$tmp_dir/api-error" >&2
    exit 1
fi

export API_MODE=ok
if refresh_repository "$tmp_dir/repository-rpm" none 2>"$tmp_dir/rpm-error"; then
    echo "An HTTP RPM redirect was accepted" >&2
    exit 1
fi
if ! grep -qiE 'protocol.*http.*disabled' "$tmp_dir/rpm-error"; then
    cat "$tmp_dir/rpm-error" >&2
    exit 1
fi
echo "HTTPS redirect tests passed"
