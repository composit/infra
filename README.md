# deploy shared infra changes
```bash
cd tf/shared
export TF_VAR_db_password=$(pass show "aws/nutrits/db-password")
export TF_VAR_tailscale_auth_key=$(pass show "nutrits/tailscale-auth-key")
terraform apply
```

# deploy infra changes
```bash
./nutrits/scripts/deploy.sh [staging|prod]
```
