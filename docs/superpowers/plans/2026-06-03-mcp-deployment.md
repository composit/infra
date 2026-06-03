# MCP server deployment Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deploy `cmd/mcp` (the staging-branch MCP Resource Server) on the existing bastion EC2 host, fronted by the existing public ALB, on the new hostnames `mcp.slowmonster.com` (prod) and `staging.mcp.slowmonster.com` (staging), with no new always-on AWS resources.

**Architecture:** Mirror the existing `cmd/server` deployment pattern for a third service. Add a sibling systemd template `slowmonster-mcp@.service`, two new ALB target groups, two listener rules, two ACM SANs, four Route53 records, and `SLOWMCP_*` env files written by the existing host-setup script. Build pipeline gains a third Go binary (`mcp`) alongside `server` and `migrate`. MCP talks to the local gRPC server over loopback (`127.0.0.1:50051` / `:50052`) and fetches JWKS over the public AS issuer URL.

**Tech Stack:** Go 1.26 (static linux/amd64 binaries), systemd template units, AWS ALB / ACM / Route53 / SSM / S3 / CloudWatch Logs, Terraform (HCL), bash + `aws` CLI for the deploy/setup scripts.

**Spec:** `docs/superpowers/specs/2026-06-03-mcp-deployment-design.md` (this worktree)

**Cross-repo work:** This plan modifies two repos.
- `infra` worktree at `/home/matt/repos/infra/trees/mcp-deployment` (branch `mcp-deployment`, already created): systemd unit, setup-host script, Terraform.
- `slowmonster` worktree to be created at `/home/matt/repos/slowmonster/trees/mcp-deployment` (branch `mcp-deployment` off `staging`): `justfile` build target, `scripts/deploy`.

Tasks 1–3 touch the slowmonster worktree. Tasks 4–13 touch the infra worktree. Tasks 14–17 are deployment actions that touch live AWS resources and the bastion.

---

## Task 1: Create slowmonster worktree

**Files:**
- Create: `/home/matt/repos/slowmonster/trees/mcp-deployment/` (worktree directory)

- [ ] **Step 1: Confirm staging branch exists and includes `cmd/mcp`**

Run from anywhere:

```bash
git -C /home/matt/repos/slowmonster/repo.git branch | grep staging
ls /home/matt/repos/slowmonster/trees/staging/cmd/mcp/main.go
```

Expected: `staging` listed; `main.go` exists.

- [ ] **Step 2: Create the worktree off `staging`**

```bash
git -C /home/matt/repos/slowmonster/repo.git worktree add \
  /home/matt/repos/slowmonster/trees/mcp-deployment \
  -b mcp-deployment staging
```

Expected: `Preparing worktree (new branch 'mcp-deployment')` and `HEAD is now at <sha> <message>`.

- [ ] **Step 3: Verify the worktree is clean and on the right branch**

```bash
git -C /home/matt/repos/slowmonster/trees/mcp-deployment status --short
git -C /home/matt/repos/slowmonster/trees/mcp-deployment branch --show-current
ls /home/matt/repos/slowmonster/trees/mcp-deployment/cmd/mcp/main.go
```

