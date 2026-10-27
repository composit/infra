# Lambda App Module
# Contains: Lambda functions, API Gateway, DynamoDB, and related IAM roles

# ============================================================================
# Local Variables for API Gateway CORS Configuration
# ============================================================================

locals {
  # Map of API resources for CORS OPTIONS configuration
  # Key: endpoint name, Value: { resource = resource reference, methods = allowed HTTP methods }
  cors_endpoints = {
    analyze_meal = {
      resource_id = aws_api_gateway_resource.analyze_meal.id
      methods     = "GET,OPTIONS,POST,PUT"
    }
    meals = {
      resource_id = aws_api_gateway_resource.meals.id
      methods     = "DELETE,GET,OPTIONS,POST,PUT"
    }
    meals_reanalyze = {
      resource_id = aws_api_gateway_resource.meals_reanalyze.id
      methods     = "OPTIONS,POST"
    }
    register = {
      resource_id = aws_api_gateway_resource.register.id
      methods     = "OPTIONS,POST"
    }
    login = {
      resource_id = aws_api_gateway_resource.login.id
      methods     = "OPTIONS,POST"
    }
    chat_meals = {
      resource_id = aws_api_gateway_resource.chat_meals.id
      methods     = "OPTIONS,POST"
    }
    job = {
      resource_id = aws_api_gateway_resource.job_id.id
      methods     = "GET,OPTIONS"
    }
    user_goals = {
      resource_id = aws_api_gateway_resource.user_goals.id
      methods     = "GET,PUT,OPTIONS"
    }
    uploads_meal_image = {
      resource_id = aws_api_gateway_resource.uploads_meal_image.id
      methods     = "OPTIONS,POST"
    }
    describe_meal_image = {
      resource_id = aws_api_gateway_resource.describe_meal_image.id
      methods     = "OPTIONS,POST"
    }
    meal_image_url = {
      resource_id = aws_api_gateway_resource.meal_image_url.id
      methods     = "GET,OPTIONS"
    }
    webauthn_register_begin = {
      resource_id = aws_api_gateway_resource.webauthn_register_begin.id
      methods     = "OPTIONS,POST"
    }
    webauthn_register_finish = {
      resource_id = aws_api_gateway_resource.webauthn_register_finish.id
      methods     = "OPTIONS,POST"
    }
    webauthn_login_begin = {
      resource_id = aws_api_gateway_resource.webauthn_login_begin.id
      methods     = "OPTIONS,POST"
    }
    webauthn_login_finish = {
      resource_id = aws_api_gateway_resource.webauthn_login_finish.id
      methods     = "OPTIONS,POST"
    }
    webauthn_credentials = {
      resource_id = aws_api_gateway_resource.webauthn_credentials.id
      methods     = "GET,OPTIONS"
    }
    webauthn_credential_id = {
      resource_id = aws_api_gateway_resource.webauthn_credential_id.id
      methods     = "DELETE,OPTIONS,PATCH"
    }
    days_incomplete = {
      resource_id = aws_api_gateway_resource.days_incomplete.id
      methods     = "GET,OPTIONS,PUT"
    }
  }

  # Map of actual API methods (non-OPTIONS) for method/integration responses
  api_methods = {
    analyze_meal_post = {
      resource_id    = aws_api_gateway_resource.analyze_meal.id
      method_ref     = aws_api_gateway_method.analyze_meal_post
      integration_id = aws_api_gateway_integration.analyze_meal_integration.id
    }
    meals_get = {
      resource_id    = aws_api_gateway_resource.meals.id
      method_ref     = aws_api_gateway_method.meals_get
      integration_id = aws_api_gateway_integration.meals_integration.id
    }
    meals_delete = {
      resource_id    = aws_api_gateway_resource.meals.id
      method_ref     = aws_api_gateway_method.meals_delete
      integration_id = aws_api_gateway_integration.meals_delete_integration.id
    }
    register_post = {
      resource_id    = aws_api_gateway_resource.register.id
      method_ref     = aws_api_gateway_method.register_post
      integration_id = aws_api_gateway_integration.register_integration.id
    }
    login_post = {
      resource_id    = aws_api_gateway_resource.login.id
      method_ref     = aws_api_gateway_method.login_post
      integration_id = aws_api_gateway_integration.login_integration.id
    }
    chat_meals_post = {
      resource_id    = aws_api_gateway_resource.chat_meals.id
      method_ref     = aws_api_gateway_method.chat_meals_post
      integration_id = aws_api_gateway_integration.chat_meals_integration.id
    }
    job_get = {
      resource_id    = aws_api_gateway_resource.job_id.id
      method_ref     = aws_api_gateway_method.job_get
      integration_id = aws_api_gateway_integration.job_integration.id
    }
    user_goals_get = {
      resource_id    = aws_api_gateway_resource.user_goals.id
      method_ref     = aws_api_gateway_method.user_goals_get
      integration_id = aws_api_gateway_integration.user_goals_get_integration.id
    }
    user_goals_put = {
      resource_id    = aws_api_gateway_resource.user_goals.id
      method_ref     = aws_api_gateway_method.user_goals_put
      integration_id = aws_api_gateway_integration.user_goals_put_integration.id
    }
  }
}

# ============================================================================
# DynamoDB Table for async job tracking
# ============================================================================

