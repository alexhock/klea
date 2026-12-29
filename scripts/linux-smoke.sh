#!/usr/bin/env bash
# Run in a disposable Ubuntu container without host networking or tools.
set -euo pipefail
if (( EUID == 0 )); then
    for tool in curl zstd uv ollama; do
        if command -v "$tool"; then echo "Unexpected preinstalled $tool"; exit 1; fi
    done
    [[ ! -s /etc/ssl/certs/ca-certificates.crt && ! -e /home/ubuntu/.local/share/klea-linux ]]
    echo "Clean Ubuntu: no curl, CA bundle, zstd, uv, Ollama or Klea"
    /src/install.sh --as-user ubuntu --pull
    exec runuser -u ubuntu -- bash "$0"
fi
cd "$(mktemp -d)"
prefix="$HOME/.local/share/klea-linux"
[[ -O $prefix/venv && -O $prefix/tools/bin/ollama && -O $prefix/tools/bin/uv ]]
[[ -s /etc/ssl/certs/ca-certificates.crt ]]
command -v curl
command -v zstd
echo "Klea and both tools belong to $(id -un)"
"$prefix/tools/bin/uv" --version
"$prefix/tools/bin/ollama" --version
curl -fsS http://127.0.0.1:11434/api/version
echo
stat -c '%i %Y' "$prefix/tools/bin/"{uv,ollama} > before
/src/install.sh
stat -c '%i %Y' "$prefix/tools/bin/"{uv,ollama} | diff before -
echo "Repeat install reused both tools"
export PATH="$prefix:$PATH"

# Avoid importing from the checkout or picking up a sample profile.
mkdir run
cd run
klea web --help
timeout 60 "$prefix/venv/bin/python" - <<'PY'
import asyncio

from fastmcp import Client
from klea_utils.mcp.server.bundled import bundle_server


async def check_tools():
    async with Client(transport=bundle_server) as client:
        tools = await client.list_tools()
        if not tools or not all(isinstance(t.input_schema, dict) for t in tools):
            raise RuntimeError("Missing or invalid bundled MCP tools")
        print(f"Verified {len(tools)} bundled tools")


asyncio.run(check_tools())
PY

klea-serve --host 127.0.0.1 --port 8006 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
timeout 120 "$prefix/venv/bin/python" - <<'PY'
import time

import httpx

with httpx.Client(trust_env=False) as client:
    while True:
        try:
            if client.get("http://127.0.0.1:8006/health/ready").status_code == 200:
                break
        except httpx.TransportError:
            pass
        time.sleep(1)
PY
kill -0 "$server"
timeout 300 klea headless "What is two plus two? Reply with just the number." > answer.txt
kill -0 "$server"
cat answer.txt
grep -Eiq '^[[:space:]]*(4|four)[.!]?[[:space:]]*$' answer.txt