Expected: clean working tree; branch is `mcp-deployment`; the `cmd/mcp/main.go` file exists (i.e. the staging branch's MCP code is present in this worktree).

---

## Task 2: Add `mcp` to the slowmonster `justfile` build target

**Files:**
- Modify: `/home/matt/repos/slowmonster/trees/mcp-deployment/justfile:53-60`

- [ ] **Step 1: Read the current `build` recipe**

The recipe currently builds two binaries (lines 53–60):

```just
# Build server and migrate binaries
build:
    mkdir -p build
    CGO_ENABLED=0 go build \
        -ldflags '-extldflags "-static"' \
        -o build/server ./cmd/server
    CGO_ENABLED=0 go build \
        -ldflags '-extldflags "-static"' \
        -o build/migrate ./cmd/migrate
```

- [ ] **Step 2: Extend it to also build `mcp`**

Edit the recipe to add a third `go build` block and update the comment:

```just
# Build server, migrate, and mcp binaries
build:
    mkdir -p build
    CGO_ENABLED=0 go build \
        -ldflags '-extldflags "-static"' \
        -o build/server ./cmd/server
    CGO_ENABLED=0 go build \
        -ldflags '-extldflags "-static"' \
        -o build/migrate ./cmd/migrate
    CGO_ENABLED=0 go build \
        -ldflags '-extldflags "-static"' \
        -o build/mcp ./cmd/mcp
```

- [ ] **Step 3: Run the build to verify all three binaries are produced**

```bash
cd /home/matt/repos/slowmonster/trees/mcp-deployment && just build
```

Expected: no error output. Then:

```bash
ls -la build/
```

Expected: three executable files — `server`, `migrate`, `mcp`.

- [ ] **Step 4: Smoke-test that `build/mcp` runs and prints a config error**

```bash
./build/mcp 2>&1 | head -3
```

Expected: a single error line like `... server init: dial grpc: ... SLOWMCP_PUBLIC_URL is required` (or similar — whichever required env var is checked first by `mcpserver.Load`). The point is the binary executes and reaches the config-validation path, not that it stays running.

- [ ] **Step 5: Commit**

```bash
cd /home/matt/repos/slowmonster/trees/mcp-deployment
git add justfile
git commit -m "feat(build): add mcp to the build recipe"
```

---

## Task 3: Extend `scripts/deploy` to build, upload, and swap-in `mcp`

**Files:**
- Modify: `/home/matt/repos/slowmonster/trees/mcp-deployment/scripts/deploy:31-48` (local build + S3 upload sections)
- Modify: `/home/matt/repos/slowmonster/trees/mcp-deployment/scripts/deploy:65-97` (SSM command list)

The current script builds `server` and `migrate` locally, uploads both to S3, then runs an SSM command on the bastion that downloads each artifact, installs it under `/opt/slowmonster/`, runs migrations, restarts `slowmonster@$ENV`, and probes `/healthz`. We extend each of those three sections to also handle `mcp`.

- [ ] **Step 1: Extend the local build section**

After the existing `migrate` build block (line 39), add a third `go build` for `mcp`. The section ends up as:

```bash
# Build
echo "==> Building binaries ($version)..."
mkdir -p build
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build \
  -ldflags '-extldflags "-static"' \
  -o build/server ./cmd/server
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build \
  -ldflags '-extldflags "-static"' \
  -o build/migrate ./cmd/migrate
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build \
  -ldflags '-extldflags "-static"' \
  -o build/mcp ./cmd/mcp
```

- [ ] **Step 2: Extend the S3 upload section**

After the existing `migrate` upload block (line 48), add a third `aws s3 cp` for `mcp`. The section ends up as:

```bash
# Upload to S3
echo "==> Uploading to s3://$ARTIFACT_BUCKET/slowmonster/$version/..."
aws s3 cp build/server \
  "s3://$ARTIFACT_BUCKET/slowmonster/$version/server" \
  --region "$AWS_REGION"
aws s3 cp build/migrate \
  "s3://$ARTIFACT_BUCKET/slowmonster/$version/migrate" \
  --region "$AWS_REGION"
aws s3 cp build/mcp \
  "s3://$ARTIFACT_BUCKET/slowmonster/$version/mcp" \
  --region "$AWS_REGION"
```

- [ ] **Step 3: Extend the SSM command JSON to also install + restart `mcp`**

The current command list (lines 70–97) downloads server + migrate, installs them, runs migrations, restarts `slowmonster@$ENV`, then probes `/healthz`. We add three more steps: download mcp, install mcp, restart `slowmonster-mcp@$ENV`. The new list reads:

```jq
'{commands: [
    "set -e",
    "ENV=\($env)",
    "VERSION=\($version)",
    "BUCKET=\($bucket)",
    "REGION=\($region)",
    "DIR=/opt/slowmonster",
    "",
    "echo \"==> Downloading artifacts...\"",
    "aws s3 cp s3://$BUCKET/slowmonster/$VERSION/server /tmp/server-$ENV --region $REGION --no-progress",
    "aws s3 cp s3://$BUCKET/slowmonster/$VERSION/migrate /tmp/migrate-$ENV --region $REGION --no-progress",
    "aws s3 cp s3://$BUCKET/slowmonster/$VERSION/mcp /tmp/mcp-$ENV --region $REGION --no-progress",
    "",
    "echo \"==> Installing binaries...\"",
    "mv /tmp/server-$ENV $DIR/server-$ENV",
    "mv /tmp/migrate-$ENV $DIR/migrate-$ENV",
    "mv /tmp/mcp-$ENV $DIR/mcp-$ENV",
    "chmod 755 $DIR/server-$ENV $DIR/migrate-$ENV $DIR/mcp-$ENV",
    "chown slowmonster:slowmonster $DIR/server-$ENV $DIR/migrate-$ENV $DIR/mcp-$ENV",
    "",
    "echo \"==> Running migrations...\"",
    "sudo -u slowmonster bash -c \"set -a; source $DIR/$ENV.env; set +a; $DIR/migrate-$ENV\"",
    "",
    "echo \"==> Restarting services...\"",
    "systemctl restart slowmonster@$ENV",
    "systemctl restart slowmonster-mcp@$ENV",
    "HTTP_PORT=$(grep \"^SLOWMOSRV_HTTP_PORT=\" $DIR/$ENV.env | cut -d= -f2)",
    "MCP_PORT=$(grep \"^SLOWMCP_LISTEN=\" $DIR/mcp-$ENV.env | cut -d= -f2 | tr -d :)",
    "echo \"==> Probing http://127.0.0.1:$HTTP_PORT/healthz...\"",
    "for i in $(seq 1 30); do if curl -fsS --max-time 2 http://127.0.0.1:$HTTP_PORT/healthz >/dev/null; then echo \"  -> server healthy after ${i}s\"; break; fi; if [ $i -eq 30 ]; then echo \"server healthz never returned 200 after 30s\" >&2; systemctl status slowmonster@$ENV --no-pager || true; journalctl -u slowmonster@$ENV -n 50 --no-pager || true; exit 1; fi; sleep 1; done",
    "echo \"==> Probing http://127.0.0.1:$MCP_PORT/.well-known/oauth-protected-resource...\"",
    "for i in $(seq 1 30); do if curl -fsS --max-time 2 http://127.0.0.1:$MCP_PORT/.well-known/oauth-protected-resource >/dev/null; then echo \"  -> mcp healthy after ${i}s\"; break; fi; if [ $i -eq 30 ]; then echo \"mcp probe never returned 200 after 30s\" >&2; systemctl status slowmonster-mcp@$ENV --no-pager || true; journalctl -u slowmonster-mcp@$ENV -n 50 --no-pager || true; exit 1; fi; sleep 1; done",
    "echo \"==> Deployed $VERSION to $ENV successfully\""
  ]}'
```

Notes:
- The MCP port is parsed from `mcp-$ENV.env` (`SLOWMCP_LISTEN=:9090` → strip `:` → `9090`). This file will be created in Task 6; the deploy will fail at this `grep` step until Task 14 has been run on the host.
- The MCP probe targets the unauthenticated `/.well-known/oauth-protected-resource` endpoint (confirmed at `internal/mcpserver/server.go:75` — registered before `authMiddleware`).

- [ ] **Step 4: Syntax-check the modified script**

```bash
cd /home/matt/repos/slowmonster/trees/mcp-deployment
bash -n scripts/deploy
```

Expected: no output (clean).

- [ ] **Step 5: Diff-review**

```bash
git -C /home/matt/repos/slowmonster/trees/mcp-deployment diff scripts/deploy
```

Confirm visually that:
- Three `go build` blocks (server, migrate, mcp) are present in the local build section.
- Three `aws s3 cp` blocks are present in the upload section.
- The SSM commands list downloads, installs, and restarts `mcp` alongside the existing server/migrate handling.
- Both probes (server `/healthz` and mcp `/.well-known/oauth-protected-resource`) are present.

- [ ] **Step 6: Commit**

```bash
cd /home/matt/repos/slowmonster/trees/mcp-deployment
git add scripts/deploy
git commit -m "feat(deploy): ship and restart mcp alongside server"
```

---

## Task 4: Add the `slowmonster-mcp@.service` systemd template

**Files:**
- Create: `/home/matt/repos/infra/trees/mcp-deployment/slowmonster/systemd/slowmonster-mcp@.service`

- [ ] **Step 1: Read the existing sibling template for reference**

Read `/home/matt/repos/infra/trees/mcp-deployment/slowmonster/systemd/slowmonster@.service`. Confirm it uses `ExecStart=/opt/slowmonster/server-%i`, `EnvironmentFile=/opt/slowmonster/%i.env`, runs as user/group `slowmonster`, and has the standard hardening block (`NoNewPrivileges`, `ProtectSystem=strict`, `ProtectHome`, `ReadWritePaths=/opt/slowmonster /var/log/slowmonster`, `PrivateTmp`).

- [ ] **Step 2: Create the new template**

Write the file with this content:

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

# Hardening
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/opt/slowmonster /var/log/slowmonster
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

Key choices, all per the spec:
- `After=slowmonster@%i.service` is soft ordering only (no `Requires=`); the MCP server tolerates a missing gRPC backend by returning errors on tool calls.
- ExecStart and EnvironmentFile use the `mcp-%i` prefix so prod and staging stay separated (`mcp-prod`, `mcp-staging`) without colliding with the existing `server-%i` instances.
- Log file path is `mcp-%i.log` so it can be enrolled in a separate CloudWatch stream (Task 7).

- [ ] **Step 3: Diff against the sibling to spot inconsistencies**

```bash
diff /home/matt/repos/infra/trees/mcp-deployment/slowmonster/systemd/slowmonster@.service \
     /home/matt/repos/infra/trees/mcp-deployment/slowmonster/systemd/slowmonster-mcp@.service
```

Expected differences: `Description`, the `slowmonster@%i.service` entry in `After=`, `ExecStart`, `EnvironmentFile`, the two `Standard*=` log paths. Everything else (User/Group, hardening block) should be byte-identical.

- [ ] **Step 4: Verify the unit file syntax**

```bash
systemd-analyze verify \
  /home/matt/repos/infra/trees/mcp-deployment/slowmonster/systemd/slowmonster-mcp@.service \
  2>&1 | head -20
```

Expected: either no output (clean) or only the well-known warning `slowmonster-mcp@.service: Unit configured to use KillMode=none. This is unsafe...` style noise that is not relevant here — the `slowmonster@.service` sibling produces the same baseline output, so use it as the reference for what "OK" looks like. There must be no `Failed to parse`, no `Unknown key`, no `Invalid setting` lines.

(If `systemd-analyze` isn't on PATH outside the container: `nix-shell -p systemd --run "systemd-analyze verify <path>"`.)

- [ ] **Step 5: Commit**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
git add slowmonster/systemd/slowmonster-mcp@.service
git commit -m "feat(systemd): add slowmonster-mcp@.service template"
```

---

## Task 5: Extend `setup-host-for-slowmonster` with MCP env-file generation

**Files:**
- Modify: `/home/matt/repos/infra/trees/mcp-deployment/scripts/setup-host-for-slowmonster:97-153` (per-env config loop and env-file emit)

The script's per-env loop currently sets `GRPC_PORT`, `HTTP_PORT`, `DB_SCHEMA`, and webauthn RP fields per env, then writes a single `<env>.env` file under `/opt/slowmonster/`. We add a new `MCP_PORT`, `MCP_PUBLIC_URL`, `MCP_AS_ISSUER` set per env, and a second `cat > $DIR/mcp-<env>.env` block.

- [ ] **Step 1: Extend the per-env `case "$ENV"` block to include MCP-specific values**

Current block (lines 97–110):

```bash
case "$ENV" in
  prod)
    GRPC_PORT=50051; HTTP_PORT=8080; DB_SCHEMA=slowmonster_prod
    RP_DISPLAY_NAME="Slowmonster"
    RP_ID="slowmonster.com"
    RP_ORIGINS="https://slowmonster.com"
    ;;
  staging)
    GRPC_PORT=50052; HTTP_PORT=8081; DB_SCHEMA=slowmonster_staging
    RP_DISPLAY_NAME="Slowmonster (staging)"
    RP_ID="staging.slowmonster.com"
    RP_ORIGINS="https://staging.slowmonster.com"
    ;;
