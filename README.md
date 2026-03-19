# bootstrap
```bash
cd tf/backend-bootstrap
terraform plan
terraform apply
```

# deploy shared
```bash
cd tf/shared
terraform plan
terraform apply
```

# deploy environment
```bash
cd tf/nutrits/\[prod\|staging]
terraform plan
terraform apply
```

# deploy ui
```bash
./nutrits/scripts/deploy-ui.sh
```

# get website url
```bash
cd tf/environments/\[prod\|staging]
terraform output -raw website_url
```
