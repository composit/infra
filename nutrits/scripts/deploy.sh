#!/usr/bin/env bash
set -euo pipefail

env="${1:-}"
if [ "$env" != "staging" ] && [ "$env" != "prod" ]; then
  echo "Usage: $0 <staging|prod>"
  exit 1
fi

cd "$(dirname "$0")/../../tf/nutrits/${env}"

export TF_VAR_jwt_secret=$(pass show "nutrits/${env}/jwt-secret")
export TF_VAR_invite_code=$(pass show "nutrits/${env}/invite-code")
export TF_VAR_usda_api_key=$(pass show "api.data.gov/api-key")
export TF_VAR_grafana_loki_url=$(pass show "grafana/nutrits/loki/url")
export TF_VAR_grafana_loki_username=$(pass show "grafana/nutrits/loki/username")
export TF_VAR_grafana_loki_api_key=$(pass show "grafana/nutrits/loki/api-key")

terraform apply
