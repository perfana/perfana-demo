#!/usr/bin/env bash
#
# Make Perfana abort a running stresstest when Grafana's "Docker container CPU over 70%"
# alert fires for afterburner-fe. Creates the same rule as "Abort test runs on alerts" on
# the Alerts tab of PerfanaWebshop. An abort rule for the stresstest that is already there
# is left as it is, also when you replaced this one with your own.
#
# deploy-and-test-jmeter.sh runs this before a stresstest. By hand:
#
#   ./scripts/configure-cpu-abort.sh <perfana-api-key>
#
set -euo pipefail

api_key="${1:-}"
if [ -z "$api_key" ]; then
  echo "Usage: $0 <perfana-api-key>" >&2
  exit 1
fi

api="${PERFANA_API_URL:-http://localhost:3001}/api"
system=PerfanaWebshop
# An abort rule matches one tag. container_name rather than alertname, because the alert
# also fires for the other containers: a busy database should not end the test.
container="${COMPOSE_PROJECT_NAME:-perfana-demo}-afterburner-fe-1"

call() { curl -sS --fail-with-body -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' "$@"; }

if ! sut_id=$(call "$api/systems-under-test" | jq -er --arg name "$system" 'first(.[] | select(.name == $name) | .id)'); then
  echo "Could not find $system in Perfana: is Perfana running, and is the API key valid?" >&2
  exit 1
fi

rule=$(jq -n --arg sut "$sut_id" --arg container "$container" '{
  filterType: "abort", alertSource: "alertmanager",
  tagKey: "container_name", tagValue: $container,
  systemUnderTestId: $sut, testEnvironment: "acc", workload: "stresstest"
}')

existing=$(call "$api/alert-tag-filters" | jq -r --argjson rule "$rule" '
  ($rule | del(.tagKey, .tagValue)) as $scope
  | first(.[] | select(contains($scope)) | "\(.tagKey) = \(.tagValue)") // empty')

if [ -n "$existing" ]; then
  echo "Abort rule already set: stresstest stops on an alert with $existing"
else
  call -X POST "$api/alert-tag-filters" -d "$rule" > /dev/null
  echo "Abort rule created: stresstest stops on the CPU alert of $container"
fi