resource "aws_dynamodb_table" "jobs" {
  name         = "${var.project_name}-${var.environment}-jobs"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "job_id"

  attribute {
    name = "job_id"
    type = "S"
  }

  attribute {
    name = "user_id"
    type = "N"
  }

  global_secondary_index {
    name            = "user_id-index"
    hash_key        = "user_id"
    projection_type = "ALL"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  tags = {
    Name        = "${var.project_name}-${var.environment}-jobs"
    Environment = var.environment
    Project     = var.project_name
  }
}

# Cache for nutrition lookups (barcode + name-search results).
# Keyed by `cache_key` (e.g. "barcode:016000275157" or "search:apple:none").
# TTL written by the Lambda: 30d for barcode, 7d for name search.
resource "aws_dynamodb_table" "nutrition_cache" {
  name         = "${var.project_name}-${var.environment}-nutrition-cache"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "cache_key"

  attribute {
    name = "cache_key"
    type = "S"
  }

  ttl {
    attribute_name = "ttl"
    enabled        = true
  }

  tags = {
    Name        = "${var.project_name}-${var.environment}-nutrition-cache"
    Environment = var.environment
    Project     = var.project_name
  }
}

# Short-lived WebAuthn ceremony sessions (passkey register/login challenges).
# Keyed by `session_id`; TTL written by the Lambda on `expires_at`.
resource "aws_dynamodb_table" "webauthn_sessions" {
  name         = "${var.project_name}-${var.environment}-webauthn-sessions"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "session_id"

  attribute {
    name = "session_id"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  tags = {
    Name        = "${var.project_name}-${var.environment}-webauthn-sessions"
    Environment = var.environment
    Project     = var.project_name
  }
}

# Single-use OAuth authorization codes (MCP OAuth 2.1 server). Keyed by
# `code_hash`; TTL written by the Lambda on `expires_at`.
resource "aws_dynamodb_table" "oauth_codes" {
  name         = "${var.project_name}-${var.environment}-oauth-codes"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "code_hash"

  attribute {
    name = "code_hash"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  tags = {
    Name        = "${var.project_name}-${var.environment}-oauth-codes"
    Environment = var.environment
    Project     = var.project_name
  }
}

# ============================================================================
# Meal image uploads bucket
# ============================================================================
resource "aws_s3_bucket" "meal_images" {
  bucket = "${var.project_name}-${var.environment}-meal-images"
}

resource "aws_s3_bucket_server_side_encryption_configuration" "meal_images" {
  bucket = aws_s3_bucket.meal_images.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "meal_images" {
  bucket                  = aws_s3_bucket.meal_images.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_cors_configuration" "meal_images" {
  bucket = aws_s3_bucket.meal_images.id
  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["PUT", "GET", "HEAD"]
    allowed_origins = [var.cors_allowed_origin]
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "meal_images" {
  bucket = aws_s3_bucket.meal_images.id
  rule {
    id     = "abort-incomplete-multipart"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

# ============================================================================
# FatSecret OAuth credentials (consumed by nutrition_mcp Lambda)
# ============================================================================

resource "aws_secretsmanager_secret" "fatsecret" {
  name = "${var.project_name}/${var.environment}/fatsecret"

  tags = {
    Environment = var.environment
    Project     = var.project_name
  }
}

resource "aws_secretsmanager_secret_version" "fatsecret" {
  secret_id = aws_secretsmanager_secret.fatsecret.id
  secret_string = jsonencode({
    client_id     = var.fatsecret_client_id
    client_secret = var.fatsecret_client_secret
  })
}

# ============================================================================
# IAM Roles and Policies
# ============================================================================

# IAM Role for main Lambda
resource "aws_iam_role" "bedrock_lambda_role" {
  name = "${var.project_name}-${var.environment}-bedrock-lambda-role"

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

resource "aws_iam_role_policy" "bedrock_invoke_policy" {
  name = "${var.project_name}-${var.environment}-bedrock-invoke-policy"
  role = aws_iam_role.bedrock_lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "bedrock:InvokeModel",
          "bedrock:InvokeModelWithResponseStream"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "bedrock:InvokeInlineAgent",
          "bedrock:GetFoundationModel",
          "bedrock:GetInferenceProfile",
          "bedrock:ListFoundationModels"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = ["lambda:InvokeFunction"]
        Resource = [
          aws_lambda_function.usda_mcp.arn,
          aws_lambda_function.nutrition_mcp.arn,
        ]
      },
      # Allow Lambda to invoke itself for async meal processing
      {
        Effect   = "Allow"
        Action   = ["lambda:InvokeFunction"]
        Resource = aws_lambda_function.bedrock_processor.arn
      },
      # Meal images: the Lambda generates presigned PUT (upload) and GET URLs, and
      # reads objects server-side for vision description. Presigned URLs are
      # authorized as this role, so it needs both PutObject and GetObject.
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject"]
        Resource = "${aws_s3_bucket.meal_images.arn}/*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_basic_execution" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
  role       = aws_iam_role.bedrock_lambda_role.name
}

resource "aws_iam_role_policy_attachment" "lambda_vpc_execution" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
  role       = aws_iam_role.bedrock_lambda_role.name
}

resource "aws_iam_role_policy" "lambda_rds_policy" {
  name = "${var.project_name}-${var.environment}-lambda-rds-policy"
  role = aws_iam_role.bedrock_lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "rds:DescribeDBClusters",
          "rds:DescribeDBInstances"
        ]
        Resource = [
          var.aurora_cluster_arn,
          "arn:aws:rds:${var.aws_region}:${var.aws_account_id}:cluster-instance:${var.project_name}-*"
        ]
      },
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = var.db_secret_arn
      }
    ]
  })
}

resource "aws_iam_role_policy" "lambda_dynamodb_policy" {
  name = "${var.project_name}-${var.environment}-lambda-dynamodb-policy"
  role = aws_iam_role.bedrock_lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "dynamodb:PutItem",
          "dynamodb:GetItem",
          "dynamodb:UpdateItem",
          "dynamodb:Query"
        ]
        Resource = [
          aws_dynamodb_table.jobs.arn,
          "${aws_dynamodb_table.jobs.arn}/index/*"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:PutItem",
          "dynamodb:DeleteItem",
          "dynamodb:GetItem"
        ]
        Resource = aws_dynamodb_table.webauthn_sessions.arn
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:PutItem",
          "dynamodb:DeleteItem"
        ]
        Resource = aws_dynamodb_table.oauth_codes.arn
      }
    ]
  })
}

# IAM Role for USDA MCP Lambda
resource "aws_iam_role" "usda_mcp_lambda_role" {
  name = "${var.project_name}-${var.environment}-usda-mcp-lambda-role"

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

resource "aws_iam_role_policy_attachment" "usda_mcp_lambda_basic_execution" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
  role       = aws_iam_role.usda_mcp_lambda_role.name
}

# IAM Role for Nutrition MCP Lambda (multi-provider; runs in VPC for stable
# egress IP so FatSecret IP allowlist works)
resource "aws_iam_role" "nutrition_mcp_lambda_role" {
  name = "${var.project_name}-${var.environment}-nutrition-mcp-lambda-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action    = "sts:AssumeRole"
        Effect    = "Allow"
        Principal = { Service = "lambda.amazonaws.com" }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "nutrition_mcp_basic_execution" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
  role       = aws_iam_role.nutrition_mcp_lambda_role.name
}

