# Shared Bastion Host for Database Access
# Single bastion serves all environments - connect to appropriate schema

resource "aws_security_group" "bastion_sg" {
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

  tags = {
    Name = "${var.project_name}-shared-bastion-sg"
  }
}

# Allow bastion to access Aurora
resource "aws_security_group_rule" "aurora_from_bastion" {
  type                     = "ingress"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.bastion_sg.id
  security_group_id        = aws_security_group.aurora_sg.id
  description              = "Allow PostgreSQL access from bastion"
}

# IAM role for bastion instance
resource "aws_iam_role" "bastion_role" {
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
    Name = "${var.project_name}-shared-bastion-role"
  }
}

# Attach SSM policy for Systems Manager access
resource "aws_iam_role_policy_attachment" "bastion_ssm" {
  role       = aws_iam_role.bastion_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Allow bastion to read secrets (Tailscale auth key)
# App-specific permissions (Secrets Manager, S3) are in per-app terraform modules
resource "aws_iam_role_policy" "bastion_secrets" {
  name = "${var.project_name}-shared-bastion-secrets"
  role = aws_iam_role.bastion_role.id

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

# Instance profile for bastion
resource "aws_iam_instance_profile" "bastion_profile" {
  name = "${var.project_name}-shared-bastion-profile"
  role = aws_iam_role.bastion_role.name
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

# Shared database bastion EC2 instance
resource "aws_instance" "bastion" {
  ami                    = data.aws_ami.amazon_linux_2023.id
  instance_type          = "t3.small"
  subnet_id              = aws_subnet.public[0].id
  vpc_security_group_ids = [aws_security_group.bastion_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.bastion_profile.name
  key_name               = "jokey"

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
    Name = "${var.project_name}-shared-bastion"
  }

  lifecycle {
    ignore_changes = [user_data]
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

# Store bastion instance ID in SSM so deploy scripts can look it up
resource "aws_ssm_parameter" "bastion_instance_id" {
  name  = "/shared/bastion-instance-id"
  type  = "String"
  value = aws_instance.bastion.id
}
