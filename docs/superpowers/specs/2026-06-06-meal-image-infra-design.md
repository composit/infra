# Meal Image Input — Infra Completion Design

**Date:** 2026-06-06
**Repos:** `infra` (this repo — all changes here) + `nutrits` (app, already code-complete on branch `meal-image-input`)
**Branch:** `meal-image-input` (worktree `infra/trees/meal-image-input`)

## Background

The nutrits `meal-image-input` app branch is code-complete: backend handlers
(`POST /uploads/meal-image`, `POST /describe-meal-image`, `GET /meals/{id}/image-url`),
the S3 wrapper, the Bedrock `VisionAgent`, and the Vue UI all exist and are committed.
The app reads these env vars that infra must now provide:
`MEAL_IMAGES_BUCKET`, `BEDROCK_VISION_MODEL_ID`, `S3_ENDPOINT_URL` (local dev only),
and reuses the existing `BEDROCK_MOCK_URL` for the local vision mock.

All remaining work lives in **this infra repo**. The original checklist note
(`nutrits` repo, `docs/.../2026-06-04-infra-changes-meal-image.md`) is the source spec;
this document refines it against the actual code.

## Scope (confirmed with user)

Everything — Terraform module + prod/staging wiring + local dev — and deploy to AWS
(staging env first, then prod), confirming each `terraform apply`.

## App route/data contract (verified from app source)

- `POST /uploads/meal-image` → returns presigned PUT URL. Server-generated S3 key:
  `meal-images/<userID>/<uuid>.<ext>`. Lambda never writes; browser PUTs directly.
- `POST /describe-meal-image` → server reads the object (`s3:GetObject`), calls Bedrock
  Converse vision (`BEDROCK_VISION_MODEL_ID`), returns `{description}`.
- `GET /meals/{id}/image-url` → returns presigned GET URL. Path param name is **`id`**.
- Local mock: `VisionAgent` POSTs `{"prompt":"DESCRIBE_MEAL_IMAGE: <text>"}` to
  `BEDROCK_MOCK_URL` and expects `{"response":"<food list>"}`.

## Terraform changes — `tf/modules/nutrits/`

### `main.tf`
1. **S3 bucket** `aws_s3_bucket.meal_images` = `${project}-${environment}-meal-images`, plus:
   - `aws_s3_bucket_server_side_encryption_configuration` (AES256)
   - `aws_s3_bucket_public_access_block` (block all four)
   - `aws_s3_bucket_cors_configuration` allowing `PUT`,`GET` from `var.cors_allowed_origin`
     (+ HEAD; expose ETag), so browser presigned PUT/GET work
   - `aws_s3_bucket_lifecycle_configuration` with `abort_incomplete_multipart_upload` after 1 day
2. **IAM** — add a statement to `aws_iam_role_policy.bedrock_invoke_policy` granting
   `s3:GetObject` on `${meal_images.arn}/*`. (No `PutObject` — browser-direct upload.)
   *Note: vision `bedrock:InvokeModel` is already covered — the policy grants InvokeModel on `"*"`.*
3. **Lambda env** — add to `aws_lambda_function.bedrock_processor` environment:
   `MEAL_IMAGES_BUCKET = aws_s3_bucket.meal_images.id`,
   `BEDROCK_VISION_MODEL_ID = var.bedrock_vision_model_id`.
4. **API Gateway** — three new routes mirroring the `analyze_meal` pattern (resource →
   method → AWS_PROXY integration → method_response → integration_response), plus CORS
   OPTIONS via the `cors_endpoints` local and a `api_methods`-style entry, and new entries
   in the `nutrits_deployment` redeployment trigger + `depends_on`:
   - `uploads` (root child) → `meal-image` child → `POST`
   - `describe-meal-image` (root child) → `POST`
   - `meals/{id}` (child of existing `meals`) → `image-url` child → `GET`
     (method sets `request_parameters = { "method.request.path.id" = true }`)
   The single existing `aws_lambda_permission.api_gateway_lambda` (`/*/*`) already covers them.

### `variables.tf`
- Add `bedrock_vision_model_id` with a **default** (mirrors how `bedrock_model_id` is
  defaulted at the module level — prod/main.tf does not pass it per-env). Default to the
  Sonnet 4.6 cross-region inference profile, **pending `aws bedrock` verification at deploy**;
  fall back to the proven Sonnet 4.5 profile (`us.anthropic.claude-sonnet-4-5-20250929-v1:0`)
  if 4.6 access is not enabled.

### `outputs.tf`
- Add `meal_images_bucket` output (bucket id) for convenience/observability.

### prod/staging
- **No per-env var needed** (deviation from checklist, which predates knowing
  `bedrock_model_id` uses a module default). The module default applies to both envs.
  If per-env override is later wanted, add `bedrock_vision_model_id` to
  `tf/nutrits/{prod,staging}/variables.tf` and pass it in `main.tf` — out of scope for now.

## Local dev changes — `nutrits/dev/`

### `docker-compose.yml`
- Add **minio** service (S3 API :9000, console :9001), with healthcheck.
- Add a one-shot **`createbucket`** service (`minio/mc`) that waits for minio and
  `mc mb` the `nutrits-dev-meal-images` bucket (+ sets public-relevant CORS if needed).
- Add to `api-server` env: `MEAL_IMAGES_BUCKET=nutrits-dev-meal-images`,
  `S3_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID=minio`, `AWS_SECRET_ACCESS_KEY=minio123`,
  `AWS_REGION=us-east-1`. Depends_on minio healthy.

### Presigned-URL host (user chose: add a public-endpoint env to the app)
SigV4 signs the host, so the host in the presigned URL must be identical for the
browser (on host) and the api-server (in container). The clean fix the user picked is to
**give the app a separate browser-facing endpoint for presigning** while reading
internally via `minio:9000`:
- Add `S3_PUBLIC_ENDPOINT_URL` (browser-facing, e.g. `http://localhost:9000`) used by the
  S3 wrapper's presigner; keep `S3_ENDPOINT_URL=http://minio:9000` for server-side
  `GetObject`. This is a small change to the **nutrits** `server/internal/storage/s3.go`
  (presigner built against the public endpoint when set). It is the one app-code change;
  it is additive and backwards-compatible (falls back to `S3_ENDPOINT_URL` when unset).
- TDD this change in `s3_test.go` (assert presigned URL host = public endpoint).

### `mock-ai-server.go`
- In `invokeAgentHandler`, detect the `DESCRIBE_MEAL_IMAGE:` prompt prefix and return a
  canned food-list `{"response": "..."}` instead of the meal-analysis JSON. TDD with a
  small handler test (add `dev/mock-ai-server_test.go`).

## Validation & deploy

1. `terraform fmt` + `terraform validate` on `tf/nutrits/{staging,prod}` (no creds needed).
2. `go test ./...` for the nutrits server (s3 presign change) and the mock server.
3. `docker compose up` the dev stack; exercise upload → describe → image-url end-to-end
   (presigned PUT to minio from host, describe via mock, GET image-url).
4. **Deploy (needs `aws login`/SSO):** verify Bedrock vision model access via
   `aws bedrock list-inference-profiles`; `terraform plan` then `apply` **staging first**
   (confirm with user), smoke-test, then **prod** (confirm with user). Update the frontend/
   API if a redeploy of the bedrock_processor Lambda artifact is required to pick up the
   new routes (the Go binary already has them; only env vars + API GW change).

## Out of scope
- Per-environment `bedrock_vision_model_id` tfvars (module default suffices).
- Any nutrits app logic beyond the additive `S3_PUBLIC_ENDPOINT_URL` presign change.
