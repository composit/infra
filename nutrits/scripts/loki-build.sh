#!/usr/bin/env bash

@echo "Building Loki forwarder Lambda..."
cd tf && GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -tags lambda.norpc -o bootstrap loki_forwarder.go
cd tf && zip -j loki_forwarder.zip bootstrap && rm bootstrap
@echo "  -> tf/loki_forwarder.zip"
