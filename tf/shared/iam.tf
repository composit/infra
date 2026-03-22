# Shared IAM Resources
# CloudWatch/Grafana users that don't need to be per-environment

# Standalone managed policy for CloudWatch logs access
resource "aws_iam_policy" "cloudwatch_logs_reader_policy" {
  name        = "${var.project_name}-shared-cloudwatch-logs-reader-policy"
  description = "Policy to allow reading CloudWatch logs and metrics"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:DescribeLogGroups",
          "logs:DescribeLogStreams",
          "logs:GetLogEvents",
          "logs:FilterLogEvents",
          "logs:StartQuery",
          "logs:StopQuery",
          "logs:DescribeQueries",
          "logs:GetQueryResults"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "cloudwatch:DescribeAlarmsForMetric",
          "cloudwatch:DescribeAlarmHistory",
          "cloudwatch:DescribeAlarms",
          "cloudwatch:ListMetrics",
          "cloudwatch:GetMetricStatistics",
          "cloudwatch:GetMetricData"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:DescribeTags",
          "ec2:DescribeInstances",
          "ec2:DescribeRegions",
          "tag:GetResources"
        ]
        Resource = "*"
      }
    ]
  })
}

# Grafana CloudWatch reader user (shared across environments)
resource "aws_iam_user" "grafana_cloudwatch_reader" {
  name = "${var.project_name}-shared-grafana-logs-reader"
  path = "/"

  tags = {
    Project = var.project_name
    Purpose = "Grafana CloudWatch Integration"
  }
}

resource "aws_iam_user_policy_attachment" "grafana_logs_reader_attachment" {
  user       = aws_iam_user.grafana_cloudwatch_reader.name
  policy_arn = aws_iam_policy.cloudwatch_logs_reader_policy.arn
}

resource "aws_iam_access_key" "grafana_cloudwatch_key" {
  user = aws_iam_user.grafana_cloudwatch_reader.name
}

# CLI CloudWatch reader user (shared across environments)
resource "aws_iam_user" "cloudwatch_cli_reader" {
  name = "${var.project_name}-shared-cloudwatch-cli-reader"
  path = "/"

  tags = {
    Project = var.project_name
    Purpose = "CLI CloudWatch Logs Access"
  }
}

resource "aws_iam_user_policy_attachment" "cli_logs_reader_attachment" {
  user       = aws_iam_user.cloudwatch_cli_reader.name
  policy_arn = aws_iam_policy.cloudwatch_logs_reader_policy.arn
}

resource "aws_iam_access_key" "cloudwatch_cli_key" {
  user = aws_iam_user.cloudwatch_cli_reader.name
}

# ==========================================================================
# IAM Identity Center (SSO)
# ==========================================================================

data "aws_ssoadmin_instances" "this" {}

locals {
  sso_instance_arn   = tolist(data.aws_ssoadmin_instances.this.arns)[0]
  identity_store_id  = tolist(data.aws_ssoadmin_instances.this.identity_store_ids)[0]
}

# Permission set: full admin access with 4-hour sessions
resource "aws_ssoadmin_permission_set" "admin" {
  name             = "AdministratorAccess"
  instance_arn     = local.sso_instance_arn
  session_duration = "PT4H"
}

resource "aws_ssoadmin_managed_policy_attachment" "admin" {
  instance_arn       = local.sso_instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.admin.arn
  managed_policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# Admin user in the Identity Center directory
resource "aws_identitystore_user" "admin" {
  identity_store_id = local.identity_store_id

  display_name = "botpile"
  user_name    = "botpile"

  name {
    given_name  = var.admin_given_name
    family_name = var.admin_family_name
  }

  emails {
    value   = var.admin_email
    primary = true
  }
}

# Assign admin user to the admin permission set for this account
resource "aws_ssoadmin_account_assignment" "admin" {
  instance_arn       = local.sso_instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.admin.arn
  principal_id       = aws_identitystore_user.admin.user_id
  principal_type     = "USER"
  target_id          = data.aws_caller_identity.current.account_id
  target_type        = "AWS_ACCOUNT"
}
