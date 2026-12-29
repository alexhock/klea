#!/usr/bin/env bash
# Run in a disposable Ubuntu container without host networking or tools.
set -euo pipefail
prefix="$HOME/.local/share/klea-linux"
export PATH="$prefix:$PATH"
if (( EUID != 0 )); then cd "$(mktemp -d)"; fi

# A client must never attach to a backend left by another test.
if (( $# )); then
    [[ $# == 1 && $EUID != 0 ]] || exit 2
    "$prefix/venv/bin/python" - <<'PY'
import errno
import socket

for port in (8006, 7860):
    with socket.socket() as sock:
        if sock.connect_ex(("127.0.0.1", port)) != errno.ECONNREFUSED:
            raise SystemExit(f"Unexpected listener or connection error on {port}")
PY
    echo "Cold start: $1 (backend and web ports closed)"
    case $1 in
        headless)
            timeout 300 klea headless --user-id install-test --thread-id first-chat \
                "What is two plus two? Reply with just the number." > first-run.log
            cat first-run.log
            grep -Ei '^[[:space:]]*(4|four)[.!]?[[:space:]]*
            exit 0 ;;
        web) exec klea web --no-open --nicegui-url 127.0.0.1:7860 ;;
        terminal) exec bash /src/scripts/terminal-smoke.sh ;;
        reinstall)
            sha256sum "$prefix/defaults.env" > defaults.sha
            stat -c '%i %Y' "$prefix/tools/bin/"{uv,ollama} > before
            /src/install.sh
            stat -c '%i %Y' "$prefix/tools/bin/"{uv,ollama} | diff before -
            sha256sum -c defaults.sha
            klea-serve --host 127.0.0.1 --port 8006 &
            server=$!
            trap 'kill "$server" 2>/dev/null || true' EXIT
            curl -fsS --retry 60 --retry-connrefused --retry-delay 1 --max-time 5 \
                http://127.0.0.1:8006/health/ready
            "$prefix/venv/bin/python" - <<'PY'
from pathlib import Path

import httpx

history = httpx.get("http://127.0.0.1:8006/chat/install-test/first-chat/messages")
messages = history.raise_for_status().json()
expected = (Path.home() / "first-answer.txt").read_text().strip()
if not any(m["role"] == "user" and "What is two plus two?" in m["content"] for m in messages):
    raise SystemExit("First question missing after reinstall")
if not any(m["role"] in ("assistant", "agent") and m["content"].strip() == expected
           for m in messages):
    raise SystemExit("First answer missing after reinstall")
print("First conversation preserved after reinstall")
PY
            timeout 300 klea headless --user-id install-test --thread-id second-chat \
                "What is three plus three? Reply with just the number." > answer.txt
            cat answer.txt
            grep -Eiq '^[[:space:]]*(6|six)[.!]?[[:space:]]*$' answer.txt
            exit 0 ;;
        *) exit 2 ;;
    esac
fi

if (( EUID == 0 )); then
    for tool in curl zstd uv ollama; do
        if command -v "$tool"; then echo "Unexpected preinstalled $tool"; exit 1; fi
    done
    [[ ! -s /etc/ssl/certs/ca-certificates.crt && ! -e /home/ubuntu/.local/share/klea-linux ]]
    echo "Clean Ubuntu: no curl, CA bundle, zstd, uv, Ollama or Klea"
    /src/install.sh --as-user ubuntu --pull
    exec runuser -u ubuntu -- bash "$0"
fi
[[ -O $prefix/venv && -O $prefix/tools/bin/ollama && -O $prefix/tools/bin/uv ]]
[[ -s /etc/ssl/certs/ca-certificates.crt ]]
command -v curl
command -v zstd
echo "Klea and both tools belong to $(id -un)"
"$prefix/tools/bin/uv" --version
"$prefix/tools/bin/ollama" --version
curl -fsS http://127.0.0.1:11434/api/version
echo
# Avoid importing from the checkout or picking up a sample profile.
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
 first-run.log > "$HOME/first-answer.txt"
            [[ $(wc -l < "$HOME/first-answer.txt") == 1 ]]
            exit 0 ;;
        web) exec klea web --no-open --nicegui-url 127.0.0.1:7860 ;;
        terminal) exec bash /src/scripts/terminal-smoke.sh ;;
        reinstall)
            sha256sum "$prefix/defaults.env" > defaults.sha
            stat -c '%i %Y' "$prefix/tools/bin/"{uv,ollama} > before
            /src/install.sh
            stat -c '%i %Y' "$prefix/tools/bin/"{uv,ollama} | diff before -
            sha256sum -c defaults.sha
            klea-serve --host 127.0.0.1 --port 8006 &
            server=$!
            trap 'kill "$server" 2>/dev/null || true' EXIT
            curl -fsS --retry 60 --retry-connrefused --retry-delay 1 --max-time 5 \
                http://127.0.0.1:8006/health/ready
            "$prefix/venv/bin/python" - <<'PY'
from pathlib import Path

import httpx

history = httpx.get("http://127.0.0.1:8006/chat/install-test/first-chat/messages")
messages = history.raise_for_status().json()
expected = (Path.home() / "first-answer.txt").read_text().strip()
if not any(m["role"] in ("assistant", "agent") and m["content"].strip() == expected
           for m in messages):
    raise SystemExit("First answer missing after reinstall")
print("First conversation preserved after reinstall")
PY
            timeout 300 klea headless --user-id install-test --thread-id second-chat \
                "What is three plus three? Reply with just the number." > answer.txt
            cat answer.txt
            grep -Eiq '^[[:space:]]*(6|six)[.!]?[[:space:]]*$' answer.txt
            exit 0 ;;
        *) exit 2 ;;
    esac
fi

if (( EUID == 0 )); then
    for tool in curl zstd uv ollama; do
        if command -v "$tool"; then echo "Unexpected preinstalled $tool"; exit 1; fi
    done
    [[ ! -s /etc/ssl/certs/ca-certificates.crt && ! -e /home/ubuntu/.local/share/klea-linux ]]
    echo "Clean Ubuntu: no curl, CA bundle, zstd, uv, Ollama or Klea"
    /src/install.sh --as-user ubuntu --pull
    exec runuser -u ubuntu -- bash "$0"
fi
[[ -O $prefix/venv && -O $prefix/tools/bin/ollama && -O $prefix/tools/bin/uv ]]
[[ -s /etc/ssl/certs/ca-certificates.crt ]]
command -v curl
command -v zstd
echo "Klea and both tools belong to $(id -un)"
"$prefix/tools/bin/uv" --version
"$prefix/tools/bin/ollama" --version
curl -fsS http://127.0.0.1:11434/api/version
echo
# Avoid importing from the checkout or picking up a sample profile.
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
