# Grafana alerts as Perfana events

Grafana raises alerts while a test runs and sends them to Perfana. The demo is built around the HTTP connection pool alert: Grafana raises it when a service's pool runs full. Perfana adds it as an event to the test that is running on that system and environment, so the moment the pool ran out shows on the test run, next to the response times it caused.

## How it fits together

| Piece | What it does |
|-------|--------------|
| `grafana/provisioning/alerting/rules.yaml` | Alert rule **High HTTP connection pool usage** in folder *Perfana demo alerts*, evaluated every 10 s. It fires when the 1-minute peak of an HTTP client's leased connections is over 90% of its pool for 30 s, per `system_under_test`, `test_environment`, `service` and `httpclient`. The query is the one behind the *HTTP connection pool in use* panel of the **HTTP connection pool** dashboard, and the alert links to that panel. |
| `grafana/provisioning/alerting/rules.yaml`, the other rules | One rule per fixed requirement in `provisioning/profile_benchmarks.yaml`, with the same metric, limit and dashboard panel. See [Alert rules](#alert-rules). |
| `grafana/provisioning/alerting/contactpoints.yaml` | Contact point **perfana**: a webhook to `http://perfana-api:3001/api/webhooks/alerts/alertmanager` with a Perfana API key as Bearer token. |
| `grafana/provisioning/alerting/policies.yaml` | Routes every alert to **perfana**, each alert on its own, without waiting. |
| `scripts/configure-grafana-alerting.sh` | Writes the API key into the contact point and reloads Grafana's alerting provisioning. `init-demo.sh` runs it with the key it creates. |

Perfana needs the `system_under_test` and `test_environment` labels on an alert to find the running test; the rule keeps them by grouping on them. An alert for a system with no running test is ignored. Resolved notifications are not sent, because Perfana only records firing alerts.

## Run it

After `./init-demo.sh`:

```sh
./deploy-and-test-jmeter.sh pool
```

This version of afterburner (`2.4.3-default-http-conn-pool`) gives its remote-call HTTP client a pool of 2 connections instead of 60, so the `/remote/call-many` requests in the webshop tests keep it full. Within about a minute and a half of the load starting (a 1-minute peak over 90%, held for 30 seconds), the run gets an event titled **High HTTP connection pool usage**, with the service, HTTP client and percentage in its description and tags. Run `./deploy-and-test-jmeter.sh baseline` to compare. Let the alert clear (about a minute after the load stops) before you run `pool` again, or Grafana does not send a new notification for the next run.

To make an alert abort the test as well, add an abort rule on the **Alerts** tab of the system's configuration, under **Abort test runs on alerts**. The [stress test](stresstest-demo.md) does this with the Docker container CPU alert.

## On an environment set up before this

Pass the Perfana API key once, for example the one `init-demo.sh` put in `jmeter/perfana.yaml`:

```sh
./scripts/configure-grafana-alerting.sh "$(sed -n 's/^ *apiKey: *"\(.*\)"/\1/p' jmeter/perfana.yaml | head -1)"
```

The reload also picks up the new alert rule, so Grafana does not need a restart.

The script writes the key into `contactpoints.yaml`, which is tracked by git, the same way `init-demo.sh` does for the JMeter and Gatling configs. Don't commit it.

## Alert rules

Each rule follows a requirement in `provisioning/profile_benchmarks.yaml`, the service level objectives the profiles add to a workload. "Held for" is how long the condition must last before the alert fires.

| Rule | Fires when | Held for | SLO it follows | Links to |
|---|---|---|---|---|
| Long major GC pause | a major GC pause is over 0.6 s | at once | Maximum Pause Durations end of major GC (max < 0.6 s) | JVM memory management G1GC, panel 178 |
| Long minor GC pause | a minor GC pause is over 0.1 s | 30 s | Maximum Pause Durations end of minor GC (max < 0.1 s) | JVM memory management G1GC, panel 151 |
| High HTTP connection pool usage | the 1-minute peak of leased connections is over 90% of the pool | 30 s | HTTP connection pool in use (max < 0.9) | HTTP connection pool, panel 106 |
| Requests waiting for a database connection | more than 10 requests wait for a Hikari connection | 30 s | Pending connections (max < 10) | Hikari Connection Pool, panel 19 |
| Kubernetes CPU throttling | over 50% of a container's CPU periods are throttled | 1 min | CPU Throttling % (max < 0.5) | Kubernetes Namespace Resources, panel 22 |
| Kubernetes pods CPU over 70% of limit | the pods' average CPU use is over 70% of their limit | 2 min | Average pods CPU usage % of limit (avg < 70) | Kubernetes Pod Metrics, panel 99 |
| Docker container CPU over 70% | a container's CPU, averaged over a minute, is over 70% | 2 min | Docker CPU (avg < 70) | Docker container metrics, panel 1 |
| Gatling 99th percentile response time over 1 s | a request's 99th percentile, averaged over a minute, is over 1000 ms | 1 min | Gatling Response times 99th percentile (avg < 1000 ms) | Gatling, panel 31 |

Some SLOs have no rule:

- **Benchmark-only SLOs**, such as Gatling's 50th percentile, compare a run with its baseline. An alert has no baseline to compare with.
- **The k6 and NeoLoad SLOs**: the demo creates no k6 or NeoLoad database, so those rules would never have data.
- **The JMeter workloads** have no response-time SLO in the profiles.

Two parts of an SLO don't carry over to alerts. An alert also fires during ramp-up, and it fires for every workload, not only the ones matching `addForWorkloadsMatchingRegex`.

Kubernetes metrics name a namespace, not a system. The two Kubernetes rules copy `namespace` into `test_environment` and set `system_under_test: PerfanaWebshop` on the rule, because in this demo the pods of `k8s-pod-mock` belong to PerfanaWebshop in namespace `acc`. With the mock's normal values they stay quiet.

Gatling writes its InfluxDB tags as `systemUnderTest` and `testEnvironment`. Perfana accepts those as well as `system_under_test` and `test_environment`.
