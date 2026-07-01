# Shared Host for Database Access
# Single host serves all environments - connect to appropriate schema

resource "aws_security_group" "host_sg" {
  name        = "${var.project_name}-shared-bastion-sg"
  description = "Security group for shared database bastion host"
  vpc_id      = aws_vpc.main.id

  # Allow SSH from Tailscale network only
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["100.64.0.0/10"]
    description = "SSH access via Tailscale"
  }

  # Allow all outbound traffic
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # The slowmonster stack (tf/slowmonster/security.tf) attaches additional
  # ingress to THIS security group via standalone aws_security_group_rule
  # resources (ALB -> app ports 8080/8081/9090/9091, ALB + Tailscale -> gRPC
  # 50051/50052). Inline ingress/egress blocks are AUTHORITATIVE: without this
  # ignore_changes, every `terraform apply` of this shared stack reconciles the
  # SG back to the inline rules above and REVOKES those cross-stack rules,
  # taking all slowmonster envs offline (this is what happened 2026-06-06).
  # Ignoring ingress/egress makes the SG non-authoritative so the inline rules
  # above seed it on create, but cross-stack standalone rules then survive.
  # NOTE: with ignore_changes set, later edits to the inline blocks above won't
  # apply — manage rule changes via standalone aws_security_group_rule instead.
  lifecycle {
    ignore_changes = [ingress, egress]
  }

  tags = {
    Name = "${var.project_name}-shared-host-sg"
  }
}

# Allow host to access Aurora
resource "aws_security_group_rule" "aurora_from_host" {
  type                     = "ingress"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.host_sg.id
  security_group_id        = aws_security_group.aurora_sg.id
  description              = "Allow PostgreSQL access from host"
}

# IAM role for host instance
resource "aws_iam_role" "host_role" {
  name = "${var.project_name}-shared-bastion-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-shared-host-role"
  }
}

# Attach SSM policy for Systems Manager access
resource "aws_iam_role_policy_attachment" "host_ssm" {
  role       = aws_iam_role.host_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Allow host to read secrets (Tailscale auth key)
# App-specific permissions (Secrets Manager, S3) are in per-app terraform modules
resource "aws_iam_role_policy" "host_secrets" {
  name = "${var.project_name}-shared-bastion-secrets"
  role = aws_iam_role.host_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = [
          aws_secretsmanager_secret.tailscale_auth_key.arn,
          aws_secretsmanager_secret.grafana_loki_config.arn,
        ]
      }
    ]
  })
}

# Allow the bastion to run DB migrations dispatched by CI:
#   - read the DB-admin secret (host/port/username/password)
#   - download the migrate bundle from the artifacts bucket
resource "aws_iam_role_policy" "host_migrate" {
  name = "${var.project_name}-shared-bastion-migrate"
  role = aws_iam_role.host_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadDBSecret"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = [aws_secretsmanager_secret.db_password.arn]
      },
      {
        Sid      = "ReadMigrateBundle"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["${aws_s3_bucket.artifacts.arn}/migrate/*"]
      }
    ]
  })
}

# Publish the DB-admin secret id so CI (which cannot list secrets) can tell the
# bastion which secret to read. Mirrors /shared/bastion-instance-id.
resource "aws_ssm_parameter" "db_secret_id" {
  name  = "/shared/db-secret-id"
  type  = "String"
  value = aws_secretsmanager_secret.db_password.id
}

# Tailscale auth key in Secrets Manager
resource "aws_secretsmanager_secret" "tailscale_auth_key" {
  name = "${var.project_name}-shared-tailscale-auth-key"

  tags = {
    Name = "${var.project_name}-shared-tailscale-auth-key"
  }
}

resource "aws_secretsmanager_secret_version" "tailscale_auth_key" {
  secret_id     = aws_secretsmanager_secret.tailscale_auth_key.id
  secret_string = var.tailscale_auth_key
}

# Instance profile for host
resource "aws_iam_instance_profile" "host_profile" {
  name = "${var.project_name}-shared-bastion-profile"
  role = aws_iam_role.host_role.name
}

# Get latest Amazon Linux 2023 AMI
data "aws_ami" "amazon_linux_2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Shared database host EC2 instance
resource "aws_instance" "host" {
  ami                    = data.aws_ami.amazon_linux_2023.id
  instance_type          = "t3.small"
  subnet_id              = aws_subnet.public[0].id
  vpc_security_group_ids = [aws_security_group.host_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.host_profile.name
  key_name               = "jokey"

  # The AL2023 AMI defaults to a 2 GiB root volume, which filled with
  # unrotated /var/log/slowmonster/*.log and wedged the host on 2026-06-26
  # (SSM could no longer write, so every deploy silently failed and rolled
  # back). 20 GiB plus logrotate (see setup-host-for-slowmonster) keeps it
  # comfortably bounded. Grown in place — increasing volume_size is an
  # in-place EBS modify, not a host replacement.
  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  user_data = <<-EOF
    #!/bin/bash
    set -e

    # Update system
    yum update -y

    # Install and start SSM agent for Amazon Linux 2023
    yum install -y amazon-ssm-agent
    systemctl enable amazon-ssm-agent
    systemctl start amazon-ssm-agent

    # Install PostgreSQL client
    yum install -y postgresql15

    # Install Tailscale
    curl -fsSL https://tailscale.com/install.sh | sh

    # Retrieve auth key from Secrets Manager and join tailnet
    TAILSCALE_AUTH_KEY=$(aws secretsmanager get-secret-value \
      --secret-id ${aws_secretsmanager_secret.tailscale_auth_key.id} \
      --query SecretString --output text \
      --region ${var.aws_region})

    tailscale up --authkey="$TAILSCALE_AUTH_KEY" --ssh --accept-dns=false --hostname=bastion
  EOF

  tags = {
    Name = "${var.project_name}-shared-host"
  }

  # `ami` resolves to the LATEST Amazon Linux 2023 image via the data source
  # above, so without this ignore_changes every AL2023 release makes the next
  # `terraform apply` of this shared stack REPLACE the host. The replacement
  # runs only user_data (no slowmonster provisioning), so it comes up bare and
  # the ALB has no healthy target -> slowmonster.com 503s until the host is
  # re-run through `setup-host-for-slowmonster` + `deploy` (this is what
  # happened 2026-06-25). Ignoring `ami` keeps the host a pet: AMI upgrades are
  # now a deliberate, manual taint/replace followed by re-provisioning.
  lifecycle {
    ignore_changes = [user_data, ami]
  }
}

# Grafana Loki credentials for Alloy log forwarding
resource "aws_secretsmanager_secret" "grafana_loki_config" {
  name = "${var.project_name}-shared-grafana-loki-config"

  tags = {
    Name = "${var.project_name}-shared-grafana-loki-config"
  }
}

resource "aws_secretsmanager_secret_version" "grafana_loki_config" {
  secret_id = aws_secretsmanager_secret.grafana_loki_config.id
  secret_string = jsonencode({
    url      = var.grafana_loki_url
    username = var.grafana_loki_username
    api_key  = var.grafana_loki_api_key
  })
}

# Store host instance ID in SSM so deploy scripts can look it up
resource "aws_ssm_parameter" "host_instance_id" {
  name  = "/shared/bastion-instance-id"
  type  = "String"
  value = aws_instance.host.id
}