resource "aws_iam_role_policy_attachment" "nutrition_mcp_vpc_execution" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
  role       = aws_iam_role.nutrition_mcp_lambda_role.name
}

resource "aws_iam_role_policy" "nutrition_mcp_inline" {
  name = "${var.project_name}-${var.environment}-nutrition-mcp-inline"
  role = aws_iam_role.nutrition_mcp_lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = aws_secretsmanager_secret.fatsecret.arn
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
        ]
        Resource = aws_dynamodb_table.nutrition_cache.arn
      },
    ]
  })
}

# IAM Role for API Gateway CloudWatch logging
resource "aws_iam_role" "api_gateway_cloudwatch_role" {
  name = "${var.project_name}-${var.environment}-api-gateway-cloudwatch-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "apigateway.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "api_gateway_cloudwatch" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonAPIGatewayPushToCloudWatchLogs"
  role       = aws_iam_role.api_gateway_cloudwatch_role.name
}

# ============================================================================
# Lambda Functions
# ============================================================================

resource "aws_lambda_function" "bedrock_processor" {
  s3_bucket     = var.artifact_bucket
  s3_key        = "server/initial/function.zip"
  function_name = "${var.project_name}-${var.environment}-bedrock-processor"
  role          = aws_iam_role.bedrock_lambda_role.arn
  handler       = "bootstrap"
  runtime       = "provided.al2023"
  timeout       = 120
  memory_size   = 512

  vpc_config {
    subnet_ids         = var.private_subnet_ids
    security_group_ids = [var.lambda_security_group_id]
  }

  environment {
    variables = merge({
      DB_HOST                 = var.aurora_endpoint
      DB_NAME                 = var.aurora_database_name
      DB_USER                 = var.aurora_username
      DB_PORT                 = var.aurora_port
      DB_SECRET_ARN           = var.db_secret_arn
      DB_SCHEMA               = var.db_schema
      BEDROCK_MODEL_ID        = var.bedrock_model_id
      JWT_SECRET              = var.jwt_secret
      AWS_ACCOUNT_ID          = var.aws_account_id
      PROJECT_NAME            = var.project_name
      ENVIRONMENT             = var.environment
      AGENT_INSTRUCTION       = var.agent_instruction
      JOBS_TABLE_NAME         = aws_dynamodb_table.jobs.name
      INVITE_CODE             = var.invite_code
      CORS_ALLOWED_ORIGIN     = var.cors_allowed_origin
      MEAL_IMAGES_BUCKET      = aws_s3_bucket.meal_images.id
      BEDROCK_VISION_MODEL_ID = var.bedrock_vision_model_id
      # WebAuthn (passkeys): the RP ID must be the domain the frontend is
      # served from; origins must match the browser origin exactly. The app's
      # validateConfig hard-requires the three RP vars at startup.
      WEBAUTHN_RP_ID           = var.app_domain
      WEBAUTHN_RP_ORIGINS      = "https://${var.app_domain}"
      WEBAUTHN_RP_DISPLAY_NAME = "Nutrits"
      WEBAUTHN_SESSIONS_TABLE  = aws_dynamodb_table.webauthn_sessions.name
      # MCP OAuth 2.1 server. The issuer is the stage base URL; validateConfig
      # hard-requires it at startup. Built from the rest API id rather than
      # aws_api_gateway_stage.main.invoke_url, which would be a dependency cycle
      # (stage -> deployment -> integrations -> this function).
      OAUTH_ISSUER      = "https://${aws_api_gateway_rest_api.nutrits_api.id}.execute-api.${var.aws_region}.amazonaws.com/${var.environment}"
      OAUTH_CODES_TABLE = aws_dynamodb_table.oauth_codes.name
      },
      # Phase F cutover: when enable_nutrition_mcp is true, the bedrock_processor
      # selects the new multi-provider action group instead of legacy USDA MCP.
      # Rollback = set enable_nutrition_mcp = false and re-apply (the env var
      # disappears, Go code falls back to legacy USDA ARN).
      var.enable_nutrition_mcp ? { MCP_LAMBDA_ARN = aws_lambda_function.nutrition_mcp.arn } : {}
    )
  }

  lifecycle {
    ignore_changes = [s3_key, source_code_hash]
  }

  depends_on = [
    aws_iam_role_policy_attachment.lambda_basic_execution,
    aws_iam_role_policy_attachment.lambda_vpc_execution,
  ]
}

resource "aws_lambda_function" "usda_mcp" {
  s3_bucket     = var.artifact_bucket
  s3_key        = "usda-mcp/initial/usda-mcp-function.zip"
  function_name = "${var.project_name}-${var.environment}-usda-nutrition-mcp"
  role          = aws_iam_role.usda_mcp_lambda_role.arn
  handler       = "bootstrap"
  runtime       = "provided.al2023"
  timeout       = 30
  memory_size   = 256

  environment {
    variables = {
      USDA_API_KEY = var.usda_api_key
    }
  }

  lifecycle {
    ignore_changes = [s3_key, source_code_hash]
  }

  depends_on = [
    aws_iam_role_policy_attachment.usda_mcp_lambda_basic_execution,
  ]
}

# Multi-provider nutrition MCP. Runs IN the VPC so outbound traffic egresses
# through the shared NAT EIP, which must be allowlisted in FatSecret.
resource "aws_lambda_function" "nutrition_mcp" {
  s3_bucket     = var.artifact_bucket
  s3_key        = "nutrition-mcp/initial/nutrition-mcp-function.zip"
  function_name = "${var.project_name}-${var.environment}-nutrition-mcp"
  role          = aws_iam_role.nutrition_mcp_lambda_role.arn
  handler       = "bootstrap"
  runtime       = "provided.al2023"
  timeout       = 30
  memory_size   = 256

  vpc_config {
    subnet_ids         = var.private_subnet_ids
    security_group_ids = [var.lambda_security_group_id]
  }

  environment {
    variables = {
      USDA_API_KEY          = var.usda_api_key
      FS_SECRET_ARN         = aws_secretsmanager_secret.fatsecret.arn
      NUTRITION_CACHE_TABLE = aws_dynamodb_table.nutrition_cache.name
    }
  }

  lifecycle {
    ignore_changes = [s3_key, source_code_hash]
  }

  depends_on = [
    aws_iam_role_policy_attachment.nutrition_mcp_basic_execution,
    aws_iam_role_policy_attachment.nutrition_mcp_vpc_execution,
  ]
}