esac
```

Edit to add three MCP variables per env:

```bash
case "$ENV" in
  prod)
    GRPC_PORT=50051; HTTP_PORT=8080; DB_SCHEMA=slowmonster_prod
    RP_DISPLAY_NAME="Slowmonster"
    RP_ID="slowmonster.com"
    RP_ORIGINS="https://slowmonster.com"
    MCP_PORT=9090
    MCP_PUBLIC_URL="https://mcp.slowmonster.com"
    MCP_AS_ISSUER="https://slowmonster.com"
    ;;
  staging)
    GRPC_PORT=50052; HTTP_PORT=8081; DB_SCHEMA=slowmonster_staging
    RP_DISPLAY_NAME="Slowmonster (staging)"
    RP_ID="staging.slowmonster.com"
    RP_ORIGINS="https://staging.slowmonster.com"
    MCP_PORT=9091
    MCP_PUBLIC_URL="https://staging.mcp.slowmonster.com"
    MCP_AS_ISSUER="https://staging.slowmonster.com"
    ;;
esac
```

- [ ] **Step 2: Add the `mcp-<env>.env` file emission**

After the existing `EOF` that closes the `$DIR/$ENV.env` heredoc and the two `chmod`/`chown` lines for it (around lines 141–143), add a second heredoc + permission block:

```bash
  cat > $DIR/mcp-$ENV.env <<EOF
SLOWMCP_LISTEN=:$MCP_PORT
SLOWMCP_PUBLIC_URL=$MCP_PUBLIC_URL
SLOWMCP_AS_ISSUER=$MCP_AS_ISSUER
SLOWMCP_GRPC_HOST=127.0.0.1
SLOWMCP_GRPC_PORT=$GRPC_PORT
SLOWMCP_GRPC_SKIP_TLS=true
EOF
  chmod 600 $DIR/mcp-$ENV.env
  chown slowmonster:slowmonster $DIR/mcp-$ENV.env
```

This goes inside the existing `for ENV in __ENVS__; do ... done` loop, after the existing JWT key-write block (around line 149) and before the existing `echo "  -> Wrote $DIR/$ENV.env and JWT keys"` (line 151). Update that echo to also mention the new file:

```bash
  echo "  -> Wrote $DIR/$ENV.env, $DIR/mcp-$ENV.env, and JWT keys"
```

- [ ] **Step 3: Syntax-check the script**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
bash -n scripts/setup-host-for-slowmonster
```

Expected: no output. (The script uses `__PLACEHOLDER__` substitution that gets resolved at runtime; `bash -n` only checks shell syntax, which is what we want.)

- [ ] **Step 4: Diff-review**

```bash
git -C /home/matt/repos/infra/trees/mcp-deployment diff scripts/setup-host-for-slowmonster
```

Confirm only the per-env `case` block and the inside-the-loop env-file emission changed; nothing else (no formatting drift, no accidental deletions).

- [ ] **Step 5: Commit**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
git add scripts/setup-host-for-slowmonster
git commit -m "feat(setup-host): write mcp-<env>.env per environment"
```

---

## Task 6: Extend `setup-host-for-slowmonster` to install and enable the new systemd template

**Files:**
- Modify: `/home/matt/repos/infra/trees/mcp-deployment/scripts/setup-host-for-slowmonster:155-189` (systemd-unit install block + enable loop)

The script currently writes the `slowmonster@.service` template inline as a heredoc, runs `systemctl daemon-reload`, then enables `slowmonster@$ENV` for each configured env. We add a second heredoc for the MCP template, share the single daemon-reload, and add a second `systemctl enable` call inside the existing loop.

- [ ] **Step 1: Add the second heredoc emitting `slowmonster-mcp@.service`**

Immediately after the existing closing `UNIT` line (around line 182) and before `systemctl daemon-reload` (line 184), add:

```bash
cat > /etc/systemd/system/slowmonster-mcp@.service <<'UNIT'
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

