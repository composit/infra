# Meal Image Input — Infra Completion Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Provision the AWS infrastructure and local-dev wiring that the already-code-complete nutrits `meal-image-input` app branch needs, then deploy it.

**Architecture:** All Terraform + local-dev changes live in the `infra` repo (worktree `infra/trees/meal-image-input`). One small additive change lives in the `nutrits` repo (worktree `nutrits/trees/meal-image-input`) to let presigned URLs use a browser-facing host in local dev. The app already reads `MEAL_IMAGES_BUCKET`, `BEDROCK_VISION_MODEL_ID`, `S3_ENDPOINT_URL`, and reuses `BEDROCK_MOCK_URL`.

**Tech Stack:** Terraform (AWS provider ~> 5.0), Go 1.25, Docker Compose, minio (local S3), AWS Bedrock Converse (vision).

**Two working trees:**
- App: `/home/matt/repos/nutrits/trees/meal-image-input` (Task 1 only)
- Infra: `/home/matt/repos/infra/trees/meal-image-input` (Tasks 2–9)

---

## File Structure

| File | Repo | Responsibility |
|---|---|---|
| `server/internal/storage/s3.go` | nutrits | Build presigner against `S3_PUBLIC_ENDPOINT_URL` when set |
| `server/internal/storage/s3_test.go` | nutrits | Assert presigned URL host = public endpoint |
| `nutrits/dev/mock-ai-server.go` | infra | Add `DESCRIBE_MEAL_IMAGE:` branch returning a canned food list |
| `nutrits/dev/mock-ai-server_test.go` | infra | Test the describe branch |
| `nutrits/dev/go.mod` | infra | Make `mock-ai-server.go` testable in place |
| `nutrits/dev/bedrock-mock-adapter.go` | infra | Tag `//go:build ignore` (dead reference file, won't compile) |
| `nutrits/dev/docker-compose.yml` | infra | minio + bucket-create + api-server S3 env |
| `tf/modules/nutrits/main.tf` | infra | S3 bucket, IAM, Lambda env, 3 API-GW routes |
| `tf/modules/nutrits/variables.tf` | infra | `bedrock_vision_model_id` |
| `tf/modules/nutrits/outputs.tf` | infra | `meal_images_bucket` output |

---

## Task 1: App — presign against a public S3 endpoint (nutrits repo)

**Files:**
- Modify: `server/internal/storage/s3.go` (the `New` constructor, ~lines 44–66)
- Test: `server/internal/storage/s3_test.go`

Work in `/home/matt/repos/nutrits/trees/meal-image-input/server`.

- [ ] **Step 1: Write the failing test**

Append to `internal/storage/s3_test.go`:

```go
func TestNew_PresignUsesPublicEndpoint(t *testing.T) {
	t.Setenv("MEAL_IMAGES_BUCKET", "nutrits-dev-meal-images")
	t.Setenv("AWS_REGION", "us-east-1")
	t.Setenv("AWS_ACCESS_KEY_ID", "minio")
	t.Setenv("AWS_SECRET_ACCESS_KEY", "minio123")
	t.Setenv("S3_ENDPOINT_URL", "http://minio:9000")
	t.Setenv("S3_PUBLIC_ENDPOINT_URL", "http://localhost:9000")

	s, err := storage.New(t.Context(), slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	url, _, err := s.PresignPut(t.Context(), "meal-images/42/abc.jpg", "image/jpeg", 1024, 5*time.Minute)
	if err != nil {
		t.Fatalf("PresignPut: %v", err)
	}
	if !strings.Contains(url, "localhost:9000") {
		t.Errorf("presigned URL should use public endpoint host, got: %s", url)
	}
	if strings.Contains(url, "minio:9000") {
		t.Errorf("presigned URL must not use internal endpoint host, got: %s", url)
	}
}
```

Add the new imports to the test file's import block: `"io"` and `"log/slog"` (keep existing `strings`, `testing`, `time`, and the storage import).

- [ ] **Step 2: Run test to verify it fails**

Run: `go test ./internal/storage/ -run TestNew_PresignUsesPublicEndpoint -v`
Expected: FAIL — the presigned URL contains `minio:9000` (presigner currently uses the internal endpoint).

- [ ] **Step 3: Implement the public-endpoint presigner**

In `internal/storage/s3.go`, replace the tail of `New` (from `client := s3.NewFromConfig(...)` through the `return`) with:

```go
	client := s3.NewFromConfig(cfg, optFns...)

	// Presigning uses a browser-facing endpoint when S3_PUBLIC_ENDPOINT_URL is set.
	// SigV4 signs the host, so the presigned URL host must match the host the browser
	// will actually hit. In local dev the api-server reaches minio as "minio:9000",
	// but the browser (on the host) reaches it as "localhost:9000". Server-side reads
	// (GetObject) keep using the internal endpoint via `client`.
	presignClient := client
	if pub := os.Getenv("S3_PUBLIC_ENDPOINT_URL"); pub != "" {
		logger.Info("Using public S3 endpoint for presigning", "endpoint", pub)
		presignClient = s3.NewFromConfig(cfg, func(o *s3.Options) {
			o.BaseEndpoint = aws.String(pub)
			o.UsePathStyle = true
		})
	}
	presigner := sdkPresigner{p: s3.NewPresignClient(presignClient)}
	return &S3{bucket: bucket, presigner: presigner, objects: client}, nil
```

- [ ] **Step 4: Run test to verify it passes**

Run: `go test ./internal/storage/ -v`
Expected: PASS (both `TestPresignPut_BuildsScopedURL` and `TestNew_PresignUsesPublicEndpoint`).

- [ ] **Step 5: Commit**

```bash
cd /home/matt/repos/nutrits/trees/meal-image-input
git add server/internal/storage/s3.go server/internal/storage/s3_test.go
git commit -m "feat(storage): presign against S3_PUBLIC_ENDPOINT_URL for local dev

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Task 2: Local dev — mock vision describe response (infra repo)

**Files:**
- Modify: `nutrits/dev/mock-ai-server.go` (the `invokeAgentHandler` function)
- Create: `nutrits/dev/mock-ai-server_test.go`
- Create: `nutrits/dev/go.mod`
- Modify: `nutrits/dev/bedrock-mock-adapter.go` (add build-ignore tag)

Work in `/home/matt/repos/infra/trees/meal-image-input/nutrits/dev`.

Context: the dev directory is not a buildable Go package as a whole — `bedrock-mock-adapter.go` is a reference file that references an undefined `Handler` and never compiles; `local-server.go` is `//go:build dev`. To run a unit test we add a `go.mod`, exclude the dead adapter file with `//go:build ignore`, and leave `local-server.go` excluded by its `dev` tag. The Docker builds copy single files and are unaffected (Dockerfile.mock-ai copies only `mock-ai-server.go` and runs its own `go mod init`).

- [ ] **Step 1: Exclude the dead reference file from builds**

Add this as the very first line of `nutrits/dev/bedrock-mock-adapter.go` (above the existing top comment), followed by a blank line:

```go
//go:build ignore
```

- [ ] **Step 2: Add a module so the mock is testable in place**

Create `nutrits/dev/go.mod`:

```
module mock-ai-server

go 1.25
```

- [ ] **Step 3: Write the failing test**

Create `nutrits/dev/mock-ai-server_test.go`:

```go
package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestInvokeAgent_DescribeMealImage(t *testing.T) {
	body := `{"prompt": "DESCRIBE_MEAL_IMAGE: a plate of food"}`
	req := httptest.NewRequest(http.MethodPost, "/invoke-agent", strings.NewReader(body))
	rec := httptest.NewRecorder()

	invokeAgentHandler(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	var resp InvokeAgentResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	// A meal description is a plain food list, NOT the nutrition-analysis JSON.
	if strings.Contains(resp.Response, "\"nutrition\"") || strings.Contains(resp.Response, "calories") {
		t.Errorf("describe response should be a food list, got analysis JSON: %s", resp.Response)
	}
	if resp.Response == "" {
		t.Errorf("describe response is empty")
	}
}
```

- [ ] **Step 4: Run test to verify it fails**

Run: `go test ./... -run TestInvokeAgent_DescribeMealImage -v`
Expected: FAIL — the handler currently treats the prompt as a meal-analysis request and returns nutrition JSON containing `calories`.

- [ ] **Step 5: Implement the describe branch**

In `nutrits/dev/mock-ai-server.go`, inside `invokeAgentHandler`, change the branching block. Find:

```go
	var responseText string

	// Determine if this is a meal analysis or chat request
	if regexp.MustCompile(`MEAL HISTORY`).MatchString(req.Prompt) &&
```

Replace `var responseText string` and the following `if` with a leading describe branch:

```go
	var responseText string

	// Vision describe-meal-image request (VisionAgent posts this prefix in mock mode).
	if strings.HasPrefix(req.Prompt, "DESCRIBE_MEAL_IMAGE:") {
		responseText = "- grilled chicken breast, grilled, ~6 oz\n" +
			"- broccoli, steamed, ~1 cup\n" +
			"- brown rice, cooked, ~1/2 cup"
	} else if regexp.MustCompile(`MEAL HISTORY`).MatchString(req.Prompt) &&
```

Then add `"strings"` to the import block (alphabetically, after `"regexp"`).

- [ ] **Step 6: Run test to verify it passes**

Run: `go test ./... -v`
Expected: PASS.

- [ ] **Step 7: Verify the standalone build still works (mirrors Docker)**

Run: `go build -o /tmp/mock-ai-server mock-ai-server.go && echo BUILD_OK`
Expected: `BUILD_OK` (single-file build, as the Dockerfile does).

- [ ] **Step 8: Commit**

```bash
cd /home/matt/repos/infra/trees/meal-image-input
git add nutrits/dev/mock-ai-server.go nutrits/dev/mock-ai-server_test.go nutrits/dev/go.mod nutrits/dev/bedrock-mock-adapter.go
git commit -m "feat(dev): mock describe-meal-image vision response

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Task 3: Local dev — minio service + bucket + api-server S3 env (infra repo)

**Files:**
- Modify: `nutrits/dev/docker-compose.yml`

- [ ] **Step 1: Add the minio + bucket-create services**

In `nutrits/dev/docker-compose.yml`, under `services:` (after the `mock-ai` service, before `api-server`), add:

```yaml
  # Local S3 (minio) for meal image uploads
  minio:
    image: minio/minio:latest
    container_name: nutrits-minio
    ports:
      - "9000:9000"
      - "9001:9001"
    environment:
      MINIO_ROOT_USER: minio
      MINIO_ROOT_PASSWORD: minio123
    command: server /data --console-address ":9001"
    volumes:
      - minio_data:/data
    networks:
      - nutrits-network
    healthcheck:
      test: ["CMD", "mc", "ready", "local"]
      interval: 5s
      timeout: 5s
      retries: 5

  # One-shot: create the meal-images bucket, then exit
  minio-createbucket:
    image: minio/mc:latest
    container_name: nutrits-minio-createbucket
    depends_on:
      minio:
        condition: service_healthy
    entrypoint: >
      /bin/sh -c "
      mc alias set local http://minio:9000 minio minio123 &&
      mc mb --ignore-existing local/nutrits-dev-meal-images &&
      mc anonymous set download local/nutrits-dev-meal-images;
      exit 0;
      "
    networks:
      - nutrits-network
```

- [ ] **Step 2: Wire S3 env into the api-server service**

In the `api-server` service's `environment:` block, add these keys (after `CORS_ALLOWED_ORIGIN`):

```yaml
      MEAL_IMAGES_BUCKET: nutrits-dev-meal-images
      S3_ENDPOINT_URL: http://minio:9000
      S3_PUBLIC_ENDPOINT_URL: http://localhost:9000
      AWS_ACCESS_KEY_ID: minio
      AWS_SECRET_ACCESS_KEY: minio123
      AWS_REGION: us-east-1
      BEDROCK_VISION_MODEL_ID: mock-vision
```

In the `api-server` service's `depends_on:` block, add:

```yaml
      minio:
        condition: service_healthy
```

- [ ] **Step 3: Add the minio volume**

In the top-level `volumes:` block (which currently has `postgres_data`), add:

```yaml
  minio_data:
    driver: local
```

- [ ] **Step 4: Validate compose file syntax**

Run: `cd /home/matt/repos/infra/trees/meal-image-input/nutrits/dev && docker compose config >/dev/null && echo COMPOSE_OK`
Expected: `COMPOSE_OK` (no YAML/schema errors).

- [ ] **Step 5: Commit**

```bash
cd /home/matt/repos/infra/trees/meal-image-input
git add nutrits/dev/docker-compose.yml
git commit -m "feat(dev): add minio + meal-images bucket and S3 env for api-server

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Task 4: Terraform — S3 meal-images bucket (infra repo)

**Files:**
- Modify: `tf/modules/nutrits/main.tf`

Work in `/home/matt/repos/infra/trees/meal-image-input`.

- [ ] **Step 1: Add the bucket and its security/lifecycle config**

In `tf/modules/nutrits/main.tf`, immediately after the `aws_dynamodb_table.nutrition_cache` resource (ends ~line 160, before `aws_secretsmanager_secret.fatsecret`), add:

```hcl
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
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}
```

- [ ] **Step 2: Format and validate (deferred to Task 8)**

No standalone validate here — Tasks 4–7 are validated together in Task 8 after all module edits land (a partial module won't reference cleanly mid-edit).

- [ ] **Step 3: Commit**

```bash
cd /home/matt/repos/infra/trees/meal-image-input
git add tf/modules/nutrits/main.tf
git commit -m "feat(tf): add meal-images S3 bucket with SSE, PAB, CORS, lifecycle

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Task 5: Terraform — IAM s3:GetObject + Lambda env vars (infra repo)

**Files:**
- Modify: `tf/modules/nutrits/main.tf`

- [ ] **Step 1: Grant the Lambda s3:GetObject on the bucket**

In `aws_iam_role_policy.bedrock_invoke_policy` (~line 201), add a statement to the `Statement` list. Insert after the self-invoke statement (the block ending `Resource = aws_lambda_function.bedrock_processor.arn`), before the closing `]`:

```hcl
      ,
      # Read meal images uploaded by the browser (presigned PUT goes direct to S3).
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "${aws_s3_bucket.meal_images.arn}/*"
      }
