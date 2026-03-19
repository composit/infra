#!/usr/bin/env bash
set -euo pipefail

# Deploy slowmonster to the bastion via Tailscale
#
# Usage: ./deploy/deploy.sh <prod|staging> [bastion-tailscale-hostname]
#
# Prerequisites:
#   - Tailscale connected to the same tailnet as the bastion
#   - AWS CLI configured (for Secrets Manager access)
#   - Go toolchain installed locally

ENV="${1:?Usage: deploy.sh <prod|staging> [bastion-host]}"
BASTION="${2:-bastion}"
REMOTE_DIR="/opt/slowmonster"
SECRET_ID="slowmonster-config"
AWS_REGION="${AWS_REGION:-us-east-1}"

case "$ENV" in
  prod)
    LISTEN_PORT=50051
    DB_SCHEMA="slowmonster_prod"
    ;;
  staging)
    LISTEN_PORT=50052
    DB_SCHEMA="slowmonster_staging"
    ;;
  *)
    echo "Error: environment must be 'prod' or 'staging'" >&2
    exit 1
    ;;
esac

echo "==> Building server binary (linux/amd64)..."
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build \
  -ldflags '-extldflags "-static"' \
  -o "build/server-${ENV}" \
  ./cmd/server

echo "==> Building migrate binary (linux/amd64)..."
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build \
  -ldflags '-extldflags "-static"' \
  -o "build/migrate-${ENV}" \
  ./cmd/migrate

echo "==> Fetching config from Secrets Manager..."
CONFIG=$(aws secretsmanager get-secret-value \
  --secret-id "$SECRET_ID" \
  --query SecretString --output text \
  --region "$AWS_REGION")

DB_HOST=$(echo "$CONFIG" | jq -r '.db_host')
DB_PORT=$(echo "$CONFIG" | jq -r '.db_port')
DB_NAME=$(echo "$CONFIG" | jq -r '.db_dbname')
DB_USER=$(echo "$CONFIG" | jq -r '.db_user')
DB_PASS=$(echo "$CONFIG" | jq -r '.db_password')

echo "==> Ensuring remote directory and user exist..."
ssh "$BASTION" "
  sudo id -u slowmonster &>/dev/null || sudo useradd -r -s /sbin/nologin slowmonster
  sudo mkdir -p ${REMOTE_DIR}/keys
  sudo chown -R slowmonster:slowmonster ${REMOTE_DIR}
"

echo "==> Writing JWT keys to bastion..."
echo "$CONFIG" | jq -r '.jwt_private_key' | ssh "$BASTION" "sudo tee ${REMOTE_DIR}/keys/${ENV}-private.pem > /dev/null"
echo "$CONFIG" | jq -r '.jwt_public_key' | ssh "$BASTION" "sudo tee ${REMOTE_DIR}/keys/${ENV}-public.pem > /dev/null"
ssh "$BASTION" "sudo chmod 600 ${REMOTE_DIR}/keys/${ENV}-*.pem && sudo chown slowmonster:slowmonster ${REMOTE_DIR}/keys/${ENV}-*.pem"

echo "==> Writing environment file..."
ssh "$BASTION" "sudo tee ${REMOTE_DIR}/${ENV}.env > /dev/null" <<ENVFILE
SLOWMOSRV_LISTEN_PORT=${LISTEN_PORT}
SLOWMOSRV_DB_HOST=${DB_HOST}
SLOWMOSRV_DB_PORT=${DB_PORT}
SLOWMOSRV_DB_DBNAME=${DB_NAME}
SLOWMOSRV_DB_USER=${DB_USER}
SLOWMOSRV_DB_PASSWORD=${DB_PASS}
SLOWMOSRV_DB_SSLMODE=require
SLOWMOSRV_DB_SCHEMA=${DB_SCHEMA}
SLOWMOSRV_PRIVATE_KEY_FILE=${REMOTE_DIR}/keys/${ENV}-private.pem
SLOWMOSRV_PUBLIC_KEY_FILE=${REMOTE_DIR}/keys/${ENV}-public.pem
ENVFILE
ssh "$BASTION" "sudo chmod 600 ${REMOTE_DIR}/${ENV}.env && sudo chown slowmonster:slowmonster ${REMOTE_DIR}/${ENV}.env"

echo "==> Uploading binaries..."
scp "build/server-${ENV}" "${BASTION}:/tmp/server-${ENV}"
scp "build/migrate-${ENV}" "${BASTION}:/tmp/migrate-${ENV}"
ssh "$BASTION" "
  sudo mv /tmp/server-${ENV} ${REMOTE_DIR}/server-${ENV}
  sudo mv /tmp/migrate-${ENV} ${REMOTE_DIR}/migrate-${ENV}
  sudo chmod 755 ${REMOTE_DIR}/server-${ENV} ${REMOTE_DIR}/migrate-${ENV}
  sudo chown slowmonster:slowmonster ${REMOTE_DIR}/server-${ENV} ${REMOTE_DIR}/migrate-${ENV}
"

echo "==> Running database migrations..."
ssh "$BASTION" "
  sudo -u slowmonster ${REMOTE_DIR}/migrate-${ENV} \
    -db 'postgres://${DB_USER}:${DB_PASS}@${DB_HOST}:${DB_PORT}/${DB_NAME}?sslmode=require&search_path=${DB_SCHEMA}' \
    -direction up
"

echo "==> Installing systemd unit..."
scp deploy/systemd/slowmonster@.service "${BASTION}:/tmp/slowmonster@.service"
ssh "$BASTION" "
  sudo mv /tmp/slowmonster@.service /etc/systemd/system/slowmonster@.service
  sudo systemctl daemon-reload
  sudo systemctl enable slowmonster@${ENV}
  sudo systemctl restart slowmonster@${ENV}
"

echo "==> Checking service status..."
ssh "$BASTION" "sudo systemctl status slowmonster@${ENV} --no-pager"

echo ""
echo "Deployed slowmonster ${ENV} on port ${LISTEN_PORT}"
echo "Connect via: slowmo --server ${BASTION}:${LISTEN_PORT}"