# Allow Bedrock to invoke the USDA MCP Lambda function
# Inline agents use ARN pattern: arn:aws:bedrock:{region}:{account}:agent-alias/INLINE_AGENT/*
resource "aws_lambda_permission" "allow_bedrock" {
  statement_id  = "AllowBedrockInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.usda_mcp.function_name
  principal     = "bedrock.amazonaws.com"
  source_arn    = "arn:aws:bedrock:${var.aws_region}:${var.aws_account_id}:agent-alias/*"
}

# Same for the new nutrition MCP Lambda.
resource "aws_lambda_permission" "allow_bedrock_nutrition" {
  statement_id  = "AllowBedrockInvokeNutrition"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.nutrition_mcp.function_name
  principal     = "bedrock.amazonaws.com"
  source_arn    = "arn:aws:bedrock:${var.aws_region}:${var.aws_account_id}:agent-alias/*"
}

# ============================================================================
# API Gateway
# ============================================================================

resource "aws_api_gateway_rest_api" "nutrits_api" {
  name        = "${var.project_name}-${var.environment}-api"
  description = "Nutrits meal analysis API"

  endpoint_configuration {
    types = ["REGIONAL"]
  }
}

# CloudWatch log group for API Gateway
resource "aws_cloudwatch_log_group" "api_gateway_logs" {
  name              = "/aws/apigateway/${var.project_name}-${var.environment}-api"
  retention_in_days = 14
}

resource "aws_api_gateway_account" "main" {
  cloudwatch_role_arn = aws_iam_role.api_gateway_cloudwatch_role.arn
}

# API Resources
resource "aws_api_gateway_resource" "analyze_meal" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "analyze-meal"
}

resource "aws_api_gateway_resource" "meals" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "meals"
}

resource "aws_api_gateway_resource" "meals_reanalyze" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.meals.id
  path_part   = "reanalyze"
}

resource "aws_api_gateway_resource" "register" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "register"
}

resource "aws_api_gateway_resource" "login" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "login"
}

resource "aws_api_gateway_resource" "chat_meals" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "chat-meals"
}

resource "aws_api_gateway_resource" "jobs" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "jobs"
}

resource "aws_api_gateway_resource" "user" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "user"
}

resource "aws_api_gateway_resource" "user_goals" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.user.id
  path_part   = "goals"
}

resource "aws_api_gateway_resource" "job_id" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.jobs.id
  path_part   = "{jobId}"
}

resource "aws_api_gateway_resource" "uploads" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "uploads"
}

resource "aws_api_gateway_resource" "uploads_meal_image" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.uploads.id
  path_part   = "meal-image"
}

resource "aws_api_gateway_resource" "describe_meal_image" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "describe-meal-image"
}

resource "aws_api_gateway_resource" "meal_id" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.meals.id
  path_part   = "{id}"
}

resource "aws_api_gateway_resource" "meal_image_url" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.meal_id.id
  path_part   = "image-url"
}

# WebAuthn (passkey) resources: /webauthn/{register,login}/{begin,finish},
# /webauthn/credentials and /webauthn/credentials/{id}
resource "aws_api_gateway_resource" "webauthn" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "webauthn"
}

resource "aws_api_gateway_resource" "webauthn_register" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.webauthn.id
  path_part   = "register"
}

resource "aws_api_gateway_resource" "webauthn_register_begin" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.webauthn_register.id
  path_part   = "begin"
}

resource "aws_api_gateway_resource" "webauthn_register_finish" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.webauthn_register.id
  path_part   = "finish"
}

resource "aws_api_gateway_resource" "webauthn_login" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.webauthn.id
  path_part   = "login"
}

resource "aws_api_gateway_resource" "webauthn_login_begin" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.webauthn_login.id
  path_part   = "begin"
}

resource "aws_api_gateway_resource" "webauthn_login_finish" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.webauthn_login.id
  path_part   = "finish"
}

resource "aws_api_gateway_resource" "webauthn_credentials" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.webauthn.id
  path_part   = "credentials"
}

resource "aws_api_gateway_resource" "webauthn_credential_id" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.webauthn_credentials.id
  path_part   = "{id}"
}

# /days/incomplete: per-user calendar days marked as not fully logged.
resource "aws_api_gateway_resource" "days" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "days"
}

resource "aws_api_gateway_resource" "days_incomplete" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.days.id
  path_part   = "incomplete"
}

# MCP OAuth 2.1 authorization server + protected MCP resource. These are
# called server-to-server by MCP clients (e.g. claude.ai), not by the SPA, so
# they have no CORS OPTIONS entries.
#
# /.well-known/{proxy+} covers both metadata documents and their
# stage-suffixed RFC 8414 variants (/.well-known/oauth-authorization-server/prod);
# the Lambda router matches the exact paths.
resource "aws_api_gateway_resource" "well_known" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = ".well-known"
}

resource "aws_api_gateway_resource" "well_known_proxy" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.well_known.id
  path_part   = "{proxy+}"
}

resource "aws_api_gateway_resource" "oauth" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "oauth"
}

resource "aws_api_gateway_resource" "oauth_register" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.oauth.id
  path_part   = "register"
}

resource "aws_api_gateway_resource" "oauth_authorize" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.oauth.id
  path_part   = "authorize"
}

resource "aws_api_gateway_resource" "oauth_token" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_resource.oauth.id
  path_part   = "token"
}

resource "aws_api_gateway_resource" "mcp" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  parent_id   = aws_api_gateway_rest_api.nutrits_api.root_resource_id
  path_part   = "mcp"
}

# API Methods - POST/GET/DELETE
resource "aws_api_gateway_method" "analyze_meal_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.analyze_meal.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "meals_get" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.meals.id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "meals_delete" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.meals.id
  http_method   = "DELETE"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "meals_reanalyze_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.meals_reanalyze.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "register_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.register.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "login_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.login.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "chat_meals_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.chat_meals.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "job_get" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.job_id.id
  http_method   = "GET"
  authorization = "NONE"

  request_parameters = {
    "method.request.path.jobId" = true
  }
}

resource "aws_api_gateway_method" "user_goals_get" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.user_goals.id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "user_goals_put" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.user_goals.id
  http_method   = "PUT"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "uploads_meal_image_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.uploads_meal_image.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "describe_meal_image_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.describe_meal_image.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "meal_image_url_get" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.meal_image_url.id
  http_method   = "GET"
  authorization = "NONE"

  request_parameters = {
    "method.request.path.id" = true
  }
}