```

- [ ] **Step 2: Add the Lambda env vars**

In `aws_lambda_function.bedrock_processor` `environment.variables` (~line 422), inside the first map literal (the one merged with the conditional MCP map), add after `CORS_ALLOWED_ORIGIN = var.cors_allowed_origin`:

```hcl
      MEAL_IMAGES_BUCKET      = aws_s3_bucket.meal_images.id
      BEDROCK_VISION_MODEL_ID = var.bedrock_vision_model_id
```

- [ ] **Step 3: Commit**

```bash
cd /home/matt/repos/infra/trees/meal-image-input
git add tf/modules/nutrits/main.tf
git commit -m "feat(tf): grant Lambda s3:GetObject and set meal-image env vars

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Task 6: Terraform — API Gateway routes (infra repo)

**Files:**
- Modify: `tf/modules/nutrits/main.tf`

All three routes mirror the existing `analyze_meal` pattern. The OPTIONS/CORS handling is generated by the existing `for_each = local.cors_endpoints` — so we add three entries to that local and the explicit method/integration/responses per route.

- [ ] **Step 1: Add the three routes to the CORS local**

In `locals.cors_endpoints` (~line 11), add three entries after `user_goals`:

```hcl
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
```

- [ ] **Step 2: Add the API resources**

After `aws_api_gateway_resource.job_id` (~line 618), add:

```hcl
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
```

- [ ] **Step 3: Add the methods**

After `aws_api_gateway_method.user_goals_put` (~line 693), add:

```hcl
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
```

- [ ] **Step 4: Add the integrations**

After `aws_api_gateway_integration.job_integration` (~line 768), add:

```hcl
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
```

- [ ] **Step 5: Add the method responses**

After `aws_api_gateway_method_response.user_goals_put_response` (~line 937), add:

```hcl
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
```

- [ ] **Step 6: Add the integration responses**

After `aws_api_gateway_integration_response.user_goals_put_integration_response` (~line 1037), add:

```hcl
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
```

- [ ] **Step 7: Register the new resources/methods/integrations with the deployment**

In `aws_api_gateway_deployment.nutrits_deployment` (~line 1040):

(a) In `depends_on`, after `aws_api_gateway_integration.user_goals_put_integration,` add:

```hcl
    aws_api_gateway_integration.uploads_meal_image_integration,
    aws_api_gateway_integration.describe_meal_image_integration,
    aws_api_gateway_integration.meal_image_url_integration,
```

(b) In `triggers.redeployment` `sha1(jsonencode([...]))`, after `aws_api_gateway_resource.user_goals.id,` add:

```hcl
      aws_api_gateway_resource.uploads.id,
      aws_api_gateway_resource.uploads_meal_image.id,
      aws_api_gateway_resource.describe_meal_image.id,
      aws_api_gateway_resource.meal_id.id,
      aws_api_gateway_resource.meal_image_url.id,
```

