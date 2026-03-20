#!/usr/bin/env bash

# needed for tf/shared
export TF_VAR_db_password=$(pass show "aws/nutrits/db-password")
export TF_VAR_tailscale_auth_key=$(pass show "nutrits/tailscale-auth-key")

export TF_VAR_usda_api_key=$(pass show "api.data.gov/api-key")
export TF_VAR_grafana_loki_url=$(pass show "grafana/nutrits/loki/url")
export TF_VAR_grafana_loki_username=$(pass show "grafana/nutrits/loki/username")
export TF_VAR_grafana_loki_api_key=$(pass show "grafana/nutrits/loki/api-key")
