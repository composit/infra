variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project name for resource naming"
  type        = string
  default     = "slowmonster"
}

variable "grpc_port_prod" {
  description = "gRPC listen port for production"
  type        = number
  default     = 50051
}

variable "grpc_port_staging" {
  description = "gRPC listen port for staging"
  type        = number
  default     = 50052
}

variable "slowmonster_db_user" {
  description = "Slowmonster database user"
  type        = string
  sensitive   = true
}

variable "slowmonster_db_password" {
  description = "Slowmonster database password"
  type        = string
  sensitive   = true
}

variable "jwt_private_key" {
  description = "EC private key (PEM) for JWT signing"
  type        = string
  sensitive   = true
}

variable "jwt_public_key" {
  description = "EC public key (PEM) for JWT verification"
  type        = string
  sensitive   = true
}

# Observability

variable "grafana_loki_url" {
  description = "Grafana Cloud Loki endpoint URL"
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

variable "loki_forwarder_version" {
  description = "Version (S3 prefix) of the Loki forwarder Lambda artifact"
  type        = string
}