# Hardening
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/opt/slowmonster /var/log/slowmonster
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
```

The contents are byte-for-byte the same as the file created in Task 4. We duplicate them here because the host gets the unit via this SSM-driven script, not from a synced filesystem.

- [ ] **Step 2: Extend the enable loop to enable both templates per env**

The current loop (lines 186–189):

```bash
for ENV in __ENVS__; do
  systemctl enable slowmonster@$ENV
  echo "  -> Enabled slowmonster@$ENV"
done
```

becomes:

```bash
for ENV in __ENVS__; do
  systemctl enable slowmonster@$ENV
  systemctl enable slowmonster-mcp@$ENV
  echo "  -> Enabled slowmonster@$ENV and slowmonster-mcp@$ENV"
done
```

- [ ] **Step 3: Syntax-check**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
bash -n scripts/setup-host-for-slowmonster
```

Expected: no output.

- [ ] **Step 4: Confirm the embedded unit text matches Task 4's file**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
diff <(sed -n "/cat > \/etc\/systemd\/system\/slowmonster-mcp@.service/,/^UNIT$/p" scripts/setup-host-for-slowmonster | sed -e '1d;$d') \
     slowmonster/systemd/slowmonster-mcp@.service
```

Expected: no diff. Drift between the two would mean the on-disk file (Task 4) and the deployed unit (this task) describe different services — a recipe for confusion later.

- [ ] **Step 5: Commit**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
git add scripts/setup-host-for-slowmonster
git commit -m "feat(setup-host): install and enable slowmonster-mcp@.service"
```

---

## Task 7: Extend `setup-host-for-slowmonster` to forward MCP logs to CloudWatch

**Files:**
- Modify: `/home/matt/repos/infra/trees/mcp-deployment/scripts/setup-host-for-slowmonster:195-223` (CloudWatch agent config builder)

The script currently builds a `FILE_COLLECT` JSON fragment per env containing the path `/var/log/slowmonster/${ENV}.log` against log group `/slowmonster/server`. We extend the loop body so each env contributes a second entry for `/var/log/slowmonster/mcp-${ENV}.log` against a new log group `/slowmonster/mcp`.

- [ ] **Step 1: Edit the FILE_COLLECT loop to emit two entries per env**

The current loop (lines 196–207):

```bash
FILE_COLLECT=""
for ENV in __ENVS__; do
  if [ -n "$FILE_COLLECT" ]; then
    FILE_COLLECT="${FILE_COLLECT},"
  fi
  FILE_COLLECT="${FILE_COLLECT}
          {
            \"file_path\": \"/var/log/slowmonster/${ENV}.log\",
            \"log_group_name\": \"/slowmonster/server\",
            \"log_stream_name\": \"${ENV}\"
          }"
done
```

becomes:

```bash
FILE_COLLECT=""
for ENV in __ENVS__; do
  if [ -n "$FILE_COLLECT" ]; then
    FILE_COLLECT="${FILE_COLLECT},"
  fi
  FILE_COLLECT="${FILE_COLLECT}
          {
            \"file_path\": \"/var/log/slowmonster/${ENV}.log\",
            \"log_group_name\": \"/slowmonster/server\",
            \"log_stream_name\": \"${ENV}\"
          },
          {
            \"file_path\": \"/var/log/slowmonster/mcp-${ENV}.log\",
            \"log_group_name\": \"/slowmonster/mcp\",
            \"log_stream_name\": \"${ENV}\"
          }"
done
```

The inner `,` between the two `{...}` blocks is intentional — it separates the two entries inside one env's contribution; the outer `,` (added by the `if [ -n "$FILE_COLLECT" ]` check) separates entries from successive envs.

- [ ] **Step 2: Syntax-check**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
bash -n scripts/setup-host-for-slowmonster
```

Expected: no output.

- [ ] **Step 3: Confirm the produced JSON is valid for the `all` case**

Smoke-test the FILE_COLLECT builder in isolation:

```bash
ENVS="staging prod"
FILE_COLLECT=""
for ENV in $ENVS; do
  if [ -n "$FILE_COLLECT" ]; then FILE_COLLECT="${FILE_COLLECT},"; fi
  FILE_COLLECT="${FILE_COLLECT}
          {
            \"file_path\": \"/var/log/slowmonster/${ENV}.log\",
            \"log_group_name\": \"/slowmonster/server\",
            \"log_stream_name\": \"${ENV}\"
          },
          {
            \"file_path\": \"/var/log/slowmonster/mcp-${ENV}.log\",
            \"log_group_name\": \"/slowmonster/mcp\",
            \"log_stream_name\": \"${ENV}\"
          }"
done
printf '%s\n' "[${FILE_COLLECT}]" | jq -c '.'
```

Expected: a one-line JSON array of four objects with `file_path` paths for `staging.log`, `mcp-staging.log`, `prod.log`, `mcp-prod.log`. `jq` exits 0; no parse errors.

- [ ] **Step 4: Commit**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
git add scripts/setup-host-for-slowmonster
git commit -m "feat(setup-host): forward mcp logs to CloudWatch"
```

---

## Task 8: Add MCP hostnames as ACM SANs

**Files:**
- Modify: `/home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/cert.tf:7-11`

- [ ] **Step 1: Read the current SAN list**

The cert resource lists three SANs after the `domain_name`:

```hcl
resource "aws_acm_certificate" "public" {
  domain_name = "slowmonster.com"

  subject_alternative_names = [
    "staging.slowmonster.com",
    "slowmo.sh",
    "staging.slowmo.sh",
  ]
  ...
}
```

- [ ] **Step 2: Add the two new SANs**

Edit the `subject_alternative_names` list to add `mcp.slowmonster.com` and `staging.mcp.slowmonster.com`:

```hcl
  subject_alternative_names = [
    "staging.slowmonster.com",
    "slowmo.sh",
    "staging.slowmo.sh",
    "mcp.slowmonster.com",
    "staging.mcp.slowmonster.com",
  ]
```

- [ ] **Step 3: `terraform fmt` and `terraform validate`**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster
terraform fmt
terraform validate
```

Expected: `fmt` reformats (or does nothing); `validate` reports `Success! The configuration is valid.`

If `terraform` isn't on PATH: `nix-shell -p terraform --run "terraform fmt && terraform validate"`.

- [ ] **Step 4: `terraform plan` and inspect**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster
terraform plan -out=cert-sans.tfplan
```

