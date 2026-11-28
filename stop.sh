#!/bin/bash
# Stops all services (preserves volumes/data)
# --profile "*" so the optional mocks and pgbouncer are stopped too
docker compose --profile "*" down
