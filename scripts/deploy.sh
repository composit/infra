#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../tf/shared"

export TF_VAR_db_password=$(pass show "aws/nutrits/db-password")
export TF_VAR_tailscale_auth_key=$(pass show "nutrits/tailscale-auth-key")
terraform apply
