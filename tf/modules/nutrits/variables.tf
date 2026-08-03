# Lambda App Module Variables

variable "environment" {
  description = "Environment name (prod, staging)"
  type        = string
}

variable "project_name" {
  description = "Project name for resource naming"
  type        = string
  default     = "nutrits"
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "aws_account_id" {
  description = "AWS Account ID"
  type        = string
}

# VPC Configuration (from shared infrastructure)
variable "vpc_id" {
  description = "ID of the shared VPC"
  type        = string
}

variable "private_subnet_ids" {
  description = "IDs of the private subnets"
  type        = list(string)
}

variable "lambda_security_group_id" {
  description = "ID of the Lambda security group"
  type        = string
}

# Database Configuration
variable "aurora_endpoint" {
  description = "Aurora cluster endpoint"
  type        = string
}

variable "aurora_port" {
  description = "Aurora cluster port"
  type        = number
  default     = 5432
}

variable "aurora_database_name" {
  description = "Aurora database name"
  type        = string
}

variable "aurora_username" {
  description = "Aurora master username"
  type        = string
}

variable "aurora_cluster_arn" {
  description = "Aurora cluster ARN"
  type        = string
}

variable "db_secret_arn" {
  description = "ARN of the database password secret"
  type        = string
}

variable "db_schema" {
  description = "Database schema for this environment"
  type        = string
}

# Application Configuration
variable "jwt_secret" {
  description = "Secret for JWT token signing"
  type        = string
  sensitive   = true
}

variable "invite_code" {
  description = "Invite code for user registration"
  type        = string
  sensitive   = true
}

variable "cors_allowed_origin" {
  description = "Allowed origin for CORS"
  type        = string
}

variable "app_domain" {
  description = "Public domain the frontend is served from (no scheme, e.g. app.example.com). Used as the WebAuthn Relying Party ID; passkeys created against it are scoped to this domain, so changing it invalidates existing passkeys."
  type        = string
}

variable "usda_api_key" {
  description = "USDA Food Data Central API key"
  type        = string
  sensitive   = true
}

variable "fatsecret_client_id" {
  description = "FatSecret OAuth client ID (consumed by nutrition_mcp Lambda; from pass)"
  type        = string
  sensitive   = true
}

variable "fatsecret_client_secret" {
  description = "FatSecret OAuth client secret (consumed by nutrition_mcp Lambda; from pass)"
  type        = string
  sensitive   = true
}

variable "enable_nutrition_mcp" {
  description = "If true, sets MCP_LAMBDA_ARN on bedrock_processor so the inline agent uses the new multi-provider nutrition_mcp Lambda. If false (default), the bedrock_processor Go code falls back to the legacy USDA MCP action group."
  type        = bool
  default     = false
}

variable "bedrock_model_id" {
  description = "Bedrock model ID to use"
  type        = string
  default     = "us.anthropic.claude-sonnet-4-5-20250929-v1:0"
}

variable "agent_instruction" {
  description = "Instructions for the Bedrock inline agent"
  type        = string
  default     = <<-EOT
    You are a nutrition analysis agent with access to the USDA Food Data Central database.
    Analyze meal descriptions and provide accurate nutritional information using the available tools.

    IMPORTANT: If a getFoodDetails call fails or times out, try ONE alternative approach:
    - Search for a simpler or more generic version of the food (e.g., "chicken" instead of "grilled chicken breast")
    - Use a different fdcId from the search results
    Do not retry more than once. If the second attempt also fails, provide an estimate based on common nutritional values and note that exact data was unavailable.
  EOT
}

# Lambda artifact source (S3)
variable "artifact_bucket" {
  description = "S3 bucket containing Lambda deployment artifacts"
  type        = string
}

variable "bedrock_vision_model_id" {
  description = "Bedrock model ID for meal-image vision description (Converse API). Sonnet 4.6 cross-region inference profile (us.anthropic.claude-sonnet-4-6), verified ACTIVE in the account."
  type        = string
  default     = "us.anthropic.claude-sonnet-4-6"
}

