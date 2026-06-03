# MCP server deployment — design

Status: draft for review
Date: 2026-06-03
Worktree / branch: `infra:mcp-deployment`

## Companion specs

This is the deployment-side companion to two staging-branch slowmonster specs (both in `slowmonster:staging` under `docs/superpowers/specs/` and `docs/superpowers/plans/`):

- `2026-06-03-mcp-server-design.md` — the `cmd/mcp` Resource Server, its tool catalog, and the OAuth 2.1 Authorization Server added to `cmd/server`.
- `2026-06-03-oauth-as.md` and `2026-06-03-mcp-server.md` (plans) — the implementation plans the staging-branch work followed.

This spec covers only the AWS / systemd / build-pipeline work needed to deploy that code. The OAuth AS rides on the existing `slowmonster.com` / `staging.slowmonster.com` web hostnames and the existing HTTP target groups (8080 / 8081), so its only deployment cost is a redeploy of `cmd/server` plus the four new migrations (24–27) — no new infrastructure. The MCP Resource Server is the part that needs new infra, and is what this design lays out.

## 1. Goals

- Expose `cmd/mcp` on the public internet for both prod and staging.
- Reuse every shared resource the project already pays for: the bastion EC2 host, the public ALB, the multi-SAN ACM cert, the Aurora cluster, the Route53 zones, the CloudWatch log group, the artifact S3 bucket, and the SSM-based deploy path.
- Add zero new always-on AWS resources. Marginal AWS bill: a few LCU-fractions per month.

## 2. Non-goals

- Containerizing the MCP server or moving its deploy to ECR.
- Spinning up a new EC2 instance or a separate ALB for MCP.
- Adding gRPC-side scope enforcement (the staging-branch design defers this; the gRPC interceptor keeps accepting any valid JWT).
- Building an end-user "manage authorized OAuth apps" UI (deferred per the staging-branch spec).
- Any changes to the OAuth AS itself — it is already inside `cmd/server` and ships free with the existing `scripts/deploy` invocation.

## 3. Public surface

### 3.1 Hostnames

New hostnames added to the existing `slowmonster.com` Route53 zone:

| Env | Hostname | Bastion port | ALB rule priority |
|---|---|---|---|
| prod | `mcp.slowmonster.com` | `9090` | `140` |
| staging | `staging.mcp.slowmonster.com` | `9091` | `150` |

This continues the existing port progression: `8080` / `8081` web, `9090` / `9091` MCP, `50051` / `50052` gRPC. It preserves the `<env-prefix>.<service-base>` DNS pattern the rest of the zone uses, and keeps MCP in the same DNS zone as the OAuth AS issuer (`slowmonster.com`), which simplifies the RFC 9728 protected-resource metadata document.

### 3.2 ACM cert

`tf/slowmonster/cert.tf`: add `mcp.slowmonster.com` and `staging.mcp.slowmonster.com` as SANs to the existing `aws_acm_certificate.public`. The cert already declares `create_before_destroy = true`, so the swap is zero-downtime — the existing four hostnames continue to validate against the old cert while the new cert is issued and validated.

### 3.3 ALB

`tf/slowmonster/alb.tf`:

- 2 new `aws_lb_target_group` resources:
  - `slowmonster-prod-mcp` — port `9090`, protocol `HTTP`, target_type `instance`.
  - `slowmonster-stg-mcp`  — port `9091`, protocol `HTTP`, target_type `instance`.
- Health check on each: `GET /.well-known/oauth-protected-resource`, matcher `200`, the same `30s` interval, `5s` timeout, `2`/`3` healthy/unhealthy thresholds the existing TGs use. (This endpoint is an unauthenticated static-JSON handler in the staging-branch design; confirmation that the implemented handler is unauthenticated is listed in §8.)
- 2 `aws_lb_target_group_attachment` resources targeting `data.terraform_remote_state.shared.outputs.host_instance_id`.
- 2 `aws_lb_listener_rule` resources on the existing `aws_lb_listener.https`, priorities `140` and `150`, host-header matching the hostnames above.

### 3.4 DNS

`tf/slowmonster/dns.tf`: 2 `A` + 2 `AAAA` ALIAS records on the existing `slowmonster_com` zone, each pointing at `aws_lb.public`. The `cert_validation_options` `for_each` block already routes new SAN validation records to the matching zone automatically — no change needed there.

## 4. Host process

### 4.1 New systemd template

`slowmonster/systemd/slowmonster-mcp@.service` — sibling to the existing `slowmonster@.service`, identical hardening block, separate instance namespace:

```ini
[Unit]
Description=Slowmonster MCP Resource Server (%i)
After=network-online.target slowmonster@%i.service
Wants=network-online.target

[Service]
Type=simple
User=slowmonster
Group=slowmonster
ExecStart=/opt/slowmonster/mcp-%i
EnvironmentFile=/opt/slowmonster/mcp-%i.env
Restart=on-failure
RestartSec=5
StandardOutput=append:/var/log/slowmonster/mcp-%i.log
StandardError=append:/var/log/slowmonster/mcp-%i.log

NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/opt/slowmonster /var/log/slowmonster
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

`After=slowmonster@%i.service` is soft ordering only — MCP can start without the gRPC server; tool calls will return errors until the gRPC port answers, and the MCP server will self-heal on restart. No `Requires=`.

The `slowmonster` system user, `/opt/slowmonster/`, and `/var/log/slowmonster/` already exist from the original `setup-host-for-slowmonster` bootstrap. The new template reuses all of them — no new user, no new directory, no new file permissions.

### 4.2 Instances

`slowmonster-mcp@prod` and `slowmonster-mcp@staging`, enabled at the same point the existing `slowmonster@prod` and `slowmonster@staging` instances are enabled (end of `setup-host-for-slowmonster`).

## 5. Configuration

### 5.1 New env files

`/opt/slowmonster/mcp-prod.env` and `/opt/slowmonster/mcp-staging.env`, written by `setup-host-for-slowmonster` alongside the existing `prod.env` / `staging.env`. Format mirrors the existing files; values per env:

**prod (`mcp-prod.env`):**

```env
SLOWMCP_LISTEN=:9090
SLOWMCP_PUBLIC_URL=https://mcp.slowmonster.com
SLOWMCP_AS_ISSUER=https://slowmonster.com
SLOWMCP_GRPC_HOST=127.0.0.1
SLOWMCP_GRPC_PORT=50051
SLOWMCP_GRPC_SKIP_TLS=true
```

**staging (`mcp-staging.env`):**

```env
SLOWMCP_LISTEN=:9091
SLOWMCP_PUBLIC_URL=https://staging.mcp.slowmonster.com
SLOWMCP_AS_ISSUER=https://staging.slowmonster.com
SLOWMCP_GRPC_HOST=127.0.0.1
SLOWMCP_GRPC_PORT=50052
SLOWMCP_GRPC_SKIP_TLS=true
```

### 5.2 Why loopback for gRPC, public URL for JWKS

- **gRPC upstream is loopback (`127.0.0.1`).** Prod-MCP and prod-server live on the same bastion, so MCP-to-gRPC traffic never needs to touch the ALB. Saves LCUs and avoids unnecessary TLS-terminate/re-terminate hops. `SLOWMCP_GRPC_SKIP_TLS=true` is safe here because the connection never leaves the host.
- **JWKS is fetched via the public AS issuer URL** (e.g. `https://slowmonster.com/oauth/jwks`), not loopback. The MCP server validates the JWT `iss` claim against `SLOWMCP_AS_ISSUER`, so the JWKS source must be reachable at exactly that URL. The fetch goes through the ALB and back into the same host — fine, it happens once on startup and on `kid` rotation, with an in-memory cache between.
- **No JWT signing keys on the MCP side.** All token verification is JWKS-based.

### 5.3 setup-host-for-slowmonster changes

`scripts/setup-host-for-slowmonster` gets one parallel `case "$ENV"` block that emits the right `SLOWMCP_*` values per env, alongside the existing `SLOWMOSRV_*` block, plus:

- `cat > $DIR/mcp-$ENV.env`  with `chmod 600` and `chown slowmonster:slowmonster`.
- Installation of `slowmonster-mcp@.service` from `/opt/slowmonster/systemd/slowmonster-mcp@.service` (or inlined as a heredoc, matching the existing pattern for `slowmonster@.service`).
- `systemctl enable slowmonster-mcp@$ENV` in the same loop that enables `slowmonster@$ENV`.
- Extension of the CloudWatch agent's `FILE_COLLECT` builder to also enroll `/var/log/slowmonster/mcp-${ENV}.log` against log stream `mcp-${ENV}` in a new log group `/slowmonster/mcp` (separate group from `/slowmonster/server` for cleaner querying).

## 6. Build & deploy pipeline

### 6.1 slowmonster `justfile`

Extend the existing `build` recipe to also produce `build/mcp`:

```just
build:
    mkdir -p build
    CGO_ENABLED=0 go build -ldflags '-extldflags "-static"' -o build/server  ./cmd/server
    CGO_ENABLED=0 go build -ldflags '-extldflags "-static"' -o build/migrate ./cmd/migrate
    CGO_ENABLED=0 go build -ldflags '-extldflags "-static"' -o build/mcp     ./cmd/mcp
```

### 6.2 slowmonster `scripts/deploy`

Extend to build, upload, and SSM-swap-in `mcp` alongside `server` and `migrate`:

- Add a `go build` line for `./cmd/mcp` next to the existing two.
- Add an `aws s3 cp build/mcp s3://$ARTIFACT_BUCKET/slowmonster/$version/mcp` upload step.
- In the SSM command list, add:

  ```bash
  aws s3 cp s3://$BUCKET/slowmonster/$VERSION/mcp /tmp/mcp-$ENV --region $REGION --no-progress
  install -o slowmonster -g slowmonster -m 0755 /tmp/mcp-$ENV /opt/slowmonster/mcp-$ENV
  systemctl restart slowmonster-mcp@$ENV
  ```

The restart is per-env so prod and staging deploys remain independent — `just deploy staging` restarts only `slowmonster-mcp@staging`.

### 6.3 Dockerfile.server / Dockerfile.mcp

No `Dockerfile.mcp` is needed. `scripts/deploy` already builds locally with `go build`; the existing `Dockerfile.server` is not on the deploy hot path.

## 7. Rollout order

Order matters: some Terraform changes will produce 503s on the new hostnames until the host side is ready, so we stage things to minimize that window.

1. **TF apply — cert + DNS only.** Apply the cert SAN additions and the new Route53 ALIAS records. Wait for ACM validation to complete. At this point the new hostnames resolve but the cert is fresh; nothing else is wired yet.
2. **TF apply — target groups, attachments, listener rules.** New hostnames now route to the ALB, but the TGs have no healthy targets → ALB returns 503. Brief and expected.
3. **`scripts/setup-host-for-slowmonster all`** (re-run). Installs the new `slowmonster-mcp@.service` template, writes `mcp-prod.env` and `mcp-staging.env`, enables both instances, and updates the CloudWatch agent collect list. Instances are *enabled* but the binaries are not present yet, so they will fail to start until the deploy step.
4. **`scripts/deploy staging`** — builds + ships the `mcp` binary, starts `slowmonster-mcp@staging`. Staging TG goes healthy; `staging.mcp.slowmonster.com` becomes reachable.
5. **Smoke test staging-MCP** — hit `https://staging.mcp.slowmonster.com/.well-known/oauth-protected-resource`, then run the `mcpserver` integration test path against the live staging AS to confirm an end-to-end OAuth + tool call works.
6. **`scripts/deploy prod`** — same as step 4 for prod.

### 7.1 Rollback

Per env: `systemctl stop slowmonster-mcp@<env>` causes the TG to go unhealthy and the corresponding ALB rule returns 503. The other three hostnames (web/gRPC, prod/staging) are unaffected. If the listener rule itself needs to be removed (e.g. routing is misconfigured), `terraform destroy -target` on the rule is the next step.

## 8. Risks / open items

- **Health-check endpoint contract.** The plan assumes `/.well-known/oauth-protected-resource` is an unauthenticated static-JSON handler that always returns `200`. The staging-branch design says this is what it does, but the implementation should be verified during plan-writing. If for any reason that handler can return non-200 (e.g. it touches state), add a tiny `/healthz` to `cmd/mcp` instead and point the TG health check at that.
- **Bastion capacity.** Adds two long-lived Go processes to the same EC2 instance. They are stateless thin proxies (one shared `grpc.ClientConn`, an in-memory JWKS cache, per-request auth context), so resident footprint should be in the tens of MB each. If the host is already memory-tight, that is a separate operational concern to check before rollout, not a design decision to make here.
- **Cert re-issue blast radius.** Adding SANs forces ACM to issue a fresh certificate. `create_before_destroy` keeps the old cert live during validation, but the ALB listener is repointed to the new cert in a single `terraform apply` step. Standard ACM/ALB behavior, but worth noting that this is the moment when a misconfigured DNS validation record could affect all six hostnames (four existing + two new) on the listener.
- **CloudWatch log group choice.** New group `/slowmonster/mcp` vs reusing `/slowmonster/server` with a different stream name. The spec assumes a new group for cleaner querying, but this is reversible — collapsing groups later is straightforward.

## 9. Summary of changes

**`infra` repo (this worktree, branch `mcp-deployment`):**

- `slowmonster/systemd/slowmonster-mcp@.service` — new file.
- `scripts/setup-host-for-slowmonster` — add `SLOWMCP_*` env-file generation, install + enable the new template, extend CloudWatch agent collect list.
- `tf/slowmonster/cert.tf` — 2 new SANs.
- `tf/slowmonster/alb.tf` — 2 new target groups, 2 attachments, 2 listener rules.
- `tf/slowmonster/dns.tf` — 4 new Route53 records (A + AAAA per env).

**`slowmonster` repo (separate worktree, to be created):**

- `justfile` — extend `build` recipe.
- `scripts/deploy` — build + upload + SSM-swap-in `mcp`.

**No changes to:** the shared infra TF, the OAuth AS code, the existing `slowmonster@.service` template, the existing `setup-host-for-slowmonster` blocks for the gRPC/web server.

**Marginal AWS bill:** ~$0/month (a small LCU bump on the existing ALB, plus a small CloudWatch Logs ingestion bump from the new log streams).