Expected `plan` output contains:

- `aws_acm_certificate.public must be replaced` (because changing SANs forces a new cert; `create_before_destroy = true` makes this safe).
- Two new `aws_route53_record.cert_validation["mcp.slowmonster.com"]` and `["staging.mcp.slowmonster.com"]` resources to be created (the `for_each` over `domain_validation_options` picks them up automatically).
- `aws_acm_certificate_validation.public` updated to validate the new cert.
- `aws_lb_listener.https.certificate_arn` updated to point at the new cert ARN (this happens after the new cert is validated thanks to `create_before_destroy`).

If `plan` shows anything outside this set (e.g. changes to existing target groups or DNS records), stop and re-read the diff — there should be no incidental changes.

- [ ] **Step 5: Commit the plan file and the source change**

Don't apply yet — applies are batched at Task 14. Just commit the source change:

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
git add tf/slowmonster/cert.tf
git commit -m "feat(tf): add mcp hostnames to ACM cert SANs"
```

The `cert-sans.tfplan` file should not be committed; remove it:

```bash
rm /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/cert-sans.tfplan
```

(We re-`plan` immediately before applying in Task 14 so the plan reflects the actual current AWS state.)

---

## Task 9: Add target groups, attachments, and listener rules for MCP

**Files:**
- Modify: `/home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/alb.tf` (append to end)

Two target groups (one per env), two `aws_lb_target_group_attachment` resources, and two `aws_lb_listener_rule` resources at priorities 140 and 150.

- [ ] **Step 1: Append the new target groups**

Add at the end of `alb.tf`:

```hcl
# --- MCP target groups ---

resource "aws_lb_target_group" "prod_mcp" {
  name        = "slowmonster-prod-mcp"
  port        = 9090
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.terraform_remote_state.shared.outputs.vpc_id

  health_check {
    path                = "/.well-known/oauth-protected-resource"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Project     = "slowmonster"
    Environment = "prod"
  }
}

resource "aws_lb_target_group" "stg_mcp" {
  name        = "slowmonster-stg-mcp"
  port        = 9091
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.terraform_remote_state.shared.outputs.vpc_id

  health_check {
    path                = "/.well-known/oauth-protected-resource"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Project     = "slowmonster"
    Environment = "staging"
  }
}
```

- [ ] **Step 2: Append the target group attachments**

```hcl
# --- MCP target attachments ---

resource "aws_lb_target_group_attachment" "prod_mcp" {
  target_group_arn = aws_lb_target_group.prod_mcp.arn
  target_id        = data.terraform_remote_state.shared.outputs.host_instance_id
  port             = 9090
}

resource "aws_lb_target_group_attachment" "stg_mcp" {
  target_group_arn = aws_lb_target_group.stg_mcp.arn
  target_id        = data.terraform_remote_state.shared.outputs.host_instance_id
  port             = 9091
}
```

- [ ] **Step 3: Append the listener rules**

```hcl
# --- MCP listener rules ---

resource "aws_lb_listener_rule" "prod_mcp" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 140

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.prod_mcp.arn
  }

  condition {
    host_header {
      values = ["mcp.slowmonster.com"]
    }
  }
}

resource "aws_lb_listener_rule" "stg_mcp" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 150

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.stg_mcp.arn
  }

  condition {
    host_header {
      values = ["staging.mcp.slowmonster.com"]
    }
  }
}
```

- [ ] **Step 4: `terraform fmt` and `terraform validate`**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster
terraform fmt
terraform validate
```

Expected: `validate` reports `Success! The configuration is valid.`

- [ ] **Step 5: `terraform plan` and inspect**

```bash
terraform plan -out=alb-mcp.tfplan
```

Expected new resources:

- `aws_lb_target_group.prod_mcp` (create)
- `aws_lb_target_group.stg_mcp` (create)
- `aws_lb_target_group_attachment.prod_mcp` (create)
- `aws_lb_target_group_attachment.stg_mcp` (create)
- `aws_lb_listener_rule.prod_mcp` (create)
- `aws_lb_listener_rule.stg_mcp` (create)

Plus the pre-existing pending changes from Task 8 (cert replacement, two new cert_validation records, listener cert_arn change). Nothing else.

- [ ] **Step 6: Commit and discard the plan file**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
git add tf/slowmonster/alb.tf
git commit -m "feat(tf): add mcp target groups, attachments, and listener rules"
rm /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/alb-mcp.tfplan
```

---

## Task 10: Add Route53 ALIAS records for MCP hostnames

**Files:**
- Modify: `/home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/dns.tf` (append before the `cert_validation_options` `locals` block, which is at the end)

We add four Route53 records: A + AAAA for `mcp.slowmonster.com` and A + AAAA for `staging.mcp.slowmonster.com`. They follow the exact pattern of the existing `slowmonster_com_a/aaaa` and `staging_slowmonster_com_a/aaaa` records.

- [ ] **Step 1: Append the four Route53 records**

Add after the existing `staging_slowmo_sh_aaaa` block (around line 122) and before the `locals { cert_validation_options = ... }` block:

```hcl
resource "aws_route53_record" "mcp_slowmonster_com_a" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "mcp.slowmonster.com"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "mcp_slowmonster_com_aaaa" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "mcp.slowmonster.com"
  type    = "AAAA"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "staging_mcp_slowmonster_com_a" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "staging.mcp.slowmonster.com"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "staging_mcp_slowmonster_com_aaaa" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "staging.mcp.slowmonster.com"
  type    = "AAAA"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}
```

- [ ] **Step 2: `terraform fmt` and `terraform validate`**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster
terraform fmt
terraform validate
```

Expected: `validate` reports success.

- [ ] **Step 3: `terraform plan` and inspect**

```bash
terraform plan -out=dns-mcp.tfplan
```

Expected new resources (in addition to the cumulative changes from Tasks 8 and 9):

- `aws_route53_record.mcp_slowmonster_com_a` (create)
- `aws_route53_record.mcp_slowmonster_com_aaaa` (create)
- `aws_route53_record.staging_mcp_slowmonster_com_a` (create)
- `aws_route53_record.staging_mcp_slowmonster_com_aaaa` (create)

The cert-validation `for_each` block automatically picks up the new SANs from Task 8, so two `aws_route53_record.cert_validation["..."]` resources will also be in the plan. No other changes.

