# Observability: CloudWatch Logs → Loki forwarder Lambda
# Replaces Grafana Alloy on the bastion with CloudWatch agent + Lambda forwarding

# ============================================================================
# CloudWatch Log Group
# ============================================================================

resource "aws_cloudwatch_log_group" "server" {
  name              = "/slowmonster/server"
  retention_in_days = 14

  tags = {
    Project = var.project_name
  }
}

resource "aws_cloudwatch_log_group" "mcp" {
  name              = "/slowmonster/mcp"
  retention_in_days = 14

  tags = {
    Project = var.project_name
  }
}

# ============================================================================
# Loki Forwarder Lambda
# ============================================================================

resource "aws_iam_role" "loki_forwarder" {
  name = "${var.project_name}-loki-forwarder-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "loki_forwarder_basic_execution" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
  role       = aws_iam_role.loki_forwarder.name
}

resource "aws_lambda_function" "loki_forwarder" {
  s3_bucket        = data.terraform_remote_state.shared.outputs.artifacts_bucket_name
  s3_key           = "loki-forwarder/${var.loki_forwarder_version}/loki_forwarder.zip"
  function_name    = "${var.project_name}-loki-forwarder"
  role             = aws_iam_role.loki_forwarder.arn
  handler          = "bootstrap"
  runtime          = "provided.al2023"
  timeout          = 30
  memory_size      = 128

  environment {
    variables = {
      LOKI_URL      = var.grafana_loki_url
      LOKI_USERNAME = var.grafana_loki_username
      LOKI_API_KEY  = var.grafana_loki_api_key
      ENVIRONMENT   = "shared"
    }
  }
}

# ============================================================================
# Subscription Filter: CloudWatch Logs → Lambda
# ============================================================================

resource "aws_lambda_permission" "allow_cloudwatch_logs" {
  statement_id  = "AllowExecutionFromCloudWatchLogs"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.loki_forwarder.function_name
  principal     = "logs.amazonaws.com"
  source_arn    = "${aws_cloudwatch_log_group.server.arn}:*"
}

resource "aws_cloudwatch_log_subscription_filter" "to_loki" {
  name            = "${var.project_name}-server-to-loki"
  log_group_name  = aws_cloudwatch_log_group.server.name
  filter_pattern  = ""
  destination_arn = aws_lambda_function.loki_forwarder.arn

  depends_on = [aws_lambda_permission.allow_cloudwatch_logs]
}

# ============================================================================
# Bastion IAM: CloudWatch Logs write access for the CW agent
# ============================================================================

resource "aws_iam_role_policy" "bastion_cloudwatch_logs" {
  name = "${var.project_name}-bastion-cloudwatch-logs"
  role = data.aws_iam_role.bastion.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogStreams"
        ]
        Resource = [
          aws_cloudwatch_log_group.server.arn,
          "${aws_cloudwatch_log_group.server.arn}:*",
          aws_cloudwatch_log_group.mcp.arn,
          "${aws_cloudwatch_log_group.mcp.arn}:*"
        ]
      }
    ]
  })
}

resource "aws_lambda_permission" "mcp_allow_cloudwatch_logs" {
  statement_id  = "AllowExecutionFromCloudWatchLogsMCP"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.loki_forwarder.function_name
  principal     = "logs.amazonaws.com"
  source_arn    = "${aws_cloudwatch_log_group.mcp.arn}:*"
}

resource "aws_cloudwatch_log_subscription_filter" "mcp_to_loki" {
  name            = "${var.project_name}-mcp-to-loki"
  log_group_name  = aws_cloudwatch_log_group.mcp.name
  filter_pattern  = ""
  destination_arn = aws_lambda_function.loki_forwarder.arn

  depends_on = [aws_lambda_permission.mcp_allow_cloudwatch_logs]
}
