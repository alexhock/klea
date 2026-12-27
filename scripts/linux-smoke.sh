#!/usr/bin/env bash
# Run in a disposable Ubuntu container with uv and a loopback Ollama server.
set -euo pipefail
cd "$(mktemp -d)"
cp -r /src/{agent_pkg,utils_pkg} .
uv venv --python 3.12 .venv
source .venv/bin/activate
uv pip install ./utils_pkg './agent_pkg[ollama,nicegui]'
uv pip check

# Avoid importing from the checkout or picking up a sample profile.
mkdir run
cd run
klea web --help
timeout 60 python - <<'PY'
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

export KLEA_AGENT_CHAT_MODEL=ollama:qwen3:0.6b
export KLEA_AGENT_PLAN_MODEL="$KLEA_AGENT_CHAT_MODEL"
export KLEA_AGENT_TOOL_PICKER_MODEL="$KLEA_AGENT_CHAT_MODEL"
klea-serve --host 127.0.0.1 --port 8006 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
timeout 120 python - <<'PY'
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
grep -Eiq '(^|[^[:alnum:]])(4|four)([^[:alnum:]]|$)' answer.txt