# WebAuthn (passkey) methods. Auth is handled inside the Lambda: register/*
# and credentials require a JWT; login/* are public (they ARE the login).
resource "aws_api_gateway_method" "webauthn_register_begin_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.webauthn_register_begin.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "webauthn_register_finish_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.webauthn_register_finish.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "webauthn_login_begin_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.webauthn_login_begin.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "webauthn_login_finish_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.webauthn_login_finish.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "webauthn_credentials_get" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.webauthn_credentials.id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "webauthn_credential_delete" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.webauthn_credential_id.id
  http_method   = "DELETE"
  authorization = "NONE"

  request_parameters = {
    "method.request.path.id" = true
  }
}

resource "aws_api_gateway_method" "webauthn_credential_patch" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.webauthn_credential_id.id
  http_method   = "PATCH"
  authorization = "NONE"

  request_parameters = {
    "method.request.path.id" = true
  }
}

resource "aws_api_gateway_method" "days_incomplete_get" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.days_incomplete.id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "days_incomplete_put" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.days_incomplete.id
  http_method   = "PUT"
  authorization = "NONE"
}

# OAuth/MCP methods. Auth is handled inside the Lambda: discovery, register,
# authorize and token are public by design; /mcp requires an OAuth bearer.
resource "aws_api_gateway_method" "well_known_get" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.well_known_proxy.id
  http_method   = "GET"
  authorization = "NONE"

  request_parameters = {
    "method.request.path.proxy" = true
  }
}

resource "aws_api_gateway_method" "oauth_register_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.oauth_register.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "oauth_authorize_get" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.oauth_authorize.id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "oauth_authorize_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.oauth_authorize.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "oauth_token_post" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.oauth_token.id
  http_method   = "POST"
  authorization = "NONE"
}

# ANY: the MCP streamable-HTTP transport uses POST, GET and DELETE, and the
# SDK handler dispatches on method itself.
resource "aws_api_gateway_method" "mcp_any" {
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = aws_api_gateway_resource.mcp.id
  http_method   = "ANY"
  authorization = "NONE"
}

# API Integrations
resource "aws_api_gateway_integration" "analyze_meal_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.analyze_meal.id
  http_method             = aws_api_gateway_method.analyze_meal_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
  timeout_milliseconds    = 29000 # API Gateway max is 29 seconds
}

resource "aws_api_gateway_integration" "meals_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.meals.id
  http_method             = aws_api_gateway_method.meals_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "meals_delete_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.meals.id
  http_method             = aws_api_gateway_method.meals_delete.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "meals_reanalyze_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.meals_reanalyze.id
  http_method             = aws_api_gateway_method.meals_reanalyze_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
  timeout_milliseconds    = 29000 # API Gateway max is 29 seconds
}

resource "aws_api_gateway_integration" "register_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.register.id
  http_method             = aws_api_gateway_method.register_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "login_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.login.id
  http_method             = aws_api_gateway_method.login_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "chat_meals_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.chat_meals.id
  http_method             = aws_api_gateway_method.chat_meals_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "job_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.job_id.id
  http_method             = aws_api_gateway_method.job_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "user_goals_get_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.user_goals.id
  http_method             = aws_api_gateway_method.user_goals_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "user_goals_put_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.user_goals.id
  http_method             = aws_api_gateway_method.user_goals_put.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "uploads_meal_image_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.uploads_meal_image.id
  http_method             = aws_api_gateway_method.uploads_meal_image_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "describe_meal_image_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.describe_meal_image.id
  http_method             = aws_api_gateway_method.describe_meal_image_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
  timeout_milliseconds    = 29000 # vision Converse call can be slow
}

resource "aws_api_gateway_integration" "meal_image_url_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.meal_image_url.id
  http_method             = aws_api_gateway_method.meal_image_url_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "webauthn_register_begin_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.webauthn_register_begin.id
  http_method             = aws_api_gateway_method.webauthn_register_begin_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "webauthn_register_finish_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.webauthn_register_finish.id
  http_method             = aws_api_gateway_method.webauthn_register_finish_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "webauthn_login_begin_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.webauthn_login_begin.id
  http_method             = aws_api_gateway_method.webauthn_login_begin_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "webauthn_login_finish_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.webauthn_login_finish.id
  http_method             = aws_api_gateway_method.webauthn_login_finish_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "webauthn_credentials_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.webauthn_credentials.id
  http_method             = aws_api_gateway_method.webauthn_credentials_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "webauthn_credential_delete_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.webauthn_credential_id.id
  http_method             = aws_api_gateway_method.webauthn_credential_delete.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "webauthn_credential_patch_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.webauthn_credential_id.id
  http_method             = aws_api_gateway_method.webauthn_credential_patch.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "days_incomplete_get_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.days_incomplete.id
  http_method             = aws_api_gateway_method.days_incomplete_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "days_incomplete_put_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.days_incomplete.id
  http_method             = aws_api_gateway_method.days_incomplete_put.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "well_known_get_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.well_known_proxy.id
  http_method             = aws_api_gateway_method.well_known_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "oauth_register_post_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.oauth_register.id
  http_method             = aws_api_gateway_method.oauth_register_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "oauth_authorize_get_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.oauth_authorize.id
  http_method             = aws_api_gateway_method.oauth_authorize_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "oauth_authorize_post_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.oauth_authorize.id
  http_method             = aws_api_gateway_method.oauth_authorize_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "oauth_token_post_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.oauth_token.id
  http_method             = aws_api_gateway_method.oauth_token_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

resource "aws_api_gateway_integration" "mcp_any_integration" {
  rest_api_id             = aws_api_gateway_rest_api.nutrits_api.id
  resource_id             = aws_api_gateway_resource.mcp.id
  http_method             = aws_api_gateway_method.mcp_any.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.bedrock_processor.invoke_arn
}

# Lambda permission for API Gateway
resource "aws_lambda_permission" "api_gateway_lambda" {
  statement_id  = "AllowExecutionFromAPIGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.bedrock_processor.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.nutrits_api.execution_arn}/*/*"
}

# OPTIONS methods for CORS (consolidated with for_each)
resource "aws_api_gateway_method" "cors_options" {
  for_each      = local.cors_endpoints
  rest_api_id   = aws_api_gateway_rest_api.nutrits_api.id
  resource_id   = each.value.resource_id
  http_method   = "OPTIONS"
  authorization = "NONE"
}

