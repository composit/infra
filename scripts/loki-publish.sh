#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARTIFACT_BUCKET="${ARTIFACT_BUCKET:-nutrits-artifacts}"
VERSION="${LOKI_VERSION:-latest}"

echo "Publishing Loki forwarder to S3..."
aws s3 cp "$REPO_ROOT/build/loki_forwarder.zip" \
  "s3://$ARTIFACT_BUCKET/loki-forwarder/$VERSION/loki_forwarder.zip"
echo "Published loki-forwarder version: $VERSION"
