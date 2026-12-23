#!/usr/bin/env bash
# install.sh — Fast, zero-compile Serena installer for Termux (Android aarch64)
set -euo pipefail

REPO="${SERENA_TERMUX_REPO:-dzshowrav/serena-termux}"
TAG="${SERENA_TERMUX_TAG:-wheels-latest}"
VENV_DIR="${SERENA_VENV_DIR:-$HOME/.local/share/serena-venv}"
LOCAL_BIN="${HOME}/.local/bin"
WHEEL_DIR=""
SETUP_OPENCODE=0
SETUP_CLAUDE=0
PRINT_MCP=0

usage() {
  cat <<EOF
Usage: install.sh [OPTIONS]

Install Serena globally on Termux using prebuilt GitHub Actions Android wheels
(no Rust/C compilation on device).

Options:
  --wheel-dir DIR     Install from a local wheel bundle directory instead of GitHub Release
  --repo OWNER/REPO   Override GitHub wheel repository (default: $REPO)
  --tag TAG           Override release tag (default: $TAG)
  --venv DIR          Override venv path (default: $VENV_DIR)
  --opencode          Configure Serena MCP in ~/.config/opencode/opencode.json
  --claude            Print/configure Claude Code MCP command
  --print-mcp         Print ready-to-paste MCP server config snippets
  -h, --help          Show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --wheel-dir) WHEEL_DIR="${2:?missing dir}"; shift 2 ;;
    --repo) REPO="${2:?missing repo}"; shift 2 ;;
    --tag) TAG="${2:?missing tag}"; shift 2 ;;
    --venv) VENV_DIR="${2:?missing dir}"; shift 2 ;;
    --opencode) SETUP_OPENCODE=1; shift ;;
    --claude) SETUP_CLAUDE=1; shift ;;
    --print-mcp) PRINT_MCP=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

if [ -z "${PREFIX:-}" ] || [ ! -d "${PREFIX:-/nonexistent}" ]; then
  echo "ERROR: \$PREFIX not set or not running inside Termux." >&2
  exit 1
fi

ARCH="$(uname -m)"
if [ "$ARCH" != "aarch64" ]; then
  echo "ERROR: Prebuilt wheels target aarch64; detected $ARCH." >&2
  exit 1
fi

echo "== [1/5] Installing Termux runtime Python packages (no compiler needed)"
pkg install -y \
  python \
  python-pip \
  curl \
  tar \
  python-pillow \
  python-rpds-py \
  python-xlib \
  python-psutil \
  python-cryptography

PY_MINOR="$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
TMP_WORK="${TMPDIR:-$HOME/tmp}/serena-install-$$"
mkdir -p "$TMP_WORK" "$LOCAL_BIN" "$(dirname "$VENV_DIR")"
cleanup() { rm -rf "$TMP_WORK"; }
trap cleanup EXIT

if [ -z "$WHEEL_DIR" ]; then
  echo "== [2/5] Downloading prebuilt Android wheels from $REPO ($TAG)"
  BASE_URL="https://github.com/$REPO/releases/download/$TAG"
  BUNDLE="$TMP_WORK/serena-wheels-android-aarch64.tar.gz"
  MANIFEST="$TMP_WORK/manifest.json"
  SUMS="$TMP_WORK/SHA256SUMS.txt"

  if ! curl -fsSL "$BASE_URL/serena-wheels-android-aarch64.tar.gz" -o "$BUNDLE"; then
    echo "ERROR: Failed to download wheel bundle from $BASE_URL" >&2
    echo "Run the 'Build Serena Termux Wheels' workflow on $REPO first." >&2
    exit 1
  fi

  if curl -fsSL "$BASE_URL/SHA256SUMS.txt" -o "$SUMS"; then
    (cd "$TMP_WORK" && sha256sum -c SHA256SUMS.txt)
  fi

  if curl -fsSL "$BASE_URL/manifest.json" -o "$MANIFEST"; then
    BUILT_PY="$(python3 -c "import json; print(json.load(open('$MANIFEST')).get('python_minor',''))")"
    if [ -n "$BUILT_PY" ] && [ "$BUILT_PY" != "$PY_MINOR" ]; then
      echo "WARN: Bundle was built for Python $BUILT_PY, local Python is $PY_MINOR." >&2
      echo "      Trigger GitHub Actions workflow on $REPO if binary wheels fail ABI check." >&2
    fi
  fi

  WHEEL_DIR="$TMP_WORK/wheels"
  mkdir -p "$WHEEL_DIR"
  tar -xzf "$BUNDLE" -C "$WHEEL_DIR"
else
  echo "== [2/5] Using local wheel directory: $WHEEL_DIR"
fi

echo "== [3/5] Creating isolated venv with --system-site-packages at $VENV_DIR"
rm -rf "$VENV_DIR"
python3 -m venv --system-site-packages "$VENV_DIR"

echo "== [4/5] Installing serena-agent offline from prebuilt wheels"
"$VENV_DIR/bin/pip" install --no-index --find-links "$WHEEL_DIR" serena-agent

echo "== [5/5] Linking global binaries to $PREFIX/bin and $LOCAL_BIN"
for bin in serena serena-agent serena-hooks; do
  if [ -x "$VENV_DIR/bin/$bin" ]; then
    ln -sf "$VENV_DIR/bin/$bin" "$PREFIX/bin/$bin"
    ln -sf "$VENV_DIR/bin/$bin" "$LOCAL_BIN/$bin"
  fi
done

echo "== Verifying installation"
"$VENV_DIR/bin/python" -m pip check
"$VENV_DIR/bin/python" -c "import serena, solidlsp, interprompt; print('Serena imports OK')"
"$PREFIX/bin/serena" --version

if [ "$SETUP_OPENCODE" -eq 1 ]; then
  OC_DIR="$HOME/.config/opencode"
  OC_FILE="$OC_DIR/opencode.json"
  mkdir -p "$OC_DIR"
  python3 - "$OC_FILE" "$PREFIX/bin/serena" <<'PYEOF'
import json, os, sys
path, serena_bin = sys.argv[1], sys.argv[2]
data = {}
if os.path.exists(path):
    with open(path) as f:
        data = json.load(f)
mcp = data.setdefault("mcp", {})
mcp["serena"] = {
    "type": "local",
    "command": [serena_bin, "start-mcp-server"],
    "enabled": True,
}
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
print(f"Updated OpenCode MCP config: {path}")
PYEOF
fi

if [ "$SETUP_CLAUDE" -eq 1 ]; then
  if command -v claude >/dev/null 2>&1; then
    claude mcp add serena -- "$PREFIX/bin/serena" start-mcp-server || true
  else
    echo "Claude CLI not found. Add manually:"
    echo "  claude mcp add serena -- $PREFIX/bin/serena start-mcp-server"
  fi
fi

if [ "$PRINT_MCP" -eq 1 ]; then
  cat <<EOF

MCP launch command:
  $PREFIX/bin/serena start-mcp-server

OpenCode (~/.config/opencode/opencode.json):
  {
    "mcp": {
      "serena": {
        "type": "local",
        "command": ["$PREFIX/bin/serena", "start-mcp-server"],
        "enabled": true
      }
    }
  }
EOF
fi

echo "Done. Run 'serena init' to initialize your global Serena config."