# OPTIONS integrations - MOCK type (consolidated with for_each)
resource "aws_api_gateway_integration" "cors_options_integration" {
  for_each    = local.cors_endpoints
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = each.value.resource_id
  http_method = aws_api_gateway_method.cors_options[each.key].http_method
  type        = "MOCK"
  request_templates = {
    "application/json" = "{\"statusCode\": 200}"
  }
}

# Method responses for OPTIONS (consolidated with for_each)
resource "aws_api_gateway_method_response" "cors_options_response" {
  for_each    = local.cors_endpoints
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = each.value.resource_id
  http_method = aws_api_gateway_method.cors_options[each.key].http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Headers" = true
    "method.response.header.Access-Control-Allow-Methods" = true
    "method.response.header.Access-Control-Allow-Origin"  = true
  }
}

# Integration responses for OPTIONS (consolidated with for_each)
resource "aws_api_gateway_integration_response" "cors_options_integration_response" {
  for_each    = local.cors_endpoints
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = each.value.resource_id
  http_method = aws_api_gateway_method.cors_options[each.key].http_method
  status_code = aws_api_gateway_method_response.cors_options_response[each.key].status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Headers" = "'Content-Type,X-Amz-Date,Authorization,X-Api-Key,X-Amz-Security-Token,X-Correlation-ID'"
    "method.response.header.Access-Control-Allow-Methods" = "'${each.value.methods}'"
    "method.response.header.Access-Control-Allow-Origin"  = "'${var.cors_allowed_origin}'"
  }

  depends_on = [aws_api_gateway_integration.cors_options_integration]
}

# Method responses for actual methods
resource "aws_api_gateway_method_response" "analyze_meal_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.analyze_meal.id
  http_method = aws_api_gateway_method.analyze_meal_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "meals_get_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.meals.id
  http_method = aws_api_gateway_method.meals_get.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "meals_delete_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.meals.id
  http_method = aws_api_gateway_method.meals_delete.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "register_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.register.id
  http_method = aws_api_gateway_method.register_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "login_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.login.id
  http_method = aws_api_gateway_method.login_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "chat_meals_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.chat_meals.id
  http_method = aws_api_gateway_method.chat_meals_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "job_get_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.job_id.id
  http_method = aws_api_gateway_method.job_get.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "user_goals_get_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.user_goals.id
  http_method = aws_api_gateway_method.user_goals_get.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "user_goals_put_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.user_goals.id
  http_method = aws_api_gateway_method.user_goals_put.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "uploads_meal_image_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.uploads_meal_image.id
  http_method = aws_api_gateway_method.uploads_meal_image_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "describe_meal_image_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.describe_meal_image.id
  http_method = aws_api_gateway_method.describe_meal_image_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "meal_image_url_get_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.meal_image_url.id
  http_method = aws_api_gateway_method.meal_image_url_get.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "webauthn_register_begin_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_register_begin.id
  http_method = aws_api_gateway_method.webauthn_register_begin_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "webauthn_register_finish_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_register_finish.id
  http_method = aws_api_gateway_method.webauthn_register_finish_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "webauthn_login_begin_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_login_begin.id
  http_method = aws_api_gateway_method.webauthn_login_begin_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "webauthn_login_finish_post_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_login_finish.id
  http_method = aws_api_gateway_method.webauthn_login_finish_post.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "webauthn_credentials_get_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_credentials.id
  http_method = aws_api_gateway_method.webauthn_credentials_get.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "webauthn_credential_delete_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_credential_id.id
  http_method = aws_api_gateway_method.webauthn_credential_delete.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "webauthn_credential_patch_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_credential_id.id
  http_method = aws_api_gateway_method.webauthn_credential_patch.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "days_incomplete_get_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.days_incomplete.id
  http_method = aws_api_gateway_method.days_incomplete_get.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

resource "aws_api_gateway_method_response" "days_incomplete_put_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.days_incomplete.id
  http_method = aws_api_gateway_method.days_incomplete_put.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = true
  }
}

# Integration responses for actual methods
resource "aws_api_gateway_integration_response" "analyze_meal_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.analyze_meal.id
  http_method = aws_api_gateway_method.analyze_meal_post.http_method
  status_code = aws_api_gateway_method_response.analyze_meal_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.analyze_meal_integration]
}

resource "aws_api_gateway_integration_response" "meals_get_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.meals.id
  http_method = aws_api_gateway_method.meals_get.http_method
  status_code = aws_api_gateway_method_response.meals_get_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.meals_integration]
}

resource "aws_api_gateway_integration_response" "meals_delete_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.meals.id
  http_method = aws_api_gateway_method.meals_delete.http_method
  status_code = aws_api_gateway_method_response.meals_delete_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.meals_delete_integration]
}

resource "aws_api_gateway_integration_response" "register_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.register.id
  http_method = aws_api_gateway_method.register_post.http_method
  status_code = aws_api_gateway_method_response.register_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.register_integration]
}

resource "aws_api_gateway_integration_response" "login_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.login.id
  http_method = aws_api_gateway_method.login_post.http_method
  status_code = aws_api_gateway_method_response.login_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.login_integration]
}

resource "aws_api_gateway_integration_response" "chat_meals_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.chat_meals.id
  http_method = aws_api_gateway_method.chat_meals_post.http_method
  status_code = aws_api_gateway_method_response.chat_meals_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.chat_meals_integration]
}

resource "aws_api_gateway_integration_response" "job_get_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.job_id.id
  http_method = aws_api_gateway_method.job_get.http_method
  status_code = aws_api_gateway_method_response.job_get_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.job_integration]
}

resource "aws_api_gateway_integration_response" "user_goals_get_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.user_goals.id
  http_method = aws_api_gateway_method.user_goals_get.http_method
  status_code = aws_api_gateway_method_response.user_goals_get_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.user_goals_get_integration]
}

resource "aws_api_gateway_integration_response" "user_goals_put_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.user_goals.id
  http_method = aws_api_gateway_method.user_goals_put.http_method
  status_code = aws_api_gateway_method_response.user_goals_put_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.user_goals_put_integration]
}

resource "aws_api_gateway_integration_response" "uploads_meal_image_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.uploads_meal_image.id
  http_method = aws_api_gateway_method.uploads_meal_image_post.http_method
  status_code = aws_api_gateway_method_response.uploads_meal_image_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.uploads_meal_image_integration]
}

