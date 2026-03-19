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

variable "slowmonster_db_password" {
  description = "Database password for slowmonster user"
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
