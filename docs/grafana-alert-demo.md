# Grafana alert demo: HTTP connection pool alert as a Perfana event

Grafana raises an alert when a service's HTTP connection pool runs full, and sends it to Perfana. Perfana adds it as an event to the test that is running on that system and environment, so the moment the pool ran out shows on the test run, next to the response times it caused.

## How it fits together

| Piece | What it does |
|-------|--------------|
| `grafana/provisioning/alerting/rules.yaml` | Alert rule **High HTTP connection pool usage** in folder *Perfana demo alerts*, evaluated every 10 s. It fires when the 1-minute peak of an HTTP client's leased connections is over 80% of its pool for 30 s, per `system_under_test`, `test_environment`, `service` and `httpclient`. The query is the one behind the *HTTP connection pool in use* panel of the **HTTP connection pool** dashboard, and the alert links to that panel. |
| `grafana/provisioning/alerting/contactpoints.yaml` | Contact point **perfana**: a webhook to `http://perfana-api:3001/api/webhooks/alerts/alertmanager` with a Perfana API key as Bearer token. |
| `grafana/provisioning/alerting/policies.yaml` | Routes every alert to **perfana**, each alert on its own, without waiting. |
| `scripts/configure-grafana-alerting.sh` | Writes the API key into the contact point and reloads Grafana's alerting provisioning. `init-demo.sh` runs it with the key it creates. |

Perfana needs the `system_under_test` and `test_environment` labels on an alert to find the running test; the rule keeps them by grouping on them. An alert for a system with no running test is ignored. Resolved notifications are not sent, because Perfana only records firing alerts.

## Run it

After `./init-demo.sh`:

```sh
./deploy-and-test-jmeter.sh pool
```

This version of afterburner (`2.4.3-default-http-conn-pool`) gives its remote-call HTTP client a pool of 2 connections instead of 60, so the `/remote/call-many` requests in the webshop tests keep it full. Within about a minute and a half of the load starting (a 1-minute peak over 80%, held for 30 seconds), the run gets an event titled **High HTTP connection pool usage**, with the service, HTTP client and percentage in its description and tags. Run `./deploy-and-test-jmeter.sh baseline` to compare. Let the alert clear (about a minute after the load stops) before you run `pool` again, or Grafana does not send a new notification for the next run.

To make an alert abort the test as well, add an alert tag filter of type *abort* for source `alertmanager` in Perfana, for example on tag `alertname`.

## On an environment set up before this

Pass the Perfana API key once, for example the one `init-demo.sh` put in `jmeter/perfana.yaml`:

```sh
./scripts/configure-grafana-alerting.sh "$(sed -n 's/^ *apiKey: *"\(.*\)"/\1/p' jmeter/perfana.yaml | head -1)"
```

The reload also picks up the new alert rule, so Grafana does not need a restart.

The script writes the key into `contactpoints.yaml`, which is tracked by git, the same way `init-demo.sh` does for the JMeter and Gatling configs. Don't commit it.