- [ ] **Step 4: Commit and discard the plan file**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
git add tf/slowmonster/dns.tf
git commit -m "feat(tf): add Route53 records for mcp hostnames"
rm /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/dns-mcp.tfplan
```

---

## Task 11: Plan self-review — fresh-eyes pass on the committed code

This task is a verification gate before we start touching live AWS resources. No edits — just confirm what's been committed across Tasks 1–10 is internally consistent.

- [ ] **Step 1: Confirm both branches contain the expected commits**

```bash
git -C /home/matt/repos/slowmonster/trees/mcp-deployment log --oneline staging..mcp-deployment
git -C /home/matt/repos/infra/trees/mcp-deployment log --oneline main..mcp-deployment
```

Expected slowmonster log: 2 commits (justfile, scripts/deploy).
Expected infra log: at least 6 commits — spec doc + 6 task-feature commits (systemd unit, three setup-host edits, cert.tf, alb.tf, dns.tf).

- [ ] **Step 2: Confirm port numbers agree everywhere**

```bash
grep -rn 'SLOWMCP_LISTEN\|MCP_PORT=\|port *= *909' \
  /home/matt/repos/infra/trees/mcp-deployment/scripts/setup-host-for-slowmonster \
  /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/alb.tf
```

Expected: `MCP_PORT=9090` for prod, `MCP_PORT=9091` for staging in the setup-host script; `port = 9090` and `port = 9091` in alb.tf for the two target groups and two attachments. Every appearance of 9090 corresponds to prod; every 9091 to staging.

- [ ] **Step 3: Confirm hostnames agree everywhere**

```bash
grep -rn 'mcp\.slowmonster\.com\|staging\.mcp\.slowmonster\.com\|MCP_PUBLIC_URL=\|MCP_AS_ISSUER=' \
  /home/matt/repos/infra/trees/mcp-deployment/scripts/setup-host-for-slowmonster \
  /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/cert.tf \
  /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/alb.tf \
  /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/dns.tf
```

Expected: `mcp.slowmonster.com` and `staging.mcp.slowmonster.com` each appear in all four files (cert.tf SAN, alb.tf listener rule, dns.tf A + AAAA, setup-host MCP env file). `MCP_AS_ISSUER` is `https://slowmonster.com` for prod and `https://staging.slowmonster.com` for staging (NOT the mcp.* hostnames — the issuer is the OAuth AS, which lives on the existing web hostname).

- [ ] **Step 4: Confirm the systemd template on disk matches the one embedded in setup-host**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
diff <(sed -n "/cat > \/etc\/systemd\/system\/slowmonster-mcp@.service/,/^UNIT$/p" scripts/setup-host-for-slowmonster | sed -e '1d;$d') \
     slowmonster/systemd/slowmonster-mcp@.service
```

Expected: no diff.

- [ ] **Step 5: Confirm working trees are clean**

```bash
git -C /home/matt/repos/slowmonster/trees/mcp-deployment status --short
git -C /home/matt/repos/infra/trees/mcp-deployment status --short
```

Expected: both clean. If any unstaged change remains (e.g. a stray `.tfplan` file), clean it up before proceeding.

If any of steps 2–4 reveal an inconsistency, **stop here** and write a fix as a new commit on the appropriate branch before moving on. The remaining tasks change live AWS state and the bastion — they are not the right place to discover that `9091` is `9092` somewhere or that a hostname is misspelled.

---

## Task 12: Apply Terraform — cert SANs + DNS records

**Files (changed live):**
- ACM cert `aws_acm_certificate.public` (re-issued with new SANs)
- 4 new Route53 records on the `slowmonster.com` zone
- 2 new `aws_route53_record.cert_validation["mcp.slowmonster.com"]` and `["staging.mcp.slowmonster.com"]`
- `aws_acm_certificate_validation.public` (updated to validate new cert)
- `aws_lb_listener.https.certificate_arn` (repointed at the new cert ARN after validation completes)

This is the first task that touches live AWS state. The cert re-issue is the highest-risk step — `create_before_destroy = true` keeps the old cert live during validation, so the existing four hostnames stay up.

- [ ] **Step 1: Re-`plan` against current AWS state**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster
terraform init -upgrade
terraform plan -target=aws_acm_certificate.public \
               -target='aws_route53_record.cert_validation' \
               -target=aws_acm_certificate_validation.public \
               -target=aws_route53_record.mcp_slowmonster_com_a \
               -target=aws_route53_record.mcp_slowmonster_com_aaaa \
               -target=aws_route53_record.staging_mcp_slowmonster_com_a \
               -target=aws_route53_record.staging_mcp_slowmonster_com_aaaa \
               -target=aws_lb_listener.https \
               -out=stage1.tfplan
```

Expected plan output is the set described in the "Files (changed live)" block above, no more. Review the listener change in particular: the only attribute that should change on `aws_lb_listener.https` is `certificate_arn`.

- [ ] **Step 2: Apply**

```bash
terraform apply stage1.tfplan
```

Expected timeline:
- Route53 records created in seconds.
- ACM cert request created immediately; validation records `for_each`-created in parallel.
- ACM validation completes in 1–5 minutes (typically ~1 minute with Route53-managed validation).
- Listener cert_arn updated last.

If ACM validation hangs past 10 minutes, check the validation record contents against `aws_acm_certificate.public.domain_validation_options` in the AWS console — a previously-existing record with `allow_overwrite=true` should be overwriting cleanly, but verify.

- [ ] **Step 3: Confirm DNS resolves and TLS works**

```bash
dig +short mcp.slowmonster.com
dig +short staging.mcp.slowmonster.com
curl -sI https://mcp.slowmonster.com/ | head -3
curl -sI https://staging.mcp.slowmonster.com/ | head -3
```

Expected: both `dig` queries return the ALB's IPs. Both `curl` calls return `HTTP/2 404` (the listener's default action is `404` for unmatched host-headers; the listener rules from Task 13 aren't applied yet). Critically, `curl` must succeed at the TLS handshake — that's what we're verifying. If `curl` reports a cert error, stop and investigate before proceeding.

- [ ] **Step 4: Clean up plan file**

```bash
rm /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/stage1.tfplan
```

---

## Task 13: Apply Terraform — target groups, attachments, listener rules

**Files (changed live):**
- 2 new target groups
- 2 new target group attachments
- 2 new listener rules at priority 140 and 150

After this step, the new hostnames will route to TGs that have no healthy targets → ALB returns 503. This is expected and brief — the host side will fill in starting at Task 14.

- [ ] **Step 1: `plan` the second batch**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster
terraform plan -target=aws_lb_target_group.prod_mcp \
               -target=aws_lb_target_group.stg_mcp \
               -target=aws_lb_target_group_attachment.prod_mcp \
               -target=aws_lb_target_group_attachment.stg_mcp \
               -target=aws_lb_listener_rule.prod_mcp \
               -target=aws_lb_listener_rule.stg_mcp \
               -out=stage2.tfplan
