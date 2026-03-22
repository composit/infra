# Production environment state configuration

terraform {
  backend "s3" {
    bucket       = "botpile-terraform-state"
    key          = "v2/environments/prod/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}
