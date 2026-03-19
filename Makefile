.PHONY: help dev dev-up dev-down dev-restart dev-logs dev-status dev-clean dev-rebuild \
        loki-build loki-publish fmt deploy tf-plan tf-apply check-tools psql

# Default target
help:
	@echo "Nutrits Deploy"
	@echo ""
	@echo "Local Development:"
	@echo "  dev            - Start all local services (db, api, mock-ai)"
	@echo "  dev-down       - Stop all local services"
	@echo "  dev-restart    - Restart all local services"
	@echo "  dev-logs       - View logs from all services"
	@echo "  dev-status     - Check service health"
	@echo "  dev-clean      - Stop services and remove volumes (deletes data!)"
	@echo "  dev-rebuild    - Rebuild all containers"
	@echo "  psql           - Connect to PostgreSQL database"
	@echo ""
	@echo "Build:"
	@echo "  loki-build     - Build Loki forwarder Lambda"
	@echo "  loki-publish   - Build and publish Loki forwarder to S3"
	@echo "  fmt            - Format Go code"
	@echo ""
	@echo "Deploy:"
	@echo "  deploy         - Deploy to AWS"
	@echo "  tf-plan        - Preview Terraform changes"
	@echo "  tf-apply       - Apply Terraform changes"
	@echo ""
	@echo "Setup:"
	@echo "  check-tools    - Verify required tools are installed"

# =============================================================================
# Local Development
# =============================================================================

dev: dev-up ## Start local development environment
	@echo ""
	@echo "Local dev environment ready!"
	@echo "  API:      http://localhost:8080"
	@echo "  Database: localhost:5432"
	@echo ""
	@echo "Test user: test@example.com / password123"
	@echo ""
	@echo "Run 'make ui-dev' in another terminal to start the frontend"

dev-up:
	@echo "Starting services..."
	docker compose up -d
	@echo "Waiting for services to be healthy..."
	@sleep 3
	@docker compose ps

dev-down:
	@echo "Stopping services..."
	docker compose down

dev-restart:
	@echo "Restarting services..."
	docker compose restart

dev-logs:
	docker compose logs -f

dev-logs-api:
	docker compose logs -f api-server

dev-status:
	docker compose ps
	@echo ""
	@echo "Health checks:"
	@curl -sf http://localhost:8080/health > /dev/null && echo "  API:     healthy" || echo "  API:     unhealthy"
	@curl -sf http://localhost:8081/health > /dev/null && echo "  Mock AI: healthy" || echo "  Mock AI: unhealthy"

dev-clean:
	@echo "WARNING: This will delete all database data!"
	@read -p "Are you sure? [y/N] " -n 1 -r; \
	echo; \
	if [[ $$REPLY =~ ^[Yy]$$ ]]; then \
		docker compose down -v; \
		echo "Services stopped and volumes removed"; \
	else \
		echo "Cancelled"; \
	fi

dev-rebuild:
	@echo "Rebuilding containers..."
	docker compose build
	@echo "Rebuild complete. Run 'make dev' to start services"

dev-rebuild-api:
	@echo "Rebuilding API server..."
	docker compose build api-server
	docker compose restart api-server

psql:
	docker compose exec postgres psql -U nutrits_user -d nutrits

# =============================================================================
# Build (Loki forwarder only — server/UI artifacts come from source repo)
# =============================================================================

loki-build:
	@echo "Building Loki forwarder Lambda..."
	cd tf && GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -tags lambda.norpc -o bootstrap loki_forwarder.go
	cd tf && zip -j loki_forwarder.zip bootstrap && rm bootstrap
	@echo "  -> tf/loki_forwarder.zip"

loki-publish: loki-build
	@echo "Publishing Loki forwarder to S3..."
	$(eval VERSION := $(or $(LOKI_VERSION),latest))
	aws s3 cp tf/loki_forwarder.zip s3://nutrits-artifacts/loki-forwarder/$(VERSION)/loki_forwarder.zip
	@echo "Published loki-forwarder version: $(VERSION)"

fmt:
	@echo "Formatting Go code..."
	cd server && gofumpt -l -w .

# =============================================================================
# Deploy
# =============================================================================

deploy:
	@echo "Deploying to AWS..."
	@echo "Run: ./scripts/deploy.sh [shared|prod|staging]"
	@echo "Example: ./scripts/deploy.sh staging"

tf-plan:
	@echo "Planning Terraform changes..."
	cd tf && terraform plan

tf-apply:
	@echo "Applying Terraform changes..."
	cd tf && terraform apply

# =============================================================================
# Setup
# =============================================================================

check-tools:
	@echo "Checking for required tools..."
	@command -v go >/dev/null 2>&1 || { echo "go is not installed"; exit 1; }
	@command -v terraform >/dev/null 2>&1 || { echo "terraform is not installed"; exit 1; }
	@command -v aws-vault >/dev/null 2>&1 || { echo "aws-vault is not installed"; exit 1; }
	@echo "All required tools are installed"

clean:
	@echo "Cleaning build artifacts..."
	rm -f tf/bootstrap tf/loki_forwarder.zip
	@echo "Build artifacts cleaned"
