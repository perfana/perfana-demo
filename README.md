# Perfana Demo

## Overview

The Perfana demo environment lets you explore all Perfana features using Docker Compose. It provides a realistic performance testing environment including load testing, metrics, distributed tracing, continuous profiling, and automated regression detection.

## Prerequisites

* [Docker](https://docs.docker.com/get-started/) with Docker Compose
* Minimum **8 GB RAM** allocated to Docker (16 GB recommended)
* `jq` installed (for the init script)

## Getting Started

Clone the repository:

```sh
git clone https://github.com/perfana/perfana-demo.git
cd perfana-demo
```

Run the initialization script (first time only):

```sh
./init-demo.sh
```

This starts all services, runs database migrations, sets up database monitoring, configures integrations (Grafana, Tempo, Pyroscope, Loki), creates API keys, and runs an initial set of load tests: three baselines followed by a run with a CPU issue, which ADAPT flags as a regression. The script therefore ends with `JMeter test failed!` — that is the expected outcome. See [Detecting Regressions](#detecting-regressions) below.

Log in at <http://localhost:4000> as `admin@perfana.io` / `Test@1234` and select the **Demo** organization.

### Optional integration mocks

Three integrations need an external system. The demo ships a mock for each, off by default and switched on with a flag:

| Flag | Starts (compose profile) | Registered in Perfana |
|:-----|:-------------------------|:----------------------|
| `--dynatrace-mock` | `dynatrace-mock` (SaaS, port 8061), `dynatrace-managed-mock` (Managed, port 8062) | Dynatrace instance (the SaaS stub) + HOST and SERVICE entity mappings for afterburner-fe/-be |
| `--splunk-mock` | `splunk-mock` (port 8089) | Splunk connection, mapping of index `app` / hosts `afterburner-*` to PerfanaWebshop, starter panels for acc/loadTest |
| `--confluence-mock` | `confluence-mock` (port 8091) | Confluence publish target (Data Center, space `PERF`) |

The flags combine, and the same flags work on `start.sh` and `start-infra.sh` to start the mocks again later (those scripts only start them; registration happens once, in `init-demo.sh`):

```sh
./init-demo.sh --dynatrace-mock --splunk-mock --confluence-mock
./start.sh     --dynatrace-mock --splunk-mock --confluence-mock
```

To start one by hand: `docker compose --profile splunk-mock up -d splunk-mock` (likewise `dynatrace-mock`, `confluence-mock`). `./stop.sh` and `./clean.sh` stop the mocks too.

Loki needs no flag: it is part of the stack and always registered, with the PerfanaWebshop log streams mapped and starter log panels created.

> **Local demo only.** `perfana-api` and `perfana-worker` run with `NODE_ENV=development` so they accept the plain-http mock URLs; in production mode Perfana only allows https integration targets. Don't expose this stack beyond your machine.

#### Langfuse for Ask Perfana

`--langfuse` works on the same three scripts. It starts [Langfuse](https://langfuse.com) at <http://localhost:3005> (`admin@perfana.io` / `Perfana1!`) and makes Perfana send it a trace of every **Ask Perfana** answer, with the tokens and cost of each model call. It needs about 1.5 GB of extra memory. See [docs/ask-perfana-langfuse.md](docs/ask-perfana-langfuse.md).

#### Dynatrace mock

WireMock stubs of the Dynatrace API in two flavours: SaaS (<http://localhost:8061>) and Managed (<http://localhost:8062>). They serve entities, host and service metrics, disk metrics and problems for the afterburner hosts. Only the SaaS stub is registered automatically; to try the Managed flavour, add it under **Integrations → Dynatrace** with type **Managed** and host `http://dynatrace-managed-mock:8080`.

#### Splunk mock

`splunk-mock` stands in for the Splunk REST API: connection test, source discovery, field summary and timechart searches. It returns deterministic log-event counts per host, with an error burst at minutes 20–24 of every hour.

To register it by hand instead: in Perfana, open **Integrations → Add Integration → Splunk** and enter management URL `http://splunk-mock:8089` with token `mock-token` (or basic auth `perfana` / `perfana`).

#### Confluence mock

`confluence-mock` is a small Confluence Data Center stand-in for Perfana's **Publish to Confluence**. It answers the space lookup, page create/update and attachment calls, and shows what was published at <http://localhost:8091/confluence/>. Pages are kept in memory, so restarting the container empties the space.

To publish a report into it:

1. Skip this step if you used `--confluence-mock`. Otherwise, in Perfana, open **Integrations → Add Integration → Confluence** and enter:
   - **Deployment**: Data Center / Server
   - **Confluence URL**: `http://host.docker.internal:8091/confluence`. This name works from the API container and from your browser, so the page link Perfana stores opens.
   - **Personal access token**: `mock-token`
   - **Space key**: `PERF`
2. On a test run, open **Reporting → Reports**, generate a report, then choose **Publish to Confluence** from its share menu.

## Services

| Container               | Description                              | Local port |
|:------------------------|:-----------------------------------------|:-----------|
| perfana-web             | Perfana UI (Next.js)                     | 4000       |
| perfana-api             | Perfana API (NestJS)                     | 3001       |
| perfana-worker          | Background job processor (BullMQ)        | —          |
| perfana-grafana-sync    | Grafana dashboard sync service           | —          |
| perfana-report          | PDF report generation                    | —          |
| keycloak                | Authentication server                    | 8080       |
| postgres                | TimescaleDB — Perfana data store         | 5432       |
| redis                   | Job queue                                | 6379       |
| pgbouncer               | PostgreSQL connection pooler (optional)  | 6432       |
| grafana                 | Grafana dashboards                       | 3000       |
| prometheus              | Metrics collection                       | 9090       |
| alertmanager            | Alert routing                            | 9093       |
| influxdb                | Time-series metrics (JMeter results)     | 8086       |
| tempo                   | Distributed tracing backend              | 3200       |
| pyroscope               | Continuous profiling                     | 4040       |
| loki                    | Log aggregation                          | 3100       |
| telegraf                | Docker metrics collector                 | —          |
| afterburner-fe          | Spring Boot test application (frontend)  | 8090       |
| afterburner-be          | Spring Boot test application (backend)   | —          |
| mariadb                 | Database used by afterburner             | 3306       |
| wiremock                | HTTP mock server                         | 8060       |
| dynatrace-mock          | Dynatrace SaaS API stub (optional)       | 8061       |
| dynatrace-managed-mock  | Dynatrace Managed API stub (optional)    | 8062       |
| confluence-mock         | Confluence Data Center stub (optional)   | 8091       |
| splunk-mock             | Splunk REST API stub (optional)          | 8089       |
| langfuse-web            | Traces of Ask Perfana (optional)         | 3005       |
| k8s-pod-mock            | Fake Kubernetes pod metrics (see [docs/series-grouping-test.md](docs/series-grouping-test.md)) | internal |
| redis-monitor           | Samples Valkey/BullMQ into the monitoring schema | internal |

## Day-to-day Commands

```sh
# Start all existing containers (after init); add the mock flags you initialised with
./start.sh [--dynatrace-mock] [--splunk-mock] [--confluence-mock] [--langfuse]

# Start infrastructure only (for local Perfana development); same mock flags
./start-infra.sh [--dynatrace-mock] [--splunk-mock] [--confluence-mock] [--langfuse]

# Stop all containers, mocks included
./stop.sh

# Remove all containers and volumes (data will be lost)
./clean.sh
```

## Running Load Tests

```sh
# Baseline test (establishes performance benchmarks)
./deploy-and-test-jmeter.sh baseline

# Test with CPU performance issue
./deploy-and-test-jmeter.sh cpu

# Test with connection pool issue
./deploy-and-test-jmeter.sh pool

# Test with slow backend calls issue
./deploy-and-test-jmeter.sh backend
```

Run a baseline first, then disable baseline mode in Perfana and run one of the issue variants to trigger automatic regression detection.

### Backend-delay demo: events and trace comparison within one run

```sh
./deploy-and-test-jmeter.sh backend-delay
```

A 10-minute run under its own workload, `backendDelay`. Halfway through, perfana-cli's scheduler makes the WireMock supplier APIs behind afterburner-be slower and posts an event, **Increased backend response times**, to the run. In the run's **Distributed Tracing** card, **Traces Diff > Two time ranges in this run** shows the backend spans that slowed down. See [docs/backend-delay-event-demo.md](docs/backend-delay-event-demo.md).

### Grafana alerts as events

```sh
./deploy-and-test-jmeter.sh pool
```

Grafana's alert rule **High HTTP connection pool usage** fires when more than 90% of a service's HTTP connection pool is leased for 30 seconds, and its contact point sends the alert to Perfana's webhook. Seven more rules follow the other fixed SLOs in the profiles: GC pauses, database connection waits, Kubernetes and Docker CPU, and Gatling response times. Perfana adds it as an event to the running test, linked to the panel on the **HTTP connection pool** dashboard. See [docs/grafana-alert-demo.md](docs/grafana-alert-demo.md).

### Stress test, aborted on the CPU alert

```sh
./deploy-and-test-jmeter.sh stresstest
```

Traffic under its own workload, `stresstest`, that keeps growing until afterburner-fe runs out of CPU. Grafana's **Docker container CPU over 70%** alert then fires, and Perfana aborts the run. See [docs/stresstest-demo.md](docs/stresstest-demo.md).

### Connection pooling with PgBouncer (optional)

PgBouncer is included but **disabled by default** — the single-node demo connects
to PostgreSQL directly and does not need it. Enable it only when you run a **large
number of distributed JMeter load generators**: each generator's TimescaleDB backend
listener opens its own pool of connections to PostgreSQL, and with many generators
this can exhaust PostgreSQL's `max_connections`. PgBouncer multiplexes those
connections in `transaction` pooling mode so a large fleet of generators maps onto a
small, bounded set of server connections.

Start it on demand (it listens on port `6432`):

```sh
docker compose --profile pgbouncer up -d pgbouncer
```

Then point the JMeter TimescaleDB backend listener at PgBouncer instead of
PostgreSQL by overriding the listener's host/port properties. In the `.jmx` test
plans these are JMeter properties that default to `postgres:5432`:

```sh
# Per-run override (host = pgbouncer, port = 6432)
jmeter -JtimescaleHost=pgbouncer -JtimescalePort=6432 ...

# From distributed generators outside the Docker network, use the host's
# address instead, e.g. -JtimescaleHost=<docker-host> -JtimescalePort=6432
```

> Config lives in `pgbouncer/pgbouncer.ini` (pool sizing) and `pgbouncer/userlist.txt`
> (auth). `userlist.txt` holds the `perfana` credentials; if you change
> `POSTGRES_PASSWORD`, update the password in that file to match.

## Database Monitoring

The Grafana instance can graph the health of the PostgreSQL/TimescaleDB instance behind
Perfana — no exporter, no Prometheus scrape, no extra container. Two TimescaleDB
background jobs sample the `pg_stat_*` catalogs into a hypertable in a separate
`monitoring` schema, and the provisioned **PostgreSQL health** dashboard reads it back.

```sh
./scripts/setup-db-monitoring.sh     # idempotent; re-run after an upgrade
```

| Object | Purpose |
|---|---|
| `monitoring.pg_samples` | Hypertable holding the samples, 7-day retention policy |
| `monitoring.sample_fast` | Every 10 s: connections, locks, database counters, WAL, checkpointer |
| `monitoring.sample_slow` | Every 5 min: database and hypertable sizes, dead tuples, job stats |

The panels follow what this database actually does. Perfana's worker runs a
30-connection analytics pool beside an 8-connection write pool, so connections are broken
out per application and per state; that attribution comes from `PGAPPNAME`, which
`docker-compose.yml` sets for each Perfana service. ADAPT analysis legitimately runs for
minutes, so transaction age sits next to idle-in-transaction age rather than being
alerted on. Every Perfana dashboard reads a continuous aggregate, so refresh-policy
failures get their own table. Load tests write through a batching backend listener, so
WAL generation and requested-versus-timed checkpoints carry the write pressure.

The `redis-monitor` service adds Valkey and the BullMQ queues to the same dashboard:
backlog, active, failed and delayed jobs per queue, completion rate, clients, memory and
evictions. It runs on the database image — already pulled, and carrying both `python3`
and `psql` — so it needs no extra image and no package install. Queues are discovered
from their `:meta` keys rather than hardcoded.

Config lives in `monitoring/`. To remove it: drop the `redis-monitor` service and
`DROP SCHEMA monitoring CASCADE;`

## Detecting Regressions

ADAPT is Perfana's automated regression detection engine. It operates in two modes:

| Mode | Behaviour |
|:-----|:----------|
| **BASELINE** | Runs are auto-accepted into the control group. Use this to build up the reference dataset. |
| **DEFAULT** | Each run is compared against the last 10 successful baseline runs. Regressions are flagged automatically. |

### Automatic setup via `init-demo.sh`

`init-demo.sh` handles ADAPT mode switching automatically:

1. **Runs 1 & 2** — executed with ADAPT in **BASELINE** mode. Both runs are accepted into the control group and serve as the regression reference.
2. **Run 3** — before launching the issue test (`cpu`), ADAPT is switched to **DEFAULT** mode. Perfana immediately detects the regression and raises an alert.

### Manual steps (if running tests individually)

1. Run `./deploy-and-test-jmeter.sh baseline` twice to build the control group
2. In Perfana, go to **System Under Test → Config → ADAPT Settings** and switch the mode to **Default (regression)**
3. Run `./deploy-and-test-jmeter.sh cpu` (or `pool` / `backend`)
4. Perfana automatically compares against the baseline and flags regressions

## Analysing Results with Claude Code

The demo ships an MCP integration and a Claude Code skill that let you analyse test
runs and generate root-cause reports in natural language. The MCP server exposes
Perfana data to any MCP-compatible client (Claude Code, Claude Desktop); the
`perfana-report` skill orchestrates a full investigation on top of it.

### Perfana MCP

The [`@perfana/mcp`](https://www.npmjs.com/package/@perfana/mcp) server exposes test-run
data — transaction stats, SLO checks, ADAPT regressions, errors, traces (Tempo),
flamegraphs (Pyroscope) and Dynatrace problems — as MCP tools (`get_test_run`,
`get_adapt_results`, `get_slow_traces`, `list_connected_sources`, …). Once configured,
just ask Claude in plain English about any run.

**Setup.** `init-demo.sh` creates a dedicated API key (label `perfana-mcp`) and, when it
finishes, prints both an MCP config snippet and a one-line `claude mcp add` command.
The repo already ships a `.mcp.json` with the `perfana` and `grafana` servers wired up,
using a `PERFANA_API_KEY_PLACEHOLDER`. To activate it, either:

```sh
# Option A — paste the key from init-demo.sh output into .mcp.json,
#            replacing PERFANA_API_KEY_PLACEHOLDER

# Option B — let Claude Code register it for you (key from init-demo.sh output)
claude mcp add perfana \
  -e PERFANA_API_URL=http://localhost:3001/api \
  -e PERFANA_API_KEY=<your-perfana-mcp-key> \
  -- npx -y @perfana/mcp
```

> No API key? Generate one in the Perfana UI under **Settings → API Keys**.

Restart Claude Code after editing config. The tools then appear as `mcp__perfana__*`.
To skip the per-call approval prompts, allow them in bulk by adding
`"mcp__perfana__*"` to `permissions.allow` in `.claude/settings.local.json`.

The shipped `.mcp.json` also configures the **Grafana MCP** (`uvx mcp-grafana`, requires
[`uv`](https://docs.astral.sh/uv/)), which unlocks direct Pyroscope profiles, Loki log
queries and Tempo TraceQL during investigations. `init-demo.sh` prints its setup snippet too.

**Example prompts:**

```text
Compare the last 3 runs for PerfanaWebshop in test-env and tell me if anything regressed.
What was the Apdex for /checkout in run <testRunId>?
Are there CPU hotspots in the afterburner service during run <testRunId>?
```

### `perfana-report` skill

`perfana-report` (in `.claude/skills/perfana-report/`) turns a test run into a full,
standardised performance report. Given a run ID it fetches all Perfana data, finds a
baseline, classifies regressions, investigates root causes across the connected sources
(traces, logs, flamegraphs, infrastructure, Dynatrace), correlates the evidence with
confidence levels, and writes an opinionated Markdown report.

**Prerequisites**

* **Perfana MCP** — required (see above).
* **Grafana MCP** — recommended; deepens root-cause analysis with Pyroscope, Loki and Tempo.
* **Obsidian Local REST API** — optional; needed only to write the report straight into an
  Obsidian vault. Without it the report is saved to `./reports/{testRunId}.md`.

**Run it** from a Claude Code session in this repo by invoking the skill explicitly:

```text
/perfana-report

# or describe the task — e.g.
analyse test run PerfanaWebshop-acc-loadTest-00003 and write a report
```

The skill asks for a run ID (and optional baseline) and whether to write to Obsidian or a
local file, then runs the investigation end-to-end. See
`.claude/skills/perfana-report/README.md` for full details.

## Exploring the Environment

### Perfana

URL: [http://localhost:4000](http://localhost:4000)

| User | Password | Role |
|:-----|:---------|:-----|
| admin@perfana.io | Test@1234 | Admin |

### Grafana

URL: [http://localhost:3000](http://localhost:3000) — user: `perfana`, password: `perfana`

### Keycloak

URL: [http://localhost:8080](http://localhost:8080) — user: `admin`, password: `admin`

## Keeping Up to Date

```sh
git pull && docker compose pull
```

## Credits

JMeter load tests run on [BreakTest](https://github.com/Breaking-IT/breaktest-jmeter), a JMeter-compatible fork.

The employee database used in this demo is derived from [datacharmer/test_db](https://github.com/datacharmer/test_db).
