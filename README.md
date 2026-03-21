# deploy shared infra changes
```bash
cd tf/shared
export TF_VAR_db_password=$(pass show "aws/nutrits/db-password")
export TF_VAR_tailscale_auth_key=$(pass show "nutrits/tailscale-auth-key")
terraform plan
terraform apply
```

# deploy staging infra changes
```bash
cd tf/nutrits/staging
export TF_VAR_jwt_secret=$(pass show "nutrits/staging/jwt-secret")
export TF_VAR_invite_code=$(pass show "nutrits/staging/invite-code")
export TF_VAR_usda_api_key=$(pass show "api.data.gov/api-key")
export TF_VAR_grafana_loki_url=$(pass show "grafana/nutrits/loki/url")
export TF_VAR_grafana_loki_username=$(pass show "grafana/nutrits/loki/username")
export TF_VAR_grafana_loki_api_key=$(pass show "grafana/nutrits/loki/api-key")
terraform plan
terraform apply
```

# deploy prod infra changes
```bash
cd tf/nutrits/staging
export TF_VAR_jwt_secret=$(pass show "nutrits/prod/jwt-secret")
export TF_VAR_invite_code=$(pass show "nutrits/prod/invite-code")
export TF_VAR_usda_api_key=$(pass show "api.data.gov/api-key")
export TF_VAR_grafana_loki_url=$(pass show "grafana/nutrits/loki/url")
export TF_VAR_grafana_loki_username=$(pass show "grafana/nutrits/loki/username")
export TF_VAR_grafana_loki_api_key=$(pass show "grafana/nutrits/loki/api-key")
terraform plan
terraform apply
```

# get website url
```bash
cd tf/environments/\[prod\|staging]
terraform output -raw website_url
```
