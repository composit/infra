#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../tf/shared"

export TF_VAR_db_password=$(pass show "nutrits/nutritsdb/dbadmin/password")
export TF_VAR_tailscale_auth_key=$(pass show "nutrits/tailscale-auth-key")
export TF_VAR_grafana_loki_url=$(pass show "grafana/nutrits/loki/url")
export TF_VAR_grafana_loki_username=$(pass show "grafana/nutrits/loki/username")
export TF_VAR_grafana_loki_api_key=$(pass show "grafana/nutrits/loki/api-key")
terraform apply
