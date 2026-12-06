set shell := ["bash", "-euo", "pipefail", "-c"]

repo_root := justfile_directory()

# Secret Service collection (KeePassXC's machine.kdbx) that load-secrets writes
# to. Without an explicit collection, secret-tool stores to the "default" alias,
# and when no database is open KeePassXC answers that by starting its
# create-new-database wizard.
secret_collection := "/org/freedesktop/secrets/collection/machine"

# ---------- Formatting ----------

# Recursively format all Terraform files
format:
    terraform fmt -recursive

# ---------- Deploy: shared infrastructure ----------

# Deploy shared infra (VPC, Aurora, bastion, etc.)
deploy-shared:
    #!/usr/bin/env bash
    set -euo pipefail
    cd "{{ repo_root }}/tf/shared"
    export TF_VAR_db_password=$(secret-tool lookup service infra user matt item dbadmin-password)
    export TF_VAR_tailscale_auth_key=$(secret-tool lookup service infra user matt item tailscale-auth-key)
    export TF_VAR_grafana_loki_url=$(secret-tool lookup service infra user matt item loki-url)
    export TF_VAR_grafana_loki_username=$(secret-tool lookup service infra user matt item loki-username)
    export TF_VAR_grafana_loki_api_key=$(secret-tool lookup service infra user matt item loki-api-key)
    export TF_VAR_admin_email="botpile@slowmo.to"
    export TF_VAR_admin_family_name="Pile"
    export TF_VAR_admin_given_name="Bot"
    terraform apply

# ---------- Deploy: nutrits ----------

# Deploy nutrits (staging or prod)
deploy-nutrits env:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ "{{ env }}" != "staging" && "{{ env }}" != "prod" ]]; then
      echo "Error: env must be 'staging' or 'prod'" >&2
      exit 1
    fi
    cd "{{ repo_root }}/tf/nutrits/{{ env }}"
    if [[ "{{ env }}" == "prod" ]]; then
      export TF_VAR_domain_name="nutrits.composition9.com"
    else
      export TF_VAR_domain_name="staging.nutrits.composition9.com"
    fi
    export TF_VAR_cors_allowed_origin="https://${TF_VAR_domain_name}"
    export TF_VAR_jwt_secret=$(secret-tool lookup service infra user matt item "{{ env }}-jwt-secret")
    export TF_VAR_invite_code=$(secret-tool lookup service infra user matt item "{{ env }}-invite-code")
    export TF_VAR_usda_api_key=$(secret-tool lookup service infra user matt item usda-api-key)
    export TF_VAR_fatsecret_client_id=$(secret-tool lookup service infra user matt item fatsecret-client-id)
    export TF_VAR_fatsecret_client_secret=$(secret-tool lookup service infra user matt item fatsecret-client-secret)
    export TF_VAR_grafana_loki_url=$(secret-tool lookup service infra user matt item loki-url)
    export TF_VAR_grafana_loki_username=$(secret-tool lookup service infra user matt item loki-username)
    export TF_VAR_grafana_loki_api_key=$(secret-tool lookup service infra user matt item loki-api-key)
    terraform apply

# ---------- Deploy: slowmonster ----------

# Deploy slowmonster (staging or prod)
deploy-slowmonster env loki_forwarder_version="latest":
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ "{{ env }}" != "staging" && "{{ env }}" != "prod" ]]; then
      echo "Error: env must be 'staging' or 'prod'" >&2
      exit 1
    fi
    cd "{{ repo_root }}/tf/slowmonster"
    export TF_VAR_jwt_private_key=$(pass show "slowmonster/{{ env }}/jwt-private-key")
    export TF_VAR_jwt_public_key=$(pass show "slowmonster/{{ env }}/jwt-public-key")
    export TF_VAR_slowmonster_db_user="slowmonster"
    export TF_VAR_slowmonster_db_password=$(pass show "nutrits/nutritsdb/slowmonster/password")
    export TF_VAR_grafana_loki_url=$(pass show "grafana/nutrits/loki/url")
    export TF_VAR_grafana_loki_username=$(pass show "grafana/nutrits/loki/username")
    export TF_VAR_grafana_loki_api_key=$(pass show "grafana/nutrits/loki/api-key")
    export TF_VAR_loki_forwarder_version="{{ loki_forwarder_version }}"
    terraform apply

# ---------- Loki forwarder ----------