resource "aws_api_gateway_integration_response" "describe_meal_image_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.describe_meal_image.id
  http_method = aws_api_gateway_method.describe_meal_image_post.http_method
  status_code = aws_api_gateway_method_response.describe_meal_image_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.describe_meal_image_integration]
}

resource "aws_api_gateway_integration_response" "meal_image_url_get_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.meal_image_url.id
  http_method = aws_api_gateway_method.meal_image_url_get.http_method
  status_code = aws_api_gateway_method_response.meal_image_url_get_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.meal_image_url_integration]
}

resource "aws_api_gateway_integration_response" "webauthn_register_begin_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_register_begin.id
  http_method = aws_api_gateway_method.webauthn_register_begin_post.http_method
  status_code = aws_api_gateway_method_response.webauthn_register_begin_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.webauthn_register_begin_integration]
}

resource "aws_api_gateway_integration_response" "webauthn_register_finish_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_register_finish.id
  http_method = aws_api_gateway_method.webauthn_register_finish_post.http_method
  status_code = aws_api_gateway_method_response.webauthn_register_finish_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.webauthn_register_finish_integration]
}

resource "aws_api_gateway_integration_response" "webauthn_login_begin_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_login_begin.id
  http_method = aws_api_gateway_method.webauthn_login_begin_post.http_method
  status_code = aws_api_gateway_method_response.webauthn_login_begin_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.webauthn_login_begin_integration]
}

resource "aws_api_gateway_integration_response" "webauthn_login_finish_post_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_login_finish.id
  http_method = aws_api_gateway_method.webauthn_login_finish_post.http_method
  status_code = aws_api_gateway_method_response.webauthn_login_finish_post_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.webauthn_login_finish_integration]
}

resource "aws_api_gateway_integration_response" "webauthn_credentials_get_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_credentials.id
  http_method = aws_api_gateway_method.webauthn_credentials_get.http_method
  status_code = aws_api_gateway_method_response.webauthn_credentials_get_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.webauthn_credentials_integration]
}

resource "aws_api_gateway_integration_response" "webauthn_credential_delete_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_credential_id.id
  http_method = aws_api_gateway_method.webauthn_credential_delete.http_method
  status_code = aws_api_gateway_method_response.webauthn_credential_delete_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.webauthn_credential_delete_integration]
}

resource "aws_api_gateway_integration_response" "webauthn_credential_patch_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.webauthn_credential_id.id
  http_method = aws_api_gateway_method.webauthn_credential_patch.http_method
  status_code = aws_api_gateway_method_response.webauthn_credential_patch_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.webauthn_credential_patch_integration]
}

resource "aws_api_gateway_integration_response" "days_incomplete_get_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.days_incomplete.id
  http_method = aws_api_gateway_method.days_incomplete_get.http_method
  status_code = aws_api_gateway_method_response.days_incomplete_get_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.days_incomplete_get_integration]
}

resource "aws_api_gateway_integration_response" "days_incomplete_put_integration_response" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  resource_id = aws_api_gateway_resource.days_incomplete.id
  http_method = aws_api_gateway_method.days_incomplete_put.http_method
  status_code = aws_api_gateway_method_response.days_incomplete_put_response.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin" = "'*'"
  }
  depends_on = [aws_api_gateway_integration.days_incomplete_put_integration]
}

