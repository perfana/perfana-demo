#!/bin/sh
# Switch the WireMock stubs that afterburner-be calls between normal and slow.
#
# Used by the backend-delay demo (jmeter/perfana-backend-delay.yaml): perfana-cli
# runs "normal" before the test, "slow" halfway through from its scheduleScript,
# and "normal" again after the test or on abort.
#
# Call chain: JMeter -> afterburner-fe /remote/call -> afterburner-be /remote/call
#             -> WireMock (afterburner-be's afterburner.remote.call.base_url).
#
# Usage: wiremock-backend.sh normal|slow
#
# Stubs have fixed ids, so each call replaces the previous version of a stub
# instead of piling up duplicates. Delays are lognormal, so response times look
# like a real service rather than a flat line.

set -eu

MODE="${1:-}"
WIREMOCK_URL="${WIREMOCK_URL:-http://wiremock:8080}"

# Stub ids (fixed, so the stubs can be replaced in place).
ID_STOCK="7a1c0f4e-5b1d-4c38-9a51-0d6f3b2e1a01"
ID_PRICING="7a1c0f4e-5b1d-4c38-9a51-0d6f3b2e1a02"
ID_CARRIER="7a1c0f4e-5b1d-4c38-9a51-0d6f3b2e1a03"

# Median delays in milliseconds per mode. The carrier API is deliberately left
# unchanged in "slow", so the demo shows one backend that did not degrade.
case "$MODE" in
  normal)
    STOCK_MS=60
    PRICING_MS=90
    CARRIER_MS=70
    ;;
  slow)
    STOCK_MS=450
    PRICING_MS=700
    CARRIER_MS=70
    ;;
  *)
    echo "Usage: $0 normal|slow" >&2
    exit 1
    ;;
esac

# upsert_stub <id> <name> <url-path> <median-ms> <body>
upsert_stub() {
  id="$1"; name="$2"; path="$3"; median="$4"; body="$5"

  # Remove the previous version; a 404 just means it was not there yet.
  curl -s -o /dev/null -X DELETE "$WIREMOCK_URL/__admin/mappings/$id" || true

  curl -sf -o /dev/null -X POST "$WIREMOCK_URL/__admin/mappings" \
    -H 'Content-Type: application/json' \
    -d "{
      \"id\": \"$id\",
      \"name\": \"$name\",
      \"request\": { \"method\": \"GET\", \"urlPath\": \"$path\" },
      \"response\": {
        \"status\": 200,
        \"headers\": { \"Content-Type\": \"application/json\" },
        \"jsonBody\": $body,
        \"delayDistribution\": { \"type\": \"lognormal\", \"median\": $median, \"sigma\": 0.25 }
      }
    }"
  echo "  $name ($path): median ${median} ms"
}

echo "Setting WireMock backend stubs to '$MODE' at $WIREMOCK_URL"
upsert_stub "$ID_STOCK"   "supplier-stock"   "/supplier/stock"   "$STOCK_MS" \
  '{"supplier":"acme-wholesale","sku":"WS-1001","inStock":true,"quantity":42}'
upsert_stub "$ID_PRICING" "supplier-pricing" "/supplier/pricing" "$PRICING_MS" \
  '{"supplier":"acme-wholesale","sku":"WS-1001","currency":"EUR","price":19.95}'
upsert_stub "$ID_CARRIER" "carrier-rates"    "/carrier/rates"    "$CARRIER_MS" \
  '{"carrier":"parcel-express","service":"next-day","currency":"EUR","rate":6.50}'
