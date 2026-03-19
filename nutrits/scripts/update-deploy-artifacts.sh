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
        echo -e "${RED}Error: Failed to download s3://$bucket/$key${NC}" >&2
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

deploy_ui() {
	local ui_ver="$1"

	# load UI artifact to a temp directory for deployment
	S3_BUCKET=$(terraform output -raw s3_bucket_name 2>&1) || S3_BUCKET=""
	CLOUDFRONT_ID=$(terraform output -raw cloudfront_distribution_id 2>&1) || CLOUDFRONT_ID=""

	tar -xzf "$tmpdir/ui-dist.tar.gz" -C "$tmpdir/dist"
	aws s3 sync "$tmpdir/dist/" "s3://$S3_BUCKET" --delete --cache-control "max-age=31536000" --exclude "*.html"
	aws s3 sync "$tmpdir/dist/" "s3://$S3_BUCKET" --delete --cache-control "max-age=0, no-cache, no-store, must-revalidate" --include "*.html"

	# force CloudFront to pick up the new files by creating an invalidation
	INVALIDATION_ID=$(aws cloudfront create-invalidation \
	--distribution-id "$CLOUDFRONT_ID" \
	--paths "/*" \
	--query 'Invalidation.Id' \
	--output text)
}

deploy_ui "$ui_ver"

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
