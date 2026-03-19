#!/usr/bin/env bash

# Consolidated deploy script for NutriTS (Modular Architecture)
# Uses git tags to track deployments and detect changes
# Supports: shared infrastructure, prod, staging environments

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$SCRIPT_DIR"

# Target selection (default to prod for backward compatibility)
TARGET="${1:-prod}"

if [[ "$TARGET" != "shared" && "$TARGET" != "prod" && "$TARGET" != "staging" && "$TARGET" != "bootstrap" ]]; then
    echo -e "${RED}Error: Invalid target '$TARGET'${NC}"
    echo "Usage: $0 [shared|prod|staging|bootstrap]"
    echo ""
    echo "Targets:"
    echo "  bootstrap  - Create S3 bucket and DynamoDB table for Terraform state (one-time)"
    echo "  shared     - Deploy shared infrastructure (VPC, Aurora, bastion)"
    echo "  prod       - Deploy production environment"
    echo "  staging    - Deploy staging environment"
    exit 1
fi

echo -e "${BLUE}Target: ${GREEN}$TARGET${NC}"
echo ""

# Git tag names for tracking deployments
LAMBDA_TAG="deployed-lambdas-${TARGET}"
TERRAFORM_TAG="deployed-terraform-${TARGET}"
UI_TAG="deployed-ui-${TARGET}"

# Pass paths for secrets (shared across environments)
DB_PASS_PATH="aws/nutrits/db-password"
USDA_API_KEY_PATH="api.data.gov/api-key"
GRAFANA_LOKI_URL_PATH="grafana/nutrits/loki/url"
GRAFANA_LOKI_USERNAME_PATH="grafana/nutrits/loki/username"
GRAFANA_LOKI_API_KEY_PATH="grafana/nutrits/loki/api-key"

# Environment-specific secret paths
get_jwt_secret_path() {
    local env="$1"
    if [ "$env" == "staging" ]; then
        echo "nutrits/staging/jwt-secret"
    else
        echo "nutrits/prod/jwt-secret"
    fi
}

get_invite_code_path() {
    local env="$1"
    if [ "$env" == "staging" ]; then
        echo "nutrits/staging/invite-code"
    else
        echo "nutrits/prod/invite-code"
    fi
}

# --- Helper Functions ---

print_header() {
    echo ""
    echo -e "${BLUE}═══════════════════════════════════════════════════════════${NC}"
    echo -e "${BLUE}  $1${NC}"
    echo -e "${BLUE}═══════════════════════════════════════════════════════════${NC}"
    echo ""
}

check_prerequisites() {
    if ! command -v pass &> /dev/null; then
        echo -e "${RED}Error: 'pass' password manager is not installed${NC}"
        exit 1
    fi

    if ! command -v aws-vault &> /dev/null; then
        echo -e "${RED}Error: 'aws-vault' is not installed${NC}"
        exit 1
    fi

    if ! command -v terraform &> /dev/null; then
        echo -e "${RED}Error: 'terraform' is not installed${NC}"
        exit 1
    fi

    if ! git rev-parse --is-inside-work-tree &> /dev/null; then
        echo -e "${RED}Error: Not inside a git repository${NC}"
        exit 1
    fi
}

load_shared_secrets() {
    echo -e "${YELLOW}Loading shared secrets from pass...${NC}"

    export TF_VAR_db_password=$(pass show "$DB_PASS_PATH")

    local missing=""
    [ -z "$TF_VAR_db_password" ] && missing="$missing db_password"

    if [ -n "$missing" ]; then
        echo -e "${RED}Error: Could not retrieve secrets from pass:${missing}${NC}"
        exit 1
    fi

    echo -e "${GREEN}Shared secrets loaded successfully${NC}"
}

load_environment_secrets() {
    local env="$1"
    echo -e "${YELLOW}Loading secrets from pass for $env...${NC}"

    export TF_VAR_db_password=$(pass show "$DB_PASS_PATH")
    export TF_VAR_jwt_secret=$(pass show "$(get_jwt_secret_path $env)")
    export TF_VAR_usda_api_key=$(pass show "$USDA_API_KEY_PATH")
    export TF_VAR_grafana_loki_url=$(pass show "$GRAFANA_LOKI_URL_PATH")
    export TF_VAR_grafana_loki_username=$(pass show "$GRAFANA_LOKI_USERNAME_PATH")
    export TF_VAR_grafana_loki_api_key=$(pass show "$GRAFANA_LOKI_API_KEY_PATH")
    export TF_VAR_invite_code=$(pass show "$(get_invite_code_path $env)")

    local missing=""
    [ -z "$TF_VAR_db_password" ] && missing="$missing db_password"
    [ -z "$TF_VAR_jwt_secret" ] && missing="$missing jwt_secret"
    [ -z "$TF_VAR_usda_api_key" ] && missing="$missing usda_api_key"
    [ -z "$TF_VAR_grafana_loki_url" ] && missing="$missing grafana_loki_url"
    [ -z "$TF_VAR_grafana_loki_username" ] && missing="$missing grafana_loki_username"
    [ -z "$TF_VAR_grafana_loki_api_key" ] && missing="$missing grafana_loki_api_key"
    [ -z "$TF_VAR_invite_code" ] && missing="$missing invite_code"

    if [ -n "$missing" ]; then
        echo -e "${RED}Error: Could not retrieve secrets from pass:${missing}${NC}"
        exit 1
    fi

    echo -e "${GREEN}Secrets loaded successfully${NC}"
}

