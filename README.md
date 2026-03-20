# deploy shared infra changes
```bash
cd tf/shared
terraform plan
terraform apply
```

# deploy environment infra changes
```bash
cd tf/nutrits/\[prod\|staging]
terraform plan
terraform apply
```

# get website url
```bash
cd tf/environments/\[prod\|staging]
terraform output -raw website_url
```
