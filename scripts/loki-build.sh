#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$REPO_ROOT/build"
mkdir -p "$BUILD_DIR"

echo "Building Loki forwarder Lambda..."
cd "$REPO_ROOT/loki-forwarder"
GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -tags lambda.norpc -o "$BUILD_DIR/bootstrap" .
cd "$BUILD_DIR" && zip -qj loki_forwarder.zip bootstrap && rm bootstrap
echo "  -> build/loki_forwarder.zip"