has_changes() {
    local tag="$1"
    shift
    local paths=("$@")

    if ! git rev-parse "$tag" &> /dev/null; then
        return 0
    fi

    if git diff --quiet "$tag"..HEAD -- "${paths[@]}" 2>/dev/null; then
        return 1
    else
        return 0
    fi
}

show_changes() {
    local tag="$1"
    shift
    local paths=("$@")

    if git rev-parse "$tag" &> /dev/null; then
        echo -e "${YELLOW}Changes since last deployment:${NC}"
        git diff --stat "$tag"..HEAD -- "${paths[@]}" 2>/dev/null || true
    else
        echo -e "${YELLOW}No previous deployment tag found. Will deploy all.${NC}"
    fi
}

update_tag() {
    local tag="$1"
    git tag -f "$tag" HEAD
    echo -e "${GREEN}Updated deployment tag: $tag${NC}"
}

# --- Artifact Functions ---

ARTIFACT_BUCKET="nutrits-artifacts"

resolve_artifact_version() {
    local component="$1"
    local version="${2:-latest}"

    if [ "$version" == "latest" ]; then
        echo -e "${YELLOW}Using latest artifacts from s3://$ARTIFACT_BUCKET${NC}"
    else
        echo -e "${YELLOW}Using $component artifact version: $version${NC}"
    fi
}

get_artifact_hash() {
    local key="$1"
    aws-vault exec admin -- aws s3api head-object \
        --bucket "$ARTIFACT_BUCKET" \
        --key "$key" \
        --query 'Metadata.sha256' \
        --output text 2>/dev/null || echo ""
}

compute_s3_hash() {
    local bucket="$1"
    local key="$2"
    local tmpfile
    tmpfile=$(mktemp)
    if ! aws-vault exec admin -- aws s3 cp "s3://$bucket/$key" "$tmpfile" --quiet; then
        echo -e "${RED}Error: Failed to download s3://$bucket/$key${NC}" >&2
        rm -f "$tmpfile"
        return 1
    fi
    openssl dgst -sha256 -binary "$tmpfile" | openssl enc -base64
    rm -f "$tmpfile"
}

get_artifact_vars() {
    local server_ver="${ARTIFACT_SERVER_VERSION:-latest}"
    local mcp_ver="${ARTIFACT_MCP_VERSION:-latest}"
    local loki_ver="${ARTIFACT_LOKI_VERSION:-latest}"

    echo -e "${YELLOW}Resolving artifact hashes...${NC}"

    local server_hash mcp_hash loki_hash
    server_hash=$(compute_s3_hash "$ARTIFACT_BUCKET" "server/$server_ver/function.zip")
    mcp_hash=$(compute_s3_hash "$ARTIFACT_BUCKET" "usda-mcp/$mcp_ver/usda-mcp-function.zip")
    loki_hash=$(compute_s3_hash "$ARTIFACT_BUCKET" "loki-forwarder/$loki_ver/loki_forwarder.zip")

    export TF_VAR_server_version="$server_ver"
    export TF_VAR_server_hash="$server_hash"
    export TF_VAR_usda_mcp_version="$mcp_ver"
    export TF_VAR_usda_mcp_hash="$mcp_hash"
    export TF_VAR_loki_forwarder_version="$loki_ver"
    export TF_VAR_loki_forwarder_hash="$loki_hash"

    echo -e "${GREEN}Artifact versions resolved:${NC}"
    echo -e "  server:         $server_ver"
    echo -e "  usda-mcp:       $mcp_ver"
    echo -e "  loki-forwarder: $loki_ver"
}

# --- Deployment Functions ---

deploy_bootstrap() {
    print_header "Deploying Backend Bootstrap (S3 + DynamoDB)"

    cd "$SCRIPT_DIR/tf/backend-bootstrap"

    echo -e "${YELLOW}Initializing Terraform...${NC}"
    aws-vault exec admin -- terraform init

    echo -e "${YELLOW}Planning deployment...${NC}"
    aws-vault exec admin -- terraform plan

    echo ""
    read -p "Do you want to apply these changes? (yes/no): " confirm

    if [ "$confirm" == "yes" ]; then
        aws-vault exec admin -- terraform apply -auto-approve
        echo -e "${GREEN}Backend bootstrap completed${NC}"
        echo ""
        echo -e "${YELLOW}Next steps:${NC}"
        echo "  1. Run: $0 shared"
        echo "  2. Run: $0 prod"
        echo "  3. Run: $0 staging"
    else
        echo -e "${YELLOW}Deployment cancelled${NC}"
    fi

    cd "$SCRIPT_DIR"
}

