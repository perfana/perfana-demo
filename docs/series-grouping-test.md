# Test setup: series grouping (perfana PR #701)

Series grouping makes Kubernetes pod series comparable across deployments.
Kubernetes names a series after the pod — `afterburner-fe-7d9f8c6b5-x2k4p` — and
pod names change on every deployment, so two runs of one build share no series
name. ADAPT then reads every pod as `incomparable`, the Compare card has no
baseline, and a CPU or memory regression on those panels is never reported. A
grouping rule treats series that differ only by a generated segment as one.

PR #701 lists a browser click-through on the full local stack as not yet done.
This is the setup for it.

## What was added

| | |
|---|---|
| `monitoring/k8s-pod-exporter.py` | Prometheus exporter faking cAdvisor / kube-state-metrics pod series. Pod names are generated **at start**, so a restart stands in for a redeployment. |
| `k8s-pod-mock` service | Runs the exporter on `:9099`. Nothing else in the stack talks to it. |
| `prometheus` scrape job | `k8s-pod-mock`, 10 s interval. |
| `jmeter/perfana-k8s.yaml` | Its own workload, `k8sGrouping`, carrying the `kubernetes` tag. |

The dashboard already existed: `grafana/dashboards/template-k8s-pod-metrics.json`
(`kubernetes-pod-metrics-mimir`), legends on `{{pod}}`, mapped to the
`kubernetes` profile in `provisioning/profile_grafana_dashboards.yaml`. The demo
configs do not carry the `kubernetes` tag, which is why that dashboard normally
collects nothing — `perfana-k8s.yaml` adds it.

Why a separate workload: grouping rules are per-workload, and these runs are
meant to be compared with each other rather than with the webshop baselines.
Mixing traffic kinds into one workload is what made an earlier broker run report
`Transaction response time 699.2 ms vs 141.6 ms (+393.6%)` on "all aggregated" —
a regression caused purely by adding a second kind of load.

## Prepare

```bash
docker compose up -d k8s-pod-mock
docker compose restart prometheus        # picks up the new scrape job
```

Check the series are there, and note the pod names:

```bash
docker logs perfana-k8s-pod-mock | tail -8
docker compose exec prometheus wget -qO- \
  'http://localhost:9090/api/v1/query?query=count%20by%20(pod)%20(container_cpu_usage_seconds_total)'
```

Expect three pods per deployment, sharing one ReplicaSet hash:

```
afterburner-fe-4mlg248bp-mlt7r
afterburner-fe-4mlg248bp-xgwf9
afterburner-fe-4mlg248bp-76dkw
afterburner-be-pk5t57mk8-5s94m
...
```

All six must match the k8s preset
`-[bcdfghjklmnpqrstvwxz2456789]{6,10}-[bcdfghjklmnpqrstvwxz2456789]{5}` —
Kubernetes draws the ReplicaSet hash **and** the pod suffix from that same
27-character alphabet (no vowels, no 0/1). An earlier version of the exporter
drew the suffix from `a-z0-9`, which looks right and is not: only
`(27/36)^5 = 23.7%` of such suffixes fall inside the real alphabet, so Perfana
correctly declined three pods in four and the harness understated the feature.
If you see pods containing a vowel, you are on that version.

## Reproduce the problem

**1. First run.** Any script will do — the load only needs to exist so there is
a run window to collect the pod dashboard over.

```bash
docker compose up -d --build jmetertest
docker compose exec -e JMETER_TEST="webshop-browse-search.jmx" \
  jmetertest perfana-cli run start --config /tests/perfana-k8s.yaml --version 1.0.0
```

**2. Redeploy.** New ReplicaSet hash, new pod suffixes:

```bash
docker compose restart k8s-pod-mock
docker logs perfana-k8s-pod-mock | tail -8      # confirm the names changed
```

**3. Second run**, same command as step 1.

**4. Look at the second run in Perfana.** On the Kubernetes Pod Metrics panels,
every pod series should be `incomparable` — no baseline, no comparison. That is
the bug the PR fixes.

