# Secrets for slowmonster application
# DB credentials, JWT keys stored in Secrets Manager

resource "aws_secretsmanager_secret" "config" {
  name = "${var.project_name}-config"

  tags = {
    Name    = "${var.project_name}-config"
    Project = var.project_name
  }
}

resource "aws_secretsmanager_secret_version" "config" {
  secret_id = aws_secretsmanager_secret.config.id
  secret_string = jsonencode({
    db_host         = data.terraform_remote_state.shared.outputs.aurora_cluster_endpoint
    db_port         = data.terraform_remote_state.shared.outputs.aurora_cluster_port
    db_dbname       = data.terraform_remote_state.shared.outputs.aurora_database_name
    db_user         = var.slowmonster_db_user
    db_password     = var.slowmonster_db_password
    jwt_private_key = var.jwt_private_key
    jwt_public_key  = var.jwt_public_key
  })
}

# Look up the bastion IAM role from shared infrastructure
data "aws_iam_role" "bastion" {
  name = "nutrits-shared-bastion-role"
}

# Grant the bastion IAM role access to this secret and S3 artifacts
resource "aws_iam_role_policy" "bastion_secrets" {
  name = "${var.project_name}-bastion-access"
  role = data.aws_iam_role.bastion.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = [
          aws_secretsmanager_secret.config.arn
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject"
        ]
        Resource = [
          "${data.terraform_remote_state.shared.outputs.artifacts_bucket_arn}/${var.project_name}/*"
        ]
      }
    ]
  })
}