and after `aws_api_gateway_method.user_goals_put.id,` add:

```hcl
      aws_api_gateway_method.uploads_meal_image_post.id,
      aws_api_gateway_method.describe_meal_image_post.id,
      aws_api_gateway_method.meal_image_url_get.id,
```

- [ ] **Step 8: Commit**

```bash
cd /home/matt/repos/infra/trees/meal-image-input
git add tf/modules/nutrits/main.tf
git commit -m "feat(tf): add API Gateway routes for upload/describe/image-url

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Task 7: Terraform — vision model variable + output (infra repo)

**Files:**
- Modify: `tf/modules/nutrits/variables.tf`
- Modify: `tf/modules/nutrits/outputs.tf`

- [ ] **Step 1: Add the variable**

Append to `tf/modules/nutrits/variables.tf`:

```hcl
variable "bedrock_vision_model_id" {
  description = "Bedrock model ID for meal-image vision description (Converse API). Must be vision-capable and enabled in the account. Defaults to the Sonnet 4.6 cross-region inference profile; falls back to Sonnet 4.5 if 4.6 access is not enabled (verified at deploy time)."
  type        = string
  default     = "us.anthropic.claude-sonnet-4-6-20251101-v1:0"
}
```

Note: the exact `claude-sonnet-4-6` inference-profile suffix is verified at deploy (Task 9); if 4.6 access is not enabled, change the default to the proven `us.anthropic.claude-sonnet-4-5-20250929-v1:0` before applying.

- [ ] **Step 2: Add the output**

Append to `tf/modules/nutrits/outputs.tf`:

```hcl
output "meal_images_bucket" {
  description = "Name of the meal images S3 bucket"
  value       = aws_s3_bucket.meal_images.id
}
```

- [ ] **Step 3: Commit**

```bash
cd /home/matt/repos/infra/trees/meal-image-input
git add tf/modules/nutrits/variables.tf tf/modules/nutrits/outputs.tf
git commit -m "feat(tf): add bedrock_vision_model_id variable and meal_images_bucket output

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Task 8: Validate everything (no AWS creds needed)

