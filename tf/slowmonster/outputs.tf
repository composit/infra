output "secret_arn" {
  description = "ARN of the slowmonster config secret"
  value       = aws_secretsmanager_secret.config.arn
}

output "grpc_port_prod" {
  description = "gRPC port for production"
  value       = var.grpc_port_prod
}

output "grpc_port_staging" {
  description = "gRPC port for staging"
  value       = var.grpc_port_staging
}
