#!/usr/bin/env bash

# set a specific version in the env or default to latest if not set
local server_ver="${ARTIFACT_SERVER_VERSION:-latest}"
local ui_ver="${ARTIFACT_UI_VERSION:-latest}"
local mcp_ver="${ARTIFACT_MCP_VERSION:-latest}"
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

local server_hash ui_hash mcp_hash loki_hash

server_hash=$(compute_s3_hash "$ARTIFACT_BUCKET" "server/$server_ver/function.zip")
ui_hash=$(compute_s3_hash "$ARTIFACT_BUCKET" "ui/$ui_ver/ui-dist.tar.gz")
mcp_hash=$(compute_s3_hash "$ARTIFACT_BUCKET" "usda-mcp/$mcp_ver/usda-mcp-function.zip")
loki_hash=$(compute_s3_hash "$ARTIFACT_BUCKET" "loki-forwarder/$loki_ver/loki_forwarder.zip")

export TF_VAR_server_version="$server_ver"
export TF_VAR_server_hash="$server_hash"
export TF_VAR_ui_version="$ui_ver"
export TF_VAR_ui_hash="$ui_hash"
export TF_VAR_usda_mcp_version="$mcp_ver"
export TF_VAR_usda_mcp_hash="$mcp_hash"
export TF_VAR_loki_forwarder_version="$loki_ver"
export TF_VAR_loki_forwarder_hash="$loki_hash"

echo "Artifact versions resolved:"
echo "  server:         $server_ver"
echo "  ui:             $ui_ver"
echo "  usda-mcp:       $mcp_ver"
echo "  loki-forwarder: $loki_ver"
