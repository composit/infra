# Variables for shared infrastructure

variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Name of the project, used for resource naming"
  type        = string
  default     = "nutrits"
}

variable "vpc_cidr" {
  description = "CIDR block for VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "availability_zones" {
  description = "List of availability zones (minimum 2 required for Aurora)"
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
}

variable "db_name" {
  description = "Name of the database"
  type        = string
  default     = "nutritsdb"
}

variable "db_username" {
  description = "Username for the database"
  type        = string
  default     = "dbadmin"
}

variable "db_password" {
  description = "Password for the database"
  type        = string
  sensitive   = true
}

variable "skip_final_snapshot" {
  description = "Skip final snapshot when destroying RDS cluster"
  type        = bool
  default     = false
}

variable "tailscale_auth_key" {
  description = "Tailscale auth key for bastion to join tailnet"
  type        = string
  sensitive   = true
}

# Identity Center admin user
variable "admin_email" {
  description = "Email address for the Identity Center admin user"
  type        = string
}

variable "admin_given_name" {
  description = "Given (first) name for the Identity Center admin user"
  type        = string
}

variable "admin_family_name" {
  description = "Family (last) name for the Identity Center admin user"
  type        = string
}

# Grafana Loki credentials for log forwarding from bastion
variable "grafana_loki_url" {
  description = "Grafana Cloud Loki push endpoint URL"
  type        = string
  sensitive   = true
}

variable "grafana_loki_username" {
  description = "Grafana Cloud Loki username"
  type        = string
  sensitive   = true
}

variable "grafana_loki_api_key" {
  description = "Grafana Cloud Loki API key"
  type        = string
  sensitive   = true
}