- [ ] **Step 1: terraform fmt**

Run: `cd /home/matt/repos/infra/trees/meal-image-input && terraform -chdir=tf/modules/nutrits fmt && terraform -chdir=tf/nutrits/staging fmt && terraform -chdir=tf/nutrits/prod fmt`
Expected: prints any reformatted files (commit them if so). `terraform` is available via `nix-shell -p terraform` if not on PATH.

- [ ] **Step 2: terraform validate (staging + prod roots)**

Run: `cd /home/matt/repos/infra/trees/meal-image-input/tf/nutrits/staging && terraform init -backend=false && terraform validate`
Then the same in `../prod`.
Expected: `Success! The configuration is valid.` for both. (`init -backend=false` avoids needing S3 backend creds.)

- [ ] **Step 2b: Commit any fmt changes**

```bash
cd /home/matt/repos/infra/trees/meal-image-input
git add -A tf/ && git commit -m "style(tf): terraform fmt" || echo "nothing to format"
```

- [ ] **Step 3: Go tests (both repos)**

Run: `cd /home/matt/repos/nutrits/trees/meal-image-input/server && go test ./...`
Expected: all pass (includes the new presign test).
Run: `cd /home/matt/repos/infra/trees/meal-image-input/nutrits/dev && go test ./...`
Expected: PASS (mock describe test).

