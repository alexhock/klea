#!/usr/bin/env bash
# Install the Agent for the current Linux user without modifying system Python.
set -euo pipefail
umask 077
root=$(cd -- "$(dirname -- "$0")" && pwd)
prefix="${XDG_DATA_HOME:-$HOME/.local/share}/klea-linux"
model=''
provider=''
pull=false

fail() { printf 'Klea: %s\n' "$*" >&2; exit 1; }
while (($#)); do
    case $1 in
        --model) model=${2:?Specify an Ollama model name}; shift 2 ;;
        --openai) provider=openai; shift ;;
        --pull) pull=true; shift ;;
        -h|--help)
            echo "Usage: ./install.sh [--model NAME] [--pull] | --openai"
            echo "Default: local Ollama, no API key. --pull downloads a missing model."
            echo "OpenAI: configure your API key in the web interface."
            exit 0 ;;
        *) fail "Unknown option $1. Run ./install.sh --help." ;;
    esac
done
[[ $(uname -s) == Linux && $EUID != 0 ]] || fail "Run as a regular Linux user without sudo."
[[ $prefix == /* ]] || fail "Use an absolute XDG_DATA_HOME."

if [[ -z $provider && -z $model && $pull == false && -f $prefix/defaults.env ]]; then
    if [[ ! -s $prefix/defaults.env ]]; then
        provider=openai
    else
        model=$(sed -n 's/^KLEA_AGENT_CHAT_MODEL=ollama://p' "$prefix/defaults.env")
    fi
fi
provider=${provider:-ollama}
if [[ $provider == openai ]]; then
    [[ $pull == false && -z $model ]] || fail "Use --openai alone."
fi
model=${model:-qwen3:0.6b}
[[ $model =~ ^[a-zA-Z0-9][a-zA-Z0-9._:/-]*$ ]] || fail "Invalid Ollama model name."
command -v uv >/dev/null || fail "Install uv from https://docs.astral.sh/uv/getting-started/installation/ then rerun ./install.sh."
echo "Installing Klea Agent ($provider) in $prefix"
mkdir -p "$prefix"
envdir="$prefix/venv"
if [[ ! -e $envdir ]]; then
    uv venv --python 3.12 "$envdir"
fi
[[ -x $envdir/bin/python ]] || fail "Incomplete environment at $envdir. Check its contents before retrying."
extras=nicegui
if [[ $provider == ollama ]]; then extras=nicegui,ollama; fi
# Build from writable copies even when the source checkout is read-only.
build=$(mktemp -d)
trap 'rm -rf -- "$build"' EXIT
cp -R "$root/agent_pkg" "$root/utils_pkg" "$build/"
uv pip install --python "$envdir/bin/python" --reinstall-package klea-agent \
    --reinstall-package klea-utils "$build/utils_pkg" "$build/agent_pkg[$extras]"
uv pip check --python "$envdir/bin/python"

if [[ $provider == ollama ]]; then
    echo "Checking local Ollama (no API key required)..."
    "$envdir/bin/python" - "$model" "$pull" <<'PY'
import sys

import httpx

model, pull = sys.argv[1:]
try:
    with httpx.Client(base_url="http://127.0.0.1:11434", trust_env=False) as client:
        info = client.post("/api/show", json={"model": model})
        if info.status_code == 404:
            if pull != "true":
                sys.exit(f"Missing model. Run ./install.sh --model {model} --pull to download it.")
            print(f"Downloading {model}...", flush=True)
            result = client.post("/api/pull", json={"model": model, "stream": False}, timeout=1800)
            if result.raise_for_status().json().get("status") != "success":
                sys.exit(f"Ollama could not download {model}. Check disk space and retry.")
            info = client.post("/api/show", json={"model": model})
        info.raise_for_status()
except httpx.ConnectError:
    sys.exit("Install Ollama from https://ollama.com/download/linux and start it with 'ollama serve', then retry.")
except httpx.HTTPError as error:
    sys.exit(f"Ollama check failed for {model}: {error}")
PY
    printf 'KLEA_AGENT_%s_MODEL=ollama:%s\n' CHAT "$model" PLAN "$model" TOOL_PICKER "$model" > "$build/defaults"
else
    echo "Select OpenAI and use Manage API keys in the web interface. Keep keys out of settings files."
    : > "$build/defaults"
fi
mv "$build/defaults" "$prefix/defaults.env"
cat > "$prefix/klea" <<'SH'
#!/usr/bin/env bash
set -eu
base=$(cd -- "$(dirname -- "$0")" && pwd)
export PATH="$base/venv/bin:$PATH"
if [[ ! -f klea_agent.env ]]; then
    export KLEA_AGENT_ENV_FILE="${KLEA_AGENT_ENV_FILE:-$base/defaults.env}"
fi
exec "$base/venv/bin/${0##*/}" "$@"
SH
chmod 700 "$prefix/klea"
cp "$prefix/klea" "$prefix/klea-serve"
printf 'Installed. Start or restart with: %q web\n' "$prefix/klea"
