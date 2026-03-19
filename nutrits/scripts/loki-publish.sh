#!/usr/bin/env bash

@echo "Publishing Loki forwarder to S3..."
$(eval VERSION := $(or $(LOKI_VERSION),latest))
aws-vault exec admin -- aws s3 cp tf/loki_forwarder.zip s3://nutrits-artifacts/loki-forwarder/$(VERSION)/loki_forwarder.zip
@echo "Published loki-forwarder version: $(VERSION)"