# API Deployment and Stage
resource "aws_api_gateway_deployment" "nutrits_deployment" {
  depends_on = [
    # Main API integrations
    aws_api_gateway_integration.analyze_meal_integration,
    aws_api_gateway_integration.meals_integration,
    aws_api_gateway_integration.meals_delete_integration,
    aws_api_gateway_integration.meals_reanalyze_integration,
    aws_api_gateway_integration.register_integration,
    aws_api_gateway_integration.login_integration,
    aws_api_gateway_integration.chat_meals_integration,
    aws_api_gateway_integration.job_integration,
    aws_api_gateway_integration.user_goals_get_integration,
    aws_api_gateway_integration.user_goals_put_integration,
    aws_api_gateway_integration.uploads_meal_image_integration,
    aws_api_gateway_integration.describe_meal_image_integration,
    aws_api_gateway_integration.meal_image_url_integration,
    aws_api_gateway_integration.webauthn_register_begin_integration,
    aws_api_gateway_integration.webauthn_register_finish_integration,
    aws_api_gateway_integration.webauthn_login_begin_integration,
    aws_api_gateway_integration.webauthn_login_finish_integration,
    aws_api_gateway_integration.webauthn_credentials_integration,
    aws_api_gateway_integration.webauthn_credential_delete_integration,
    aws_api_gateway_integration.webauthn_credential_patch_integration,
    aws_api_gateway_integration.days_incomplete_get_integration,
    aws_api_gateway_integration.days_incomplete_put_integration,
    aws_api_gateway_integration.well_known_get_integration,
    aws_api_gateway_integration.oauth_register_post_integration,
    aws_api_gateway_integration.oauth_authorize_get_integration,
    aws_api_gateway_integration.oauth_authorize_post_integration,
    aws_api_gateway_integration.oauth_token_post_integration,
    aws_api_gateway_integration.mcp_any_integration,
    # CORS OPTIONS integrations (consolidated)
    aws_api_gateway_integration.cors_options_integration,
  ]

  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id

  triggers = {
    redeployment = sha1(jsonencode([
      # API resources
      aws_api_gateway_resource.analyze_meal.id,
      aws_api_gateway_resource.meals.id,
      aws_api_gateway_resource.meals_reanalyze.id,
      aws_api_gateway_resource.register.id,
      aws_api_gateway_resource.login.id,
      aws_api_gateway_resource.chat_meals.id,
      aws_api_gateway_resource.jobs.id,
      aws_api_gateway_resource.job_id.id,
      aws_api_gateway_resource.user.id,
      aws_api_gateway_resource.user_goals.id,
      aws_api_gateway_resource.uploads.id,
      aws_api_gateway_resource.uploads_meal_image.id,
      aws_api_gateway_resource.describe_meal_image.id,
      aws_api_gateway_resource.meal_id.id,
      aws_api_gateway_resource.meal_image_url.id,
      aws_api_gateway_resource.webauthn.id,
      aws_api_gateway_resource.webauthn_register.id,
      aws_api_gateway_resource.webauthn_register_begin.id,
      aws_api_gateway_resource.webauthn_register_finish.id,
      aws_api_gateway_resource.webauthn_login.id,
      aws_api_gateway_resource.webauthn_login_begin.id,
      aws_api_gateway_resource.webauthn_login_finish.id,
      aws_api_gateway_resource.webauthn_credentials.id,
      aws_api_gateway_resource.webauthn_credential_id.id,
      aws_api_gateway_resource.days.id,
      aws_api_gateway_resource.days_incomplete.id,
      aws_api_gateway_resource.well_known.id,
      aws_api_gateway_resource.well_known_proxy.id,
      aws_api_gateway_resource.oauth.id,
      aws_api_gateway_resource.oauth_register.id,
      aws_api_gateway_resource.oauth_authorize.id,
      aws_api_gateway_resource.oauth_token.id,
      aws_api_gateway_resource.mcp.id,
      # Main API methods
      aws_api_gateway_method.analyze_meal_post.id,
      aws_api_gateway_method.meals_get.id,
      aws_api_gateway_method.meals_delete.id,
      aws_api_gateway_method.meals_reanalyze_post.id,
      aws_api_gateway_method.register_post.id,
      aws_api_gateway_method.login_post.id,
      aws_api_gateway_method.chat_meals_post.id,
      aws_api_gateway_method.job_get.id,
      aws_api_gateway_method.user_goals_get.id,
      aws_api_gateway_method.user_goals_put.id,
      aws_api_gateway_method.uploads_meal_image_post.id,
      aws_api_gateway_method.describe_meal_image_post.id,
      aws_api_gateway_method.meal_image_url_get.id,
      aws_api_gateway_method.webauthn_register_begin_post.id,
      aws_api_gateway_method.webauthn_register_finish_post.id,
      aws_api_gateway_method.webauthn_login_begin_post.id,
      aws_api_gateway_method.webauthn_login_finish_post.id,
      aws_api_gateway_method.webauthn_credentials_get.id,
      aws_api_gateway_method.webauthn_credential_delete.id,
      aws_api_gateway_method.webauthn_credential_patch.id,
      aws_api_gateway_method.days_incomplete_get.id,
      aws_api_gateway_method.days_incomplete_put.id,
      aws_api_gateway_method.well_known_get.id,
      aws_api_gateway_method.oauth_register_post.id,
      aws_api_gateway_method.oauth_authorize_get.id,
      aws_api_gateway_method.oauth_authorize_post.id,
      aws_api_gateway_method.oauth_token_post.id,
      aws_api_gateway_method.mcp_any.id,
      # CORS OPTIONS methods (consolidated - use values to get all IDs)
      [for k, v in aws_api_gateway_method.cors_options : v.id],
      # CORS OPTIONS integration responses
      [for k, v in aws_api_gateway_integration_response.cors_options_integration_response : v.id],
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_stage" "main" {
  deployment_id        = aws_api_gateway_deployment.nutrits_deployment.id
  rest_api_id          = aws_api_gateway_rest_api.nutrits_api.id
  stage_name           = var.environment
  xray_tracing_enabled = true

  depends_on = [aws_api_gateway_account.main]

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api_gateway_logs.arn
    format = jsonencode({
      requestId      = "$context.requestId"
      ip             = "$context.identity.sourceIp"
      caller         = "$context.identity.caller"
      user           = "$context.identity.user"
      requestTime    = "$context.requestTime"
      httpMethod     = "$context.httpMethod"
      resourcePath   = "$context.resourcePath"
      status         = "$context.status"
      protocol       = "$context.protocol"
      responseLength = "$context.responseLength"
    })
  }
}

# API Gateway throttling
resource "aws_api_gateway_method_settings" "all" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "*/*"

  settings {
    throttling_burst_limit = 100
    throttling_rate_limit  = 50
    logging_level          = "INFO"
    data_trace_enabled     = false
    metrics_enabled        = true
  }
}

resource "aws_api_gateway_method_settings" "login" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "login/POST"

  settings {
    throttling_burst_limit = 20
    throttling_rate_limit  = 10
    logging_level          = "INFO"
    metrics_enabled        = true
  }
}

# Store API Gateway URL in SSM for CI to read during frontend builds
resource "aws_ssm_parameter" "api_gateway_url" {
  name  = "/${var.project_name}/${var.environment}/api-gateway-url"
  type  = "String"
  value = aws_api_gateway_stage.main.invoke_url
}

resource "aws_api_gateway_method_settings" "register" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "register/POST"

  settings {
    throttling_burst_limit = 10
    throttling_rate_limit  = 5
    logging_level          = "INFO"
    metrics_enabled        = true
  }
}

# /webauthn/login/* are PUBLIC (unauthenticated) and each begin call writes a
# session item to the webauthn-sessions DynamoDB table, so an unthrottled
# flood would translate directly into DynamoDB writes. Throttle them like
# /login (the stage-wide */* default of 50 rps still applies elsewhere).
resource "aws_api_gateway_method_settings" "webauthn_login_begin" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "webauthn/login/begin/POST"

  settings {
    throttling_burst_limit = 20
    throttling_rate_limit  = 10
    logging_level          = "INFO"
    metrics_enabled        = true
  }
}

resource "aws_api_gateway_method_settings" "webauthn_login_finish" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "webauthn/login/finish/POST"

  settings {
    throttling_burst_limit = 20
    throttling_rate_limit  = 10
    logging_level          = "INFO"
    metrics_enabled        = true
  }
}

# Public OAuth endpoints: register writes a client row, authorize POST checks
# a password, token writes grants. Throttle like /register and /login.
resource "aws_api_gateway_method_settings" "oauth_register" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "oauth/register/POST"

  settings {
    throttling_burst_limit = 10
    throttling_rate_limit  = 5
    logging_level          = "INFO"
    metrics_enabled        = true
  }
}

resource "aws_api_gateway_method_settings" "oauth_authorize" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "oauth/authorize/POST"

  settings {
    throttling_burst_limit = 20
    throttling_rate_limit  = 10
    logging_level          = "INFO"
    metrics_enabled        = true
  }
}

resource "aws_api_gateway_method_settings" "oauth_token" {
  rest_api_id = aws_api_gateway_rest_api.nutrits_api.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "oauth/token/POST"

  settings {
    throttling_burst_limit = 20
    throttling_rate_limit  = 10
    logging_level          = "INFO"
    metrics_enabled        = true
  }
}
