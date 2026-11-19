# CI Deploy User for sr.ht builds
# Scoped to: upload artifacts, update Lambda functions, deploy frontend

locals {
  ci_lambda_functions = [
    "arn:aws:lambda:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:function:${var.project_name}-staging-bedrock-processor",
    "arn:aws:lambda:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:function:${var.project_name}-staging-usda-nutrition-mcp",
    "arn:aws:lambda:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:function:${var.project_name}-prod-bedrock-processor",
    "arn:aws:lambda:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:function:${var.project_name}-prod-usda-nutrition-mcp",
  ]

  ci_frontend_buckets = [
    "arn:aws:s3:::${var.project_name}-frontend-staging",
    "arn:aws:s3:::${var.project_name}-frontend-prod",
  ]

  ci_cloudfront_distributions = [
    "arn:aws:cloudfront::${data.aws_caller_identity.current.account_id}:distribution/*",
  ]
}

resource "aws_iam_user" "ci_deploy" {
  name = "${var.project_name}-ci-deploy"
  path = "/"

  tags = {
    Project = var.project_name
    Purpose = "sr.ht CI deployment"
  }
}

resource "aws_iam_policy" "ci_deploy" {
  name        = "${var.project_name}-ci-deploy-policy"
  description = "Policy for sr.ht CI to build, publish, and deploy nutrits"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # Upload and read build artifacts
      {
        Sid    = "ArtifactsBucket"
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:GetObject",
          "s3:ListBucket"
        ]
        Resource = [
          aws_s3_bucket.artifacts.arn,
          "${aws_s3_bucket.artifacts.arn}/*"
        ]
      },
      # Update Lambda function code
      {
        Sid    = "LambdaDeploy"
        Effect = "Allow"
        Action = [
          "lambda:UpdateFunctionCode",
          "lambda:GetFunction"
        ]
        Resource = local.ci_lambda_functions
      },
      # Deploy frontend to S3
      {
        Sid    = "FrontendDeploy"
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:GetObject",
          "s3:DeleteObject",
          "s3:ListBucket"
        ]
        Resource = flatten([
          local.ci_frontend_buckets,
          [for b in local.ci_frontend_buckets : "${b}/*"]
        ])
      },
      # Invalidate CloudFront caches after UI deploy
      {
        Sid    = "CloudFrontInvalidation"
        Effect = "Allow"
        Action = [
          "cloudfront:CreateInvalidation",
          "cloudfront:GetInvalidation",
          "cloudfront:ListInvalidations"
        ]
        Resource = local.ci_cloudfront_distributions
      },
      # deploy-ui looks up the distribution ID by origin before syncing.
      # ListDistributions does not support resource-level permissions, so it
      # must be granted on "*" (it only exposes distribution metadata).
      {
        Sid      = "CloudFrontListDistributions"
        Effect   = "Allow"
        Action   = ["cloudfront:ListDistributions"]
        Resource = "*"
      },
      # Read shared config from SSM (e.g. host instance ID) and the per-env
      # API Gateway URL that the UI build bakes into the bundle as VITE_API_URL
      # (scripts/deploy-ui.sh). Without the /nutrits/*/api-gateway-url grant the
      # build silently fell back to a placeholder URL and shipped a broken SPA.
      {
        Sid    = "SSMGetParameters"
        Effect = "Allow"
        Action = [
          "ssm:GetParameter"
        ]
        Resource = [
          "arn:aws:ssm:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:parameter/shared/*",
          "arn:aws:ssm:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:parameter/nutrits/*/api-gateway-url"
        ]
      },
      # Deploy to host via SSM
      {
        Sid    = "SSMSendCommand"
        Effect = "Allow"
        Action = [
          "ssm:SendCommand"
        ]
        Resource = [
          "arn:aws:ssm:${data.aws_region.current.name}::document/AWS-RunShellScript",
          aws_instance.host.arn
        ]
      },
      {
        Sid    = "SSMGetCommandInvocation"
        Effect = "Allow"
        Action = [
          "ssm:GetCommandInvocation"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_user_policy_attachment" "ci_deploy" {
  user       = aws_iam_user.ci_deploy.name
  policy_arn = aws_iam_policy.ci_deploy.arn
}

resource "aws_iam_access_key" "ci_deploy" {
  user = aws_iam_user.ci_deploy.name
}

# Store credentials in SSM for easy retrieval
resource "aws_ssm_parameter" "ci_deploy_access_key" {
  name  = "/${var.project_name}/ci/deploy/access-key-id"
  type  = "SecureString"
  value = aws_iam_access_key.ci_deploy.id

  tags = {
    Project = var.project_name
    Purpose = "sr.ht CI deployment"
  }
}

resource "aws_ssm_parameter" "ci_deploy_secret_key" {
  name  = "/${var.project_name}/ci/deploy/secret-access-key"
  type  = "SecureString"
  value = aws_iam_access_key.ci_deploy.secret

  tags = {
    Project = var.project_name
    Purpose = "sr.ht CI deployment"
  }
}