```

Expected: 6 resources to create, 0 to update, 0 to destroy.

- [ ] **Step 2: Apply**

```bash
terraform apply stage2.tfplan
```

Expected: clean apply in <30 seconds.

- [ ] **Step 3: Confirm ALB rules are in place and TGs are unhealthy**

```bash
curl -sI https://mcp.slowmonster.com/ | head -3
curl -sI https://staging.mcp.slowmonster.com/ | head -3
```

Expected: both return `HTTP/2 503` (TG has no healthy targets — listener rule matched but no upstream). This is the marker that the rule is wired correctly; we'll see this turn into `200` after Task 15.

- [ ] **Step 4: Clean up plan file**

```bash
rm /home/matt/repos/infra/trees/mcp-deployment/tf/slowmonster/stage2.tfplan
```

- [ ] **Step 5: Run a final `terraform plan` to confirm everything is reconciled**

```bash
terraform plan
```

Expected: `No changes. Your infrastructure matches the configuration.` (Or: the only remaining changes are unrelated drift — if so, surface them but do not act on them as part of this work.)

---

## Task 14: Re-run `setup-host-for-slowmonster all`

**Files (changed live):**
- `/opt/slowmonster/mcp-prod.env` (new)
- `/opt/slowmonster/mcp-staging.env` (new)
- `/etc/systemd/system/slowmonster-mcp@.service` (new)
- `slowmonster-mcp@prod` and `slowmonster-mcp@staging` systemd instances (enabled, not yet started — binary doesn't exist)
- CloudWatch agent config (rewritten with two new file collectors)

The bastion is set up via this same script today; rerunning it is idempotent for the existing pieces (env files and the existing systemd template) and additive for the new pieces.

- [ ] **Step 1: Verify the script will run from the right worktree**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
ls scripts/setup-host-for-slowmonster
```

Confirm the script is present and that `git status --short` is clean (no uncommitted changes — otherwise the diff between the script being run and the committed plan is unclear).

- [ ] **Step 2: Run the script**

```bash
cd /home/matt/repos/infra/trees/mcp-deployment
./scripts/setup-host-for-slowmonster all
```

Expected output ends with `Setup succeeded.` followed by the captured stdout from the bastion, which should contain:

- `==> Configuring staging environment...`
- `  -> Wrote /opt/slowmonster/staging.env, /opt/slowmonster/mcp-staging.env, and JWT keys`
- `==> Configuring prod environment...`
- `  -> Wrote /opt/slowmonster/prod.env, /opt/slowmonster/mcp-prod.env, and JWT keys`
- `==> Installing systemd unit...`
- `  -> Enabled slowmonster@staging and slowmonster-mcp@staging`
- `  -> Enabled slowmonster@prod and slowmonster-mcp@prod`
- `==> Installing CloudWatch agent for log forwarding...`
- `  -> CloudWatch agent installed and configured`
- `==> Host setup complete.`

- [ ] **Step 3: Verify on the bastion that artifacts are in place but services aren't running yet**

```bash
aws ssm send-command \
  --instance-ids "$(aws ssm get-parameter --name /shared/bastion-instance-id --query 'Parameter.Value' --output text)" \
  --document-name AWS-RunShellScript \
  --parameters 'commands=["ls -la /opt/slowmonster/mcp-*.env /etc/systemd/system/slowmonster-mcp@.service; systemctl is-enabled slowmonster-mcp@prod slowmonster-mcp@staging; systemctl is-active slowmonster-mcp@prod slowmonster-mcp@staging"]' \
  --comment "verify mcp scaffolding" --query 'Command.CommandId' --output text
```

Wait a few seconds, then `aws ssm get-command-invocation --command-id <id> --instance-id <id> --query StandardOutputContent --output text`.

Expected:
- Both `mcp-prod.env` and `mcp-staging.env` exist with mode `-rw-------` and owner `slowmonster:slowmonster`.
- `/etc/systemd/system/slowmonster-mcp@.service` exists.
- `systemctl is-enabled` reports `enabled` for both instances.
- `systemctl is-active` reports `inactive` (or `failed`) for both — the binary is not yet on disk, so the service can't start. This is expected and will be resolved by Task 15.

---

## Task 15: Deploy to staging and smoke-test MCP-staging

**Files (changed live):**
- `s3://nutrits-artifacts/slowmonster/<sha>/mcp` (uploaded)
- `/opt/slowmonster/mcp-staging` binary (installed)
- `slowmonster-mcp@staging` systemd instance (restarted, now active)
- `slowmonster-stg-mcp` target group health → `healthy`

- [ ] **Step 1: Deploy from the slowmonster worktree**

```bash
cd /home/matt/repos/slowmonster/trees/mcp-deployment
just deploy staging
```

This runs `scripts/deploy staging`, which now (per Task 3) also builds, uploads, installs, and restarts the MCP binary.

Expected output ends with `Deploy succeeded.` followed by the bastion's stdout including:

- `==> Downloading artifacts...` (three `aws s3 cp` lines: server, migrate, mcp)
- `==> Installing binaries...`
- `==> Running migrations...`
- `==> Restarting services...`
- `==> Probing http://127.0.0.1:8081/healthz...` `  -> server healthy after Xs`
- `==> Probing http://127.0.0.1:9091/.well-known/oauth-protected-resource...` `  -> mcp healthy after Xs`
- `==> Deployed <sha> to staging successfully`

If either probe fails:
- For the MCP probe: `aws ssm send-command ... 'journalctl -u slowmonster-mcp@staging -n 80 --no-pager'`. The most common failure modes are missing env vars (config validation), JWKS fetch failure (AS issuer URL wrong), or port collision. The journal will say which.
- For the server probe: unchanged behavior from today.

- [ ] **Step 2: Confirm staging-mcp is reachable via the public hostname**

```bash
curl -sI https://staging.mcp.slowmonster.com/.well-known/oauth-protected-resource
```

Expected: `HTTP/2 200`. Then:

```bash
curl -s https://staging.mcp.slowmonster.com/.well-known/oauth-protected-resource | jq .
```

Expected JSON document with at minimum:

```json
{
  "resource": "https://staging.mcp.slowmonster.com/",
  "authorization_servers": ["https://staging.slowmonster.com"],
  "scopes_supported": ["slowmo.read", "slowmo.write"],
  "bearer_methods_supported": ["header"]
}
```

If `resource` doesn't end with the right hostname or `authorization_servers` doesn't list the staging AS, check `mcp-staging.env` on the host — the values come straight from there.

- [ ] **Step 3: Confirm the auth challenge is wired**

