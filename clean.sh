#!/bin/bash
# Stops all services and removes volumes (all data will be lost)
# --profile "*" so the optional mocks and pgbouncer are stopped too
docker compose --profile "*" down -v

# Reset API keys back to placeholder
if [ -f ./loadtest/pom.xml ]; then
  sed -i.bak "s|<apiKey>[^<]*</apiKey>|<apiKey>PERFANA_API_KEY_PLACEHOLDER</apiKey>|g" ./loadtest/pom.xml && rm -f ./loadtest/pom.xml.bak
  echo "Reset API key in loadtest/pom.xml"
fi

for f in ./jmeter/perfana.yaml ./jmeter/perfana-k8s.yaml; do
  if [ -f "$f" ]; then
    sed -i.bak 's|apiKey:.*|apiKey: "PERFANA_API_KEY_PLACEHOLDER"|' "$f" && rm -f "${f}.bak"
    echo "Reset API key in $f"
  fi
done

# Reset organizationId back to placeholder (init-demo.sh rewrites it to the real org id)
for f in ./provisioning/profiles.yaml ./provisioning/profile_benchmarks.yaml ./provisioning/profile_grafana_dashboards.yaml ./provisioning/template_ds_compare_configs.yaml; do
  if [ -f "$f" ]; then
    sed -i.bak 's|^organizationId:.*|organizationId: PERFANA_ORG_ID_PLACEHOLDER|' "$f" && rm -f "${f}.bak"
    echo "Reset organizationId in $f"
  fi
done
