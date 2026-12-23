#!/usr/bin/env bash
set -euo pipefail

SERENA_REF="${1:-main}"
DIST="$HOME/dist"
SRC="$HOME/serena-src"
WHEEL_DIR="$HOME/wheels"
VERIFY_VENV="$HOME/verify-venv"

rm -rf "$DIST" "$SRC" "$WHEEL_DIR" "$VERIFY_VENV"
mkdir -p "$DIST" "$WHEEL_DIR"

export TMPDIR="${TMPDIR:-$HOME/tmp}"
mkdir -p "$TMPDIR"

echo "== [1/5] Installing Termux toolchain and system Python packages"
yes | pkg update -y >/dev/null 2>&1 || apt-get update -y
pkg install -y \
  python \
  python-pip \
  git \
  clang \
  rust \
  binutils \
  maturin \
  openssl \
  libffi \
  pkg-config \
  python-pillow \
  python-rpds-py \
  python-xlib \
  python-psutil \
  python-cryptography

PY_MINOR="$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
export ANDROID_API_LEVEL=24
export CARGO_BUILD_JOBS=4
export MAKEFLAGS=-j4
export PYTHONUNBUFFERED=1
export PIP_PROGRESS_BAR=off

echo "== [2/5] Cloning oraios/serena ($SERENA_REF)"
git clone --depth 1 --branch "$SERENA_REF" https://github.com/oraios/serena.git "$SRC" 2>/dev/null || {
  git clone https://github.com/oraios/serena.git "$SRC"
  git -C "$SRC" checkout "$SERENA_REF"
}
SERENA_SHA="$(git -C "$SRC" rev-parse --short HEAD)"

# Termux ships Android-patched psutil (>=7.2.2) and cryptography (>=51.0.1).
# Relax exact pins so the built serena-agent wheel cleanly uses Termux packages.
sed -i 's/"psutil==7\.0\.0"/"psutil>=7.0.0"/; s/"cryptography==50\.0\.0"/"cryptography>=50.0.0"/' "$SRC/pyproject.toml"
SERENA_VER="$(python3 -c "import tomllib; print(tomllib.load(open('$SRC/pyproject.toml','rb'))['project']['version'])")"

echo "== [3/5] Resolving non-Termux dependencies and building wheels (ANDROID_API_LEVEL=$ANDROID_API_LEVEL, Python $PY_MINOR)"
BUILD_VENV="$HOME/build-venv"
BUILD_DEPS="$HOME/build-deps"
rm -rf "$BUILD_VENV" "$BUILD_DEPS"
mkdir -p "$BUILD_DEPS"
python3 -m venv --system-site-packages "$BUILD_VENV"

# Build maturin wheel once if not already cached so isolated pip build envs reuse it
if ls "$HOME/.cache/pip"/maturin-*.whl >/dev/null 2>&1; then
  cp "$HOME/.cache/pip"/maturin-*.whl "$BUILD_DEPS/"
else
  echo "== [3a/5] Pre-building maturin wheel for isolated PEP 517 builds"
  "$BUILD_VENV/bin/python" -m pip wheel --wheel-dir "$BUILD_DEPS" "maturin>=1.9,<2.0"
  cp "$BUILD_DEPS"/maturin-*.whl "$HOME/.cache/pip/" 2>/dev/null || true
fi
export PIP_FIND_LINKS="$BUILD_DEPS"

"$BUILD_VENV/bin/python" -m pip install --dry-run --report "$HOME/report.json" "$SRC"

REQS_TXT="$HOME/wheels-reqs.txt"
python3 - "$HOME/report.json" "$REQS_TXT" <<'PYEOF'
import json, sys
report = json.load(open(sys.argv[1]))
lines = []
for item in report.get("install", []):
    meta = item.get("metadata", {})
    name = meta.get("name", "")
    ver = meta.get("version", "")
    if not name or not ver:
        continue
    if name.lower().replace("_", "-") == "serena-agent":
        continue
    lines.append(f"{name}=={ver}")
with open(sys.argv[2], "w") as f:
    f.write("\n".join(sorted(set(lines))) + "\n")
print(f"Resolved {len(lines)} packages to wheel (skipping Termux system packages)")
PYEOF

"$BUILD_VENV/bin/python" -m pip wheel --no-deps --wheel-dir "$WHEEL_DIR" "$SRC"
"$BUILD_VENV/bin/python" -m pip wheel --no-deps --wheel-dir "$WHEEL_DIR" -r "$REQS_TXT"

echo "== [4/5] Verifying clean offline install inside --system-site-packages venv"
python3 -m venv --system-site-packages "$VERIFY_VENV"
"$VERIFY_VENV/bin/pip" install --no-index --find-links "$WHEEL_DIR" serena-agent
"$VERIFY_VENV/bin/python" -m pip check
"$VERIFY_VENV/bin/python" -c "import serena, solidlsp, interprompt, pydantic_core, jiter, tiktoken, regex, psutil, cryptography; print('VERIFY IMPORTS OK')"
"$VERIFY_VENV/bin/serena" --version
"$VERIFY_VENV/bin/serena-hooks" --help >/dev/null

echo "== [5/5] Packaging bundle and checksums"
tar -czf "$DIST/serena-wheels-android-aarch64.tar.gz" -C "$WHEEL_DIR" .
(cd "$DIST" && sha256sum serena-wheels-android-aarch64.tar.gz > SHA256SUMS.txt)

cat > "$DIST/manifest.env" <<EOF
py_minor=$PY_MINOR
serena_version=$SERENA_VER
serena_sha=$SERENA_SHA
EOF

cat > "$DIST/manifest.json" <<EOF
{
  "serena_version": "$SERENA_VER",
  "serena_sha": "$SERENA_SHA",
  "python_minor": "$PY_MINOR",
  "arch": "aarch64",
  "android_api_level": 24,
  "built_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF

ls -lh "$DIST"
