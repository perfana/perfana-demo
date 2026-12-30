#!/bin/bash
# ================================================================================================
# Perfana Quick Start Script
# ================================================================================================
# Starts all services (infrastructure + Perfana) for an already-initialized environment.
# For first-time setup, use init-demo.sh instead.
#
# Prerequisites:
#   - Docker and Docker Compose installed
#   - Environment previously initialized with init-demo.sh
# ================================================================================================

set -o pipefail
set -o nounset

COMPOSE_FILE="docker-compose.yml"
ENABLE_DYNATRACE_MOCK=false
ENABLE_SPLUNK_MOCK=false
ENABLE_CONFLUENCE_MOCK=false
ENABLE_LANGFUSE=false

# Parse flags
for arg in "$@"; do
  case $arg in
    --dynatrace-mock) ENABLE_DYNATRACE_MOCK=true ;;
    --splunk-mock) ENABLE_SPLUNK_MOCK=true ;;
    --confluence-mock) ENABLE_CONFLUENCE_MOCK=true ;;
    --langfuse) ENABLE_LANGFUSE=true ;;
  esac
done

# Set environment variables with defaults
export SUT_VERSION=${SUT_VERSION:-2.4.3-good-baseline}
export POSTGRES_PASSWORD=${POSTGRES_PASSWORD:-perfana}
export KEYCLOAK_ADMIN=${KEYCLOAK_ADMIN:-admin}
export KEYCLOAK_ADMIN_PASSWORD=${KEYCLOAK_ADMIN_PASSWORD:-admin}
# perfana-api sends Ask Perfana traces only when there is a Langfuse to receive them
if [ "$ENABLE_LANGFUSE" = "true" ]; then export AGENT_TRACING_ENABLED=true; fi

echo "Starting Perfana Services..."
echo ""

# Start core infrastructure first
echo "[1/7] Starting core databases..."
docker compose -f "$COMPOSE_FILE" up -d postgres redis mariadb influxdb

# Run database migrations (waits for postgres healthy, then exits)
echo "[2/7] Running database migrations..."
docker compose -f "$COMPOSE_FILE" up perfana-migration
# `compose up` exits 0 even when the one-shot container fails, so read the
# container's own exit code — otherwise a failed migration goes unnoticed and
# every later step runs against a half-created schema.
MIGRATION_EXIT=$(docker inspect -f '{{.State.ExitCode}}' perfana-migration 2>/dev/null || echo 1)
if [ $MIGRATION_EXIT -ne 0 ]; then
  echo "WARNING: Database migration failed (exit code $MIGRATION_EXIT). Check logs:"
  echo "  docker compose -f $COMPOSE_FILE logs perfana-migration"
fi

# Database self-monitoring for the PostgreSQL health dashboard (idempotent)
./scripts/setup-db-monitoring.sh || echo "WARNING: database monitoring setup failed; re-run ./scripts/setup-db-monitoring.sh"

# Start authentication
echo "[3/7] Starting authentication..."
docker compose -f "$COMPOSE_FILE" up -d keycloak-theme-provider
docker compose -f "$COMPOSE_FILE" up -d keycloak

# Wait for Keycloak to be healthy, then ensure test user password is set
echo "       Waiting for Keycloak..."
for i in $(seq 1 30); do
  kc_status=$(docker compose -f "$COMPOSE_FILE" ps keycloak --format "{{.Status}}" 2>/dev/null)
  if echo "$kc_status" | grep -q "healthy"; then
    break
  fi
  sleep 2
done
docker exec perfana-keycloak /opt/keycloak/bin/kcadm.sh config credentials \
  --server http://localhost:8080 --realm master --user "${KEYCLOAK_ADMIN}" --password "${KEYCLOAK_ADMIN_PASSWORD}" 2>/dev/null
docker exec perfana-keycloak /opt/keycloak/bin/kcadm.sh set-password \
  -r perfana-prod --username "admin@perfana.io" --new-password "Perfana1!" 2>/dev/null \
  && echo "       Test user ready: admin@perfana.io / Perfana1!" \
  || echo "       WARNING: Could not set test user password"

# Start Perfana services
echo "[4/7] Starting Perfana services..."
docker compose -f "$COMPOSE_FILE" up -d perfana-api perfana-web perfana-worker perfana-grafana-sync perfana-report

# Start observability stack
echo "[5/7] Starting observability stack..."
docker compose -f "$COMPOSE_FILE" up -d grafana prometheus alertmanager tempo pyroscope loki telegraf

# Start demo applications
echo "[6/7] Starting demo applications..."
docker compose -f "$COMPOSE_FILE" up -d afterburner-fe afterburner-be wiremock k8s-pod-mock redis-monitor
if [ "$ENABLE_SPLUNK_MOCK" = "true" ]; then
  echo "       Starting Splunk mock..."
  docker compose -f "$COMPOSE_FILE" --profile splunk-mock up -d splunk-mock
fi
if [ "$ENABLE_CONFLUENCE_MOCK" = "true" ]; then
  echo "       Starting Confluence mock..."
  docker compose -f "$COMPOSE_FILE" --profile confluence-mock up -d confluence-mock
fi
if [ "$ENABLE_LANGFUSE" = "true" ]; then
  echo "       Starting Langfuse..."
  docker compose -f "$COMPOSE_FILE" --profile langfuse up -d langfuse-web langfuse-worker
fi
if [ "$ENABLE_DYNATRACE_MOCK" = "true" ]; then
  echo "       Starting Dynatrace mock..."
  docker compose -f "$COMPOSE_FILE" --profile dynatrace-mock up -d dynatrace-mock dynatrace-managed-mock
fi

# Start load testing
echo "[7/7] Starting load testing..."
docker compose -f "$COMPOSE_FILE" up -d loadtest jmetertest

echo ""
echo "All services started!"
echo ""
echo "Core Services:"
echo "  PostgreSQL:            localhost:5432"
echo "  PgBouncer:             localhost:6432  (optional, disabled by default - see README)"
echo "  Valkey:                localhost:6379"
echo "  Keycloak:              http://localhost:8080  (admin/admin)"
echo "  Perfana Web:           http://localhost:4000"
echo "  Perfana API:           http://localhost:3001"
echo "  Grafana:               http://localhost:3000  (perfana/perfana)"
echo ""
echo "Observability:"
echo "  Prometheus:            http://localhost:9090"
echo "  Alertmanager:          http://localhost:9093"
echo "  Tempo (Tracing):       http://localhost:3200"
echo "  Pyroscope (Profiling): http://localhost:4040"
echo "  Loki (Logs):           http://localhost:3100"
echo ""
echo "Demo Applications:"
echo "  Afterburner Frontend:  http://localhost:8090"
echo "  MariaDB:               localhost:3306"
echo "  InfluxDB:              http://localhost:8086"
echo "  Wiremock:              http://localhost:8060"
if [ "$ENABLE_LANGFUSE" = "true" ]; then
echo "  Langfuse:              http://localhost:3005  (admin@perfana.io/Perfana1!)"
fi
if [ "$ENABLE_DYNATRACE_MOCK" = "true" ]; then
echo "  Dynatrace Mock:        http://localhost:8061"
echo "  Dynatrace Managed:     http://localhost:8062"
fi
echo ""
echo "Commands:"
echo "  docker compose -f $COMPOSE_FILE ps      # Check status"
echo "  docker compose -f $COMPOSE_FILE logs -f  # View logs"
echo ""
