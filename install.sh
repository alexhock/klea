#!/usr/bin/env bash
# Install the Agent for the current Linux user without modifying system Python.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")" && pwd)
prefix="${XDG_DATA_HOME:-$HOME/.local/share}/klea-linux"
target=''
args=("$@")
model=''
provider=''
pull=false

fail() { printf 'Klea: %s\n' "$*" >&2; exit 1; }
while (($#)); do
    case $1 in
        --as-user)
            [[ $EUID == 0 && $1 == "${args[0]}" && -z $target ]] || fail "Use --as-user NAME first, as root."
            target=${2:?Specify a non-root account}
            shift 2 ;;
        --model) model=${2:?Specify an Ollama model name}; shift 2 ;;
        --openai) provider=openai; shift ;;
        --pull) pull=true; shift ;;
        -h|--help)
            echo "Usage: ./install.sh [--model NAME] [--pull] | --openai"
            echo "Minimal containers without sudo: run as root with --as-user NAME first."
            echo "Default: local Ollama, no API key. --pull downloads a missing model."
            echo "OpenAI: configure your API key in the web interface."
            exit 0 ;;
        *) fail "Unknown option $1. Run ./install.sh --help." ;;
    esac
done
[[ $(uname -s) == Linux ]] || fail "This installer requires Linux."
if (( EUID == 0 )); then
    [[ -n $target && $(id -u -- "$target") -gt 0 ]] || fail "Run as a regular user or specify --as-user NAME."
fi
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
# Minimal Ubuntu containers have apt but no sudo. Only apt needs root.
missing=()
command -v curl >/dev/null || missing+=(curl)
[[ -s /etc/ssl/certs/ca-certificates.crt || -s /etc/pki/tls/certs/ca-bundle.crt ]] || missing+=(ca-certificates)
if [[ $provider == ollama ]] && ! command -v zstd >/dev/null; then
    missing+=(zstd)
fi
if (( ${#missing[@]} )); then
    command -v apt-get >/dev/null || fail "Install ${missing[*]} with your package manager and retry."
    elevate=()
    if (( EUID != 0 )); then
        command -v sudo >/dev/null || fail "Ask an administrator to install ${missing[*]} and retry."
        elevate=(sudo)
    fi
    echo "Installing missing Ubuntu packages: ${missing[*]}"
    "${elevate[@]}" apt-get update -qq
    "${elevate[@]}" apt-get install -y --no-install-recommends "${missing[@]}"
fi
if (( EUID == 0 )); then
    exec runuser -u "$target" -- "$root/install.sh" "${args[@]:2}"
fi
umask 077
echo "Installing Klea Agent ($provider) in $prefix"
mkdir -p "$prefix"
build=$(mktemp -d)
trap 'rm -rf -- "$build"' EXIT
tools="$prefix/tools"
export PATH="$tools/bin:$PATH"
mkdir -p "$tools/bin"

# Verify official release archives before extraction. Keep tools private to Klea.
download() {
    command -v curl >/dev/null || fail "Install curl and ca-certificates, then retry."
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$1" -o "$build/archive"
    printf '%s  %s\n' "$2" "$build/archive" | sha256sum -c -
}
case $(uname -m) in
    x86_64)
        arch=amd64
        uv_sha=5ef099434875a9c9178db4c6d058b829f9b0619aaf9258ee38dec848acc216b9
        ollama_sha=af4d3fd9162092b20626fcf1c28903d45fffe4b32a58a10343121467122a802d ;;
    aarch64)
        arch=arm64
        uv_sha=8c02faed8eca1fba99194a9ee56c4795ff78d894bb28559cc2898257d7a88fef
        ollama_sha=9be76f2e6c315b9d60b4a4bdcf6620e91bb742ab238f0daffb71a4c8e110aaaa ;;
    *) fail "Automatic installation supports x86_64 and aarch64 Linux." ;;
esac
if ! command -v uv >/dev/null; then
    echo "Installing uv 0.14.0..."
    bundle="uv-$(uname -m)-unknown-linux-gnu"
    download "https://github.com/astral-sh/uv/releases/download/0.14.0/$bundle.tar.gz" "$uv_sha"
    tar -xzf "$build/archive" -C "$tools/bin" --strip-components=1 "$bundle/uv"
fi
envdir="$prefix/venv"
if [[ ! -e $envdir ]]; then
    uv venv --python 3.12 "$envdir"
fi
[[ -x $envdir/bin/python ]] || fail "Incomplete environment at $envdir. Check its contents before retrying."
extras=nicegui,tui
if [[ $provider == ollama ]]; then extras=nicegui,tui,ollama; fi
# Build from writable copies even when the source checkout is read-only.
cp -R "$root/agent_pkg" "$root/utils_pkg" "$build/"
uv pip install --python "$envdir/bin/python" --reinstall-package klea-agent \
    --reinstall-package klea-utils "$build/utils_pkg" "$build/agent_pkg[$extras]"
uv pip check --python "$envdir/bin/python"

if [[ $provider == ollama ]]; then
    if ! command -v ollama >/dev/null; then
        command -v zstd >/dev/null || fail "Install zstd to extract Ollama, then retry."
        echo "Installing Ollama 0.40.26 (about 1.8 GB download)..."
        download "https://github.com/ollama/ollama/releases/download/v0.40.26/ollama-linux-$arch.tar.zst" "$ollama_sha"
        tar --zstd -xf "$build/archive" -C "$tools"
    fi
    cat > "$prefix/start-ollama" <<'START'
#!/usr/bin/env bash
set -eu
base=$(cd -- "$(dirname -- "$0")" && pwd)
export PATH="$base/tools/bin:$PATH"
ready() {
    curl --noproxy '*' -fsS --max-time 2 http://127.0.0.1:11434/api/version 2>/dev/null | grep -q '"version"'
}
if ready; then exit 0; fi
echo "Starting local Ollama..." >&2
OLLAMA_HOST=127.0.0.1:11434 nohup ollama serve > "$base/ollama.log" 2>&1 </dev/null &
for _ in {1..30}; do
    if ready; then exit 0; fi
    sleep 1
done
echo "Ollama did not start. Check $base/ollama.log and port 11434." >&2
exit 1
START
    bash "$prefix/start-ollama"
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
    sys.exit("Ollama stopped responding. Check ollama.log and retry.")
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
if [[ ${KLEA_AGENT_ENV_FILE:-} == "$base/defaults.env" && -s $base/defaults.env ]]; then
    bash "$base/start-ollama"
fi
exec "$base/venv/bin/${0##*/}" "$@"
SH
chmod 700 "$prefix/klea"
cp "$prefix/klea" "$prefix/klea-serve"
printf 'Installed. Start or restart with: %q web\n' "$prefix/klea"
