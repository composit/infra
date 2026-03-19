#!/usr/bin/env bash

export TF_VAR_db_password=$(pass show "$DB_PASS_PATH")
export TF_VAR_jwt_secret=$(pass show "$(get_jwt_secret_path $env)")
export TF_VAR_usda_api_key=$(pass show "$USDA_API_KEY_PATH")
export TF_VAR_grafana_loki_url=$(pass show "$GRAFANA_LOKI_URL_PATH")
export TF_VAR_grafana_loki_username=$(pass show "$GRAFANA_LOKI_USERNAME_PATH")
export TF_VAR_grafana_loki_api_key=$(pass show "$GRAFANA_LOKI_API_KEY_PATH")
export TF_VAR_invite_code=$(pass show "$(get_invite_code_path $env)")
