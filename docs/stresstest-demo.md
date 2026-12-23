# Stress test that Perfana aborts on the CPU alert

Traffic keeps growing until afterburner-fe runs out of CPU. Grafana's **Docker container CPU over 70%** alert fires, Perfana records it as an event on the run and aborts the run, and perfana-cli stops JMeter.

## How it fits together

| Piece | What it does |
|-------|--------------|
| `jmeter/perfana-stresstest.yaml` | perfana-cli config. Workload `stresstest`, so these runs are not compared with the webshop `loadTest` baselines. A keep-alive every 10 s, which is how perfana-cli learns that the run was aborted. |
| `jmeter/src/test/jmeter/stresstest.jmx` | Scenario `StressTest`. Its three requests only cost afterburner-fe CPU. The webshop test plans also query the database, and MariaDB runs out of CPU first there. |
| `deploy-and-test-jmeter.sh stresstest` | Runs that test plan, growing from 1 to 300 users in 14 minutes. |
| `grafana/provisioning/alerting/rules.yaml` | The alert: a container's CPU, averaged over a minute, is over 70% for 2 minutes. See [grafana-alert-demo.md](grafana-alert-demo.md). |
| `scripts/configure-cpu-abort.sh` | Creates the abort rule in Perfana, unless the stresstest already has one. The `stresstest` option runs it before every test. |

Docker counts 100% CPU per core, and afterburner-fe may use 2 cores, so its CPU goes up to 200%. The alert waits for 2 minutes over 70%, and the load keeps growing meanwhile.

## Run it

After `./init-demo.sh`:

```sh
./deploy-and-test-jmeter.sh stresstest
```

On an environment set up before this, first update the containers and give Grafana the API key:

```sh
export SUT_VERSION=2.4.3-good-baseline
docker compose up -d
./scripts/configure-grafana-alerting.sh "$(sed -n 's/^ *apiKey: *"\(.*\)"/\1/p' jmeter/perfana.yaml | head -1)"
```

The run should end early, with `test run aborted from UI` in the output: perfana-cli uses that text for every abort that comes from Perfana. Wait about 5 minutes before you run it again, so that the alert has cleared first. If your machine is fast enough to finish the 15 minutes without an alert, add users: `STRESS_THREADS=600 ./deploy-and-test-jmeter.sh stresstest`.

## The abort rule

It is on the **Alerts** tab of PerfanaWebshop's configuration, under **Abort test runs on alerts**:

| Field | Value |
|---|---|
| Alert source | `alertmanager` (Grafana's alerts arrive in that format) |
| Tag key | `container_name` |
| Tag value | `perfana-demo-afterburner-fe-1` |
| Environment | `acc` |
| Workload | `stresstest` |

A rule matches one tag. `alertname` would also work, but the alert fires for every container, so a busy database could then end the test. The other workloads have no abort rule: for them the alert is only an event.
