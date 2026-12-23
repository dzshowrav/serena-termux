#!/usr/bin/env bash
set -euo pipefail

SERENA_REF="${1:-main}"
CID="serena-twb-$(date +%s)"

mkdir -p dist .pip-cache .cargo-cache
chmod -R a+rwX dist .pip-cache .cargo-cache

cleanup() {
  docker rm -f "$CID" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker run --platform linux/arm64 --name "$CID" \
  -v "$PWD:/work:ro" \
  -v "$PWD/.pip-cache:/data/data/com.termux/files/home/.cache/pip" \
  -v "$PWD/.cargo-cache:/data/data/com.termux/files/home/.cargo" \
  -e SERENA_REF="$SERENA_REF" \
  termux/termux-docker:latest \
  bash /work/scripts/build-in-termux.sh "$SERENA_REF"

docker cp "$CID:/data/data/com.termux/files/home/dist/." dist/
ls -lh dist/