```sql
-- the two runs share no series name
SELECT test_run_id, count(DISTINCT metric_name) AS series
FROM ds_metrics d
JOIN application_dashboards a ON a.id = d.application_dashboard_id
WHERE a.dashboard_uid = 'kubernetes-pod-metrics-mimir'
  AND test_run_id LIKE '%k8sGrouping%'
GROUP BY 1 ORDER BY 1;
```

## Exercise the feature

**5. Suggestions.** The anomaly card on the second run should offer a
*Group series…* banner. The API behind it:

```bash
curl -s -H "Authorization: Bearer $API_KEY" \
  "http://localhost:3001/api/test-runs/<testRunId>/series-grouping-suggestions" | jq
```

**6. Create the rule** from the banner, or directly. The detected preset should
preselect Kubernetes Deployment/ReplicaSet — the exporter emits exactly that
shape. Check the live preview collapses the three `afterburner-fe-<hash>-<suffix>`
series into one.

**7. Apply and recalculate.** Then confirm:

- the panel draws one line per deployment instead of three per pod;
- the series picker shows a `3 pods` badge, and *show pods* expands it;
- ADAPT compares the grouped series across the two runs instead of reporting
  `incomparable`;
- a report and a deep link holding a group name still draw a line.

```sql
-- group membership written by the worker's second INSERT
SELECT group_name, count(*) AS members
FROM ds_metric_series_groups
WHERE test_run_id = '<testRunId>'
GROUP BY 1 ORDER BY 1;
```

**8. Rule plumbing.** Copy the rule to another workload, export and re-import
the SUT, and delete a test run — the PR covers all three, and all three are
cheap to check here.

## Gotcha: `/series-grouping-rules` needs `systemId`

Not a bug — a required query parameter, with an error message that does not name
it. The parameter is **`systemId`**, not the `systemUnderTestId` spelling most of
the rest of the API uses:

```bash
SUTID=$(docker compose exec -T postgres psql -U perfana -d perfana -At \
  -c "SELECT id FROM systems_under_test WHERE name='PerfanaWebshop';")

curl -s -H "Authorization: Bearer $API_KEY" \
  "http://localhost:3001/api/series-grouping-rules?systemId=$SUTID"
# -> 200 []
```

Leave it out and every call returns the same 400 regardless of what else you
send, because `@Query('systemId', ParseUUIDPipe)` runs `isUUID(undefined)` and
Nest's stock message is literally "The value passed as UUID is not a string":

```
{"statusCode":400,"message":"The value passed as UUID is not a string"}
WARN [RlsTransactionInterceptor] request rolled back inside RLS transaction: ...
```

The RLS rollback line in the log is a consequence, not the cause. The message is
being changed on the PR branch to name the parameter.

API keys reach the rules CRUD normally; the routes are not UI-session-only.

## Knobs

```yaml
# docker-compose.yml, k8s-pod-mock
NAMESPACE: acc                               # must match $test_environment
REPLICAS: "3"                                # pods per deployment
DEPLOYMENTS: afterburner-fe,afterburner-be   # more deployments = more groups
```

More replicas makes misaligned-group warnings easier to trigger: restart with
`REPLICAS=5`, run again, and one run has three members per group while the other
has five. This only works with the corrected suffix alphabet: at 23.7% you would
often get a one-member group, and a one-member group cannot be misaligned.

> On images at or before `sha-cc3a4d5` this scenario cannot be read: the dialog
> reported **every** existing group as misaligned, because `sg:alignment` applies
> no threshold in SQL and each row renders as a "members report at different
> timestamps" warning — a healthy 3-pod group was accused while printing
> "3.0 per timestamp" in the same sentence. Fixed on the PR branch after this
> setup was built; use a build that has the fix before trusting the warning.

## What this setup does not cover

- Real cAdvisor label sets. The exporter emits only the metrics and labels
  `template-k8s-pod-metrics.json` queries; a panel added later may need more.
- Values are a bounded random walk, so a *measured* regression cannot be staged
  this way. To force one, raise the CPU band in `tick()` and restart between
  runs.
- The grouped-statement performance claim in the PR (8.5 s → 3.0 s, and the
  ~20 M-row re-measurement) needs production-sized data. Six pods over 90
  seconds will not show it.