# Build the Loki forwarder Lambda zip
loki-build:
    #!/usr/bin/env bash
    set -euo pipefail
    BUILD_DIR="{{ repo_root }}/build"
    mkdir -p "$BUILD_DIR"
    echo "Building Loki forwarder Lambda..."
    cd "{{ repo_root }}/loki-forwarder"
    GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -tags lambda.norpc -o "$BUILD_DIR/bootstrap" .
    cd "$BUILD_DIR" && zip -qj loki_forwarder.zip bootstrap && rm bootstrap
    echo "  -> build/loki_forwarder.zip"

# Upload the Loki forwarder Lambda zip to S3
loki-publish version="latest" artifact_bucket="nutrits-artifacts":
    #!/usr/bin/env bash
    set -euo pipefail
    echo "Publishing Loki forwarder to S3..."
    aws s3 cp "{{ repo_root }}/build/loki_forwarder.zip" \
      "s3://{{ artifact_bucket }}/loki-forwarder/{{ version }}/loki_forwarder.zip"
    echo "Published loki-forwarder version: {{ version }}"

# Build and publish the Loki forwarder
loki-release version="latest" artifact_bucket="nutrits-artifacts": loki-build (loki-publish version artifact_bucket)

# ---------- Bastion ----------

# Open an SSM session to the bastion
login-to-bastion:
    aws ssm start-session \
      --target "$(aws ssm get-parameter --name /shared/bastion-instance-id --query Parameter.Value --output text --region us-east-1)" \
      --region us-east-1

# Connect to nutritsdb via SSH tunnel through the bastion
connect-nutritsdb action="start":
    {{ repo_root }}/scripts/connect-nutritsdb {{ action }}

# One-time host setup for slowmonster (prod, staging, or all)
setup-host-for-slowmonster target:
    {{ repo_root }}/scripts/setup-host-for-slowmonster {{ target }}

# Load the secrets from the main KeePassXC db into the secret-store
load-secrets:
    @busctl --user get-property org.freedesktop.secrets '{{ secret_collection }}' org.freedesktop.Secret.Collection Locked 2>/dev/null | grep -qx 'b false' || { echo "ERROR: {{ secret_collection }} is not available. Open and unlock machine.kdbx in KeePassXC first." >&2; exit 1; }
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'nutrits/nutritsdb' --attributes 'Password')" | secret-tool store --collection='{{ secret_collection }}' --label='nutrits/nutritsdb - dbadmin password' service infra user matt item dbadmin-password
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'nutrits - TailScale auth key' --attributes 'Password')" | secret-tool store --collection='{{ secret_collection }}' --label='nutrits - TailScale auth key' service infra user matt item tailscale-auth-key
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'grafana - nutrits - loki' --attributes 'Grafana URL')" | secret-tool store --collection='{{ secret_collection }}' --label='grafana - nutrits - loki - Grafana URL' service infra user matt item loki-url
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'grafana - nutrits - loki' --attributes 'Username')" | secret-tool store --collection='{{ secret_collection }}' --label='grafana - nutrits - loki - Username' service infra user matt item loki-username
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'grafana - nutrits - loki' --attributes 'API key')" | secret-tool store --collection='{{ secret_collection }}' --label='grafana - nutrits - loki - API key' service infra user matt item loki-api-key
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'nutrits - prod' --attributes 'JWT secret')" | secret-tool store --collection='{{ secret_collection }}' --label='nutrits - prod - JWT secret' service infra user matt item prod-jwt-secret
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'nutrits - staging' --attributes 'JWT secret')" | secret-tool store --collection='{{ secret_collection }}' --label='nutrits - staging - JWT secret' service infra user matt item staging-jwt-secret
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'nutrits - prod' --attributes 'invite code')" | secret-tool store --collection='{{ secret_collection }}' --label='nutrits - prod - invite code' service infra user matt item prod-invite-code
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'nutrits - staging' --attributes 'invite code')" | secret-tool store --collection='{{ secret_collection }}' --label='nutrits - staging - invite code' service infra user matt item staging-invite-code
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'api.data.gov api-key' --attributes 'Password')" | secret-tool store --collection='{{ secret_collection }}' --label='api.data.gov api-key' service infra user matt item usda-api-key
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'nutrits - FatSecret' --attributes 'client ID')" | secret-tool store --collection='{{ secret_collection }}' --label='nutrits - FatSecret - client ID' service infra user matt item fatsecret-client-id
    printf '%s' "$(keepassxc-cli show --yubikey 2 ~/passwords/personal.kdbx 'nutrits - FatSecret' --attributes 'client secret')" | secret-tool store --collection='{{ secret_collection }}' --label='nutrits - FatSecret - client secret' service infra user matt item fatsecret-client-secret