deploy_shared() {
    print_header "Deploying Shared Infrastructure"

    load_shared_secrets

    cd "$SCRIPT_DIR/tf/shared"

    echo -e "${YELLOW}Initializing Terraform...${NC}"
    aws-vault exec admin -- terraform init

    echo -e "${YELLOW}Planning deployment...${NC}"
    aws-vault exec admin -- terraform plan

    echo ""
    read -p "Do you want to apply these changes? (yes/no): " confirm

    if [ "$confirm" == "yes" ]; then
        aws-vault exec admin -- terraform apply -auto-approve
        cd "$SCRIPT_DIR"
        update_tag "deployed-terraform-shared"
        echo -e "${GREEN}Shared infrastructure deployment completed${NC}"
        return 0
    else
        echo -e "${YELLOW}Deployment cancelled${NC}"
        cd "$SCRIPT_DIR"
        return 1
    fi
}

deploy_environment() {
    local env="$1"
    print_header "Deploying $env Environment"

    load_environment_secrets "$env"
    get_artifact_vars

    cd "$SCRIPT_DIR/tf/environments/$env"

    echo -e "${YELLOW}Initializing Terraform...${NC}"
    aws-vault exec admin -- terraform init

    echo -e "${YELLOW}Planning deployment...${NC}"
    aws-vault exec admin -- terraform plan

    echo ""
    read -p "Do you want to apply these changes? (yes/no): " confirm

    if [ "$confirm" == "yes" ]; then
        aws-vault exec admin -- terraform apply -auto-approve
        cd "$SCRIPT_DIR"
        update_tag "deployed-lambdas-$env"
        update_tag "deployed-terraform-$env"
        echo -e "${GREEN}$env environment deployment completed${NC}"
        return 0
    else
        echo -e "${YELLOW}Deployment cancelled${NC}"
        cd "$SCRIPT_DIR"
        return 1
    fi
}

deploy_environment_terraform_only() {
    local env="$1"
    print_header "Deploying $env Environment (Terraform Only)"

    load_environment_secrets "$env"
    get_artifact_vars

    cd "$SCRIPT_DIR/tf/environments/$env"

    echo -e "${YELLOW}Initializing Terraform...${NC}"
    aws-vault exec admin -- terraform init

    echo -e "${YELLOW}Planning deployment...${NC}"
    aws-vault exec admin -- terraform plan

    echo ""
    read -p "Do you want to apply these changes? (yes/no): " confirm

    if [ "$confirm" == "yes" ]; then
        aws-vault exec admin -- terraform apply -auto-approve
        cd "$SCRIPT_DIR"
        update_tag "deployed-terraform-$env"
        echo -e "${GREEN}$env environment Terraform deployment completed${NC}"
        return 0
    else
        echo -e "${YELLOW}Deployment cancelled${NC}"
        cd "$SCRIPT_DIR"
        return 1
    fi
}

