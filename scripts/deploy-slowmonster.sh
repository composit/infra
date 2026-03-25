#!/usr/bin/env bash
set -euo pipefail

env="${1:-}"
if [ "$env" != "staging" ] && [ "$env" != "prod" ]; then
  echo "Usage: $0 <staging|prod>"
  exit 1
fi

cd "$(dirname "$0")/../tf/slowmonster"

export TF_VAR_jwt_private_key=$(pass show "slowmonster/${env}/jwt-private-key")
export TF_VAR_jwt_public_key=$(pass show "slowmonster/${env}/jwt-public-key")
export TF_VAR_slowmonster_db_user="slowmonster"
export TF_VAR_slowmonster_db_password=$(pass show "nutrits/nutritsdb/slowmonster/password")

terraform apply