- [ ] **Step 4: docker compose end-to-end**

Run: `cd /home/matt/repos/infra/trees/meal-image-input/nutrits/dev && docker compose up -d --build`
Wait for healthy, then exercise the flow against `http://localhost:8080`:
- Register/login to get a JWT (see `dev/README.md` for the dev auth flow).
- `POST /uploads/meal-image` with `{"content_type":"image/jpeg","content_length":1024}` → get `upload_url` (host must be `localhost:9000`) + `s3_key`.
- `PUT` a small JPEG to `upload_url` → expect 200 from minio.
- `POST /describe-meal-image` with `{"s3_key":"<key>"}` → expect `{"description":"- grilled chicken..."}` (the mock).
- `GET /meals/{id}/image-url` after creating a meal with that `image_s3_key` → presigned GET URL with host `localhost:9000`.

Expected: each step succeeds; describe returns the canned food list.
Teardown: `docker compose down -v`.

- [ ] **Step 5: Commit (if fmt produced changes only — code already committed)**

No code commit here unless Step 2b produced fmt changes.

---

## Task 9: Deploy to AWS (requires `aws login` / SSO; confirm each apply)

> This task changes real cloud resources. Do NOT run `terraform apply` without explicit user confirmation per environment.

- [ ] **Step 1: Authenticate**

The user runs (in this session): `! aws sso login` (or the project's SSO command). Verify with:
Run: `aws sts get-caller-identity`
Expected: prints the account/role.

- [ ] **Step 2: Verify the vision model is enabled**

Run: `aws bedrock list-inference-profiles --region us-east-1 --query "inferenceProfileSummaries[?contains(inferenceProfileId,'sonnet-4-6')].inferenceProfileId" --output text`
- If a `...sonnet-4-6...` profile is returned, confirm its exact ID matches the variable default in `variables.tf`; fix the default if the suffix differs.
- If empty, fall back: set the `bedrock_vision_model_id` default to `us.anthropic.claude-sonnet-4-5-20250929-v1:0`, commit, and proceed.

- [ ] **Step 3: Plan + apply STAGING**

Run: `cd /home/matt/repos/infra/trees/meal-image-input/tf/nutrits/staging && terraform init && terraform plan -out tfplan`
Review the plan with the user. On confirmation: `terraform apply tfplan`.
Expected: S3 bucket, IAM update, Lambda env update, 5 new API GW resources + methods/integrations + a new deployment.

- [ ] **Step 4: Smoke-test staging**

Hit the staging API Gateway URL (`terraform output api_gateway_url`) for the three new routes (OPTIONS preflight returns CORS headers; authed POST/GET behave). Confirm describe returns a real vision description (Bedrock), not the mock.

- [ ] **Step 5: Plan + apply PROD**

Run: `cd /home/matt/repos/infra/trees/meal-image-input/tf/nutrits/prod && terraform init && terraform plan -out tfplan`
Review with the user. On confirmation: `terraform apply tfplan`.

- [ ] **Step 6: Smoke-test prod**, then merge both feature branches (infra + nutrits) per `superpowers:finishing-a-development-branch`.

---

## Self-review notes (coverage)

- Spec §"Terraform changes" → Tasks 4 (bucket+SSE+PAB+CORS+lifecycle), 5 (IAM GetObject, Lambda env), 6 (API GW routes), 7 (variable, output). ✅
- Spec §"Local dev" → Task 2 (mock describe), Task 3 (minio + bucket + env). ✅
- Spec §"Presigned-URL host (public endpoint)" → Task 1 (app `s3.go` + test). ✅
- Spec §"Validation & deploy" → Tasks 8 (validate), 9 (deploy staging→prod). ✅
- Note: `bedrock:InvokeModel` for vision is already granted on `Resource = "*"` — no IAM change needed (documented in Task 5 / spec). ✅
