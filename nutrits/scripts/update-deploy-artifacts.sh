#!/usr/bin/env bash

# set a specific version in the env or default to latest if not set
local loki_ver="${ARTIFACT_LOKI_VERSION:-latest}"

echo "Resolving artifact hashes..."

compute_s3_hash() {
    local bucket="$1"
    local key="$2"
    local tmpfile
    tmpfile=$(mktemp)
    if ! aws s3 cp "s3://$bucket/$key" "$tmpfile" --quiet; then
        echo "Error: Failed to download s3://$bucket/$key" >&2
        rm -f "$tmpfile"
        return 1
    fi
    openssl dgst -sha256 -binary "$tmpfile" | openssl enc -base64
    rm -f "$tmpfile"
}

ARTIFACT_BUCKET="nutrits-artifacts"

local loki_hash
loki_hash=$(compute_s3_hash "$ARTIFACT_BUCKET" "loki-forwarder/$loki_ver/loki_forwarder.zip")

export TF_VAR_loki_forwarder_version="$loki_ver"
export TF_VAR_loki_forwarder_hash="$loki_hash"

echo "Artifact versions resolved:"
echo "  loki-forwarder: $loki_ver"
