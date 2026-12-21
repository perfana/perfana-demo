#!/usr/bin/env bash
#
# Point Grafana's "perfana" contact point at Perfana with an API key, then reload
# Grafana's alerting provisioning so the change applies without a restart.
#
# init-demo.sh calls this with the key it creates. On an environment that was set up
# before this script existed, run it by hand with a Perfana API key, for example the
# one in jmeter/perfana.yaml:
#
#   ./scripts/configure-grafana-alerting.sh "$(sed -n 's/^ *apiKey: *"\(.*\)"/\1/p' jmeter/perfana.yaml | head -1)"
#
set -euo pipefail

api_key="${1:-}"
if [ -z "$api_key" ]; then
  echo "Usage: $0 <perfana-api-key>" >&2
  exit 1
fi

cd "$(dirname "$0")/.."
contact_points=grafana/provisioning/alerting/contactpoints.yaml
grafana_url="${GRAFANA_URL:-http://localhost:3000}"
grafana_auth="${GRAFANA_AUTH:-perfana:perfana}"

sed -i.bak "s|^\( *\)authorization_credentials:.*|\1authorization_credentials: \"$api_key\"|" "$contact_points"
rm -f "$contact_points.bak"
echo "       API key injected into $contact_points"

if curl -sf -X POST "$grafana_url/api/admin/provisioning/alerting/reload" -u "$grafana_auth" > /dev/null; then
  echo "       Grafana alerting reloaded: alerts now notify Perfana"
else
  echo "       WARNING: Could not reload Grafana alerting provisioning; restart Grafana to apply it"
fi