```bash
curl -sI -X POST https://staging.mcp.slowmonster.com/mcp
```

Expected:
- `HTTP/2 401`
- `WWW-Authenticate: Bearer realm="slowmonster-mcp", error="invalid_token", resource_metadata="https://staging.mcp.slowmonster.com/.well-known/oauth-protected-resource"`

This confirms the `authMiddleware` (`internal/mcpserver/server.go:153-188`) is hit and the public URL it advertises is correct.

- [ ] **Step 4: Run the live OAuth + tool-call integration test against staging**

```bash
cd /home/matt/repos/slowmonster/trees/mcp-deployment
SLOWMCP_TEST_BASE_URL="https://staging.mcp.slowmonster.com" \
SLOWMCP_TEST_AS_ISSUER="https://staging.slowmonster.com" \
go test -tags integrationTest -run TestMCP -v ./internal/mcpserver/...
```

(The exact env-var names will depend on what `internal/mcpserver/integration_test.go` reads — adjust to what the test stub actually expects when this task runs. The point is to exercise the live AS + MCP path end-to-end with a real bearer token.)

Expected: test passes. If it does not, do not proceed to Task 16 — fix and re-deploy staging first.

- [ ] **Step 5: Confirm ALB target group health**

```bash
aws elbv2 describe-target-health \
  --target-group-arn "$(aws elbv2 describe-target-groups --names slowmonster-stg-mcp --query 'TargetGroups[0].TargetGroupArn' --output text)" \
  --query 'TargetHealthDescriptions[].TargetHealth'
```

Expected: `State: healthy` for the bastion's instance.

---

## Task 16: Deploy to prod and smoke-test MCP-prod

Same shape as Task 15, against prod. Only run this once Task 15 has fully passed.

- [ ] **Step 1: Deploy from the slowmonster worktree**

```bash
cd /home/matt/repos/slowmonster/trees/mcp-deployment
just deploy prod
```

Expected output mirrors Task 15 Step 1 but for prod ports (8080 server, 9090 MCP).

- [ ] **Step 2: Confirm prod-mcp is reachable**

```bash
curl -sI https://mcp.slowmonster.com/.well-known/oauth-protected-resource
curl -s https://mcp.slowmonster.com/.well-known/oauth-protected-resource | jq .
```

Expected `resource: "https://mcp.slowmonster.com/"`, `authorization_servers: ["https://slowmonster.com"]`.

- [ ] **Step 3: Confirm the auth challenge points at prod**

```bash
curl -sI -X POST https://mcp.slowmonster.com/mcp
```

Expected `WWW-Authenticate` includes `resource_metadata="https://mcp.slowmonster.com/.well-known/oauth-protected-resource"`.

- [ ] **Step 4: Confirm ALB target group health**

```bash
aws elbv2 describe-target-health \
  --target-group-arn "$(aws elbv2 describe-target-groups --names slowmonster-prod-mcp --query 'TargetGroups[0].TargetGroupArn' --output text)" \
  --query 'TargetHealthDescriptions[].TargetHealth'
```

Expected: `State: healthy`.

- [ ] **Step 5: Verify CloudWatch log streams**

```bash
aws logs describe-log-streams --log-group-name /slowmonster/mcp --query 'logStreams[].logStreamName'
```

Expected: array containing both `prod` and `staging` streams. If `/slowmonster/mcp` doesn't exist, the CloudWatch agent didn't pick up the config — re-check Task 7's `FILE_COLLECT` JSON in the agent config file on the host.

---

## Task 17: Finalize

- [ ] **Step 1: Confirm both branches build a clean working tree**

```bash
git -C /home/matt/repos/slowmonster/trees/mcp-deployment status --short
git -C /home/matt/repos/infra/trees/mcp-deployment status --short
git -C /home/matt/repos/slowmonster/trees/mcp-deployment log --oneline staging..mcp-deployment
git -C /home/matt/repos/infra/trees/mcp-deployment log --oneline main..mcp-deployment
```

Expected: both clean; both branches have all their feature commits.

- [ ] **Step 2: Use the finishing-a-development-branch skill**

Invoke `superpowers:finishing-a-development-branch` to decide how to integrate the two branches (PR vs direct merge vs leave for review). Both branches stay on their respective remotes (`origin = git@git.sr.ht:~mr_mattr/...`); coordination decisions about ordering merges are deferred to that skill.

---

## Self-review (run during plan-writing)

**Spec coverage:**
- §3.1 hostnames + port map → Tasks 5 (env vars), 9 (TGs), 10 (DNS) ✓
- §3.2 ACM SANs → Task 8 ✓
- §3.3 ALB target groups, attachments, rules → Task 9 ✓
- §3.4 Route53 records → Task 10 ✓
- §4.1 systemd template → Task 4 (file) + Task 6 (deployment via setup-host) ✓
- §4.2 instance enablement → Task 6 ✓
- §5.1 env files → Task 5 ✓
- §5.3 setup-host changes → Tasks 5, 6, 7 ✓
- §6.1 justfile → Task 2 ✓
- §6.2 deploy script → Task 3 ✓
- §6.3 (no Dockerfile.mcp) → covered by omission ✓
- §7 rollout order → Tasks 12, 13, 14, 15, 16 in that order ✓
- §8 risk 1 (health-check endpoint) → verified during plan-writing; the handler at `internal/mcpserver/resource_meta.go:17-31` is unauthenticated (registered before `authMiddleware`) and unconditionally returns a static JSON document with status 200. Task 9's health check path is safe.
- §8 risk 2 (bastion capacity) → not addressable in this plan; flagged for the operator before Task 15.
- §8 risk 3 (cert blast radius) → Task 12 Step 2 timeline expectations + Step 3 cert verification on existing hostnames implicit in the success path.
- §8 risk 4 (log group choice) → Task 7 uses `/slowmonster/mcp`; reversibility noted in spec.

**Placeholder scan:** No "TBD"/"TODO"/"implement later". Every Edit step has the exact code. Every command has expected output. The one place I used "adjust to what the test stub actually expects when this task runs" (Task 15 Step 4) is because `integration_test.go` is a stub at the time of writing and the executor will read the current state — this is a deliberate verification step, not a placeholder.

**Type/name consistency:** `slowmonster-mcp@.service`, `mcp-<env>.env`, `mcp-<env>` binary, `slowmonster-prod-mcp` / `slowmonster-stg-mcp` TG names, `prod_mcp` / `stg_mcp` TF resource names, ports 9090/9091 — all uniform across tasks. `MCP_AS_ISSUER` is `https://slowmonster.com` (prod) and `https://staging.slowmonster.com` (staging) in Task 5; the same values appear as the expected `authorization_servers` in Tasks 15 and 16 smoke tests.