deploy_ui() {
    local env="$1"
    local ui_ver="${ARTIFACT_UI_VERSION:-latest}"
    print_header "Deploying UI - $env (version: $ui_ver)"

    cd "$SCRIPT_DIR/tf/environments/$env"

    echo -e "${YELLOW}Initializing Terraform...${NC}"
    if ! aws-vault exec admin -- terraform init -input=false > /dev/null 2>&1; then
        echo -e "${RED}Error: Terraform init failed${NC}"
        exit 1
    fi

    echo -e "${YELLOW}Reading Terraform outputs...${NC}"
    S3_BUCKET=$(aws-vault exec admin -- terraform output -raw s3_bucket_name 2>&1) || S3_BUCKET=""
    CLOUDFRONT_ID=$(aws-vault exec admin -- terraform output -raw cloudfront_distribution_id 2>&1) || CLOUDFRONT_ID=""

    if [ -z "$S3_BUCKET" ] || [ -z "$CLOUDFRONT_ID" ]; then
        echo -e "${RED}Error: Could not get deployment info from Terraform outputs${NC}"
        echo "Make sure infrastructure is deployed first: $0 $env"
        exit 1
    fi

    echo -e "${GREEN}S3 Bucket: $S3_BUCKET${NC}"
    echo -e "${GREEN}CloudFront ID: $CLOUDFRONT_ID${NC}"

    # Download and extract UI artifact from S3
    local tmpdir
    tmpdir=$(mktemp -d)
    echo -e "${YELLOW}Downloading UI artifact from s3://$ARTIFACT_BUCKET/ui/$ui_ver/ui-dist.tar.gz...${NC}"
    aws-vault exec admin -- aws s3 cp "s3://$ARTIFACT_BUCKET/ui/$ui_ver/ui-dist.tar.gz" "$tmpdir/ui-dist.tar.gz"
    mkdir -p "$tmpdir/dist"
    tar -xzf "$tmpdir/ui-dist.tar.gz" -C "$tmpdir/dist"

    echo -e "${YELLOW}Uploading to S3...${NC}"
    aws-vault exec admin -- aws s3 sync "$tmpdir/dist/" "s3://$S3_BUCKET" --delete --cache-control "max-age=31536000" --exclude "*.html"
    aws-vault exec admin -- aws s3 sync "$tmpdir/dist/" "s3://$S3_BUCKET" --delete --cache-control "max-age=0, no-cache, no-store, must-revalidate" --include "*.html"

    rm -rf "$tmpdir"

    echo -e "${YELLOW}Creating CloudFront invalidation...${NC}"
    INVALIDATION_ID=$(aws-vault exec admin -- aws cloudfront create-invalidation \
        --distribution-id "$CLOUDFRONT_ID" \
        --paths "/*" \
        --query 'Invalidation.Id' \
        --output text)

    cd "$SCRIPT_DIR"

    WEBSITE_URL=$(cd tf/environments/$env && aws-vault exec admin -- terraform output -raw website_url 2>/dev/null || echo "https://$CLOUDFRONT_ID.cloudfront.net")

    echo ""
    echo -e "${GREEN}UI deployment completed${NC}"
    echo -e "  Website URL: ${GREEN}$WEBSITE_URL${NC}"
    echo -e "  CloudFront invalidation: ${GREEN}$INVALIDATION_ID${NC}"
    echo -e "${YELLOW}Note: CloudFront invalidation may take 5-15 minutes${NC}"
}

# --- Main ---

print_header "NutriTS Deployment (Modular) - $TARGET"

check_prerequisites

case $TARGET in
    bootstrap)
        deploy_bootstrap
        ;;
    shared)
        deploy_shared
        ;;
    prod|staging)
        # Paths to check for changes (artifacts are published separately)
        LAMBDA_PATHS=("tf/loki_forwarder.go")
        TERRAFORM_PATHS=("tf/modules/" "tf/environments/$TARGET/" "tf/shared/")
        UI_PATHS=()

        # Detect changes
        lambdas_changed=false
        terraform_changed=false
        ui_changed=false

        if has_changes "$LAMBDA_TAG" "${LAMBDA_PATHS[@]}"; then
            lambdas_changed=true
        fi

        if has_changes "$TERRAFORM_TAG" "${TERRAFORM_PATHS[@]}"; then
            terraform_changed=true
        fi

        if has_changes "$UI_TAG" "${UI_PATHS[@]}"; then
            ui_changed=true
        fi

        # Show status
        echo -e "${BLUE}Deployment Status for $TARGET:${NC}"
        echo ""

        if $lambdas_changed; then
            echo -e "  Lambdas: ${YELLOW}Changes detected${NC}"
        else
            echo -e "  Lambdas: ${GREEN}No changes${NC}"
        fi

        if $terraform_changed; then
            echo -e "  Terraform: ${YELLOW}Changes detected${NC}"
        else
            echo -e "  Terraform: ${GREEN}No changes${NC}"
        fi

        if $ui_changed; then
            echo -e "  UI: ${YELLOW}Changes detected${NC}"
        else
            echo -e "  UI: ${GREEN}No changes${NC}"
        fi

        echo ""

        # Prompt for action
        echo "What would you like to deploy?"
        echo ""
        echo "  1) Infrastructure + Lambdas (Terraform apply with S3 artifacts)"
        echo "  2) UI only (deploy frontend from artifact)"
        echo "  3) Everything (Infrastructure + Lambdas + UI)"
        echo "  4) Exit"
        echo ""
        echo "Set ARTIFACT_SERVER_VERSION, ARTIFACT_MCP_VERSION, ARTIFACT_LOKI_VERSION,"
        echo "ARTIFACT_UI_VERSION env vars to pin versions (default: latest)"
        echo ""
        read -p "Select option [1-4]: " choice

        case $choice in
            1) deploy_environment "$TARGET" ;;
            2) deploy_ui "$TARGET" ;;
            3) deploy_environment "$TARGET" && deploy_ui "$TARGET" ;;
            4) echo "Exiting."; exit 0 ;;
            *) echo "Invalid option. Exiting."; exit 1 ;;
        esac
        ;;
esac

echo ""
echo -e "${GREEN}Deployment complete!${NC}"
