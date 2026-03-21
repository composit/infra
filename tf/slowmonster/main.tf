# Slowmonster Infrastructure
# gRPC time tracker running on the shared bastion

terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket       = "mr-mattr-terraform-state"
    key          = "v2/slowmonster/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = var.aws_region
}

# Reference the shared infrastructure state (VPC, Aurora, bastion)
data "terraform_remote_state" "shared" {
  backend = "s3"
  config = {
    bucket = "mr-mattr-terraform-state"
    key    = "v2/shared/terraform.tfstate"
    region = "us-east-1"
  }
}
