# Backend-delay demo: an event and a trace comparison in one run

This demo shows two Perfana features together:

- **Events**: perfana-cli's scheduler changes something in the middle of a test and records that moment on the run as an event.
- **Trace comparison within one run**: the Distributed Tracing card's **Traces Diff** compares the traces of two time ranges of the same run, here before and after the event.

Halfway through a 10-minute run, two of the backend services that afterburner-be calls get slower. The run shows an event, **Increased backend response times: supplier stock and pricing APIs**, at that point, and comparing the first and second half of the run in Traces Diff points at the backend spans.

## How it fits together

```
JMeter ──> afterburner-fe /remote/call ──> afterburner-be /remote/call ──> WireMock
           (traced)                         (traced)                       /supplier/stock
                                                                           /supplier/pricing
                                                                           /carrier/rates
```

| Piece | What it does |
|-------|--------------|
| `jmeter/src/test/jmeter/backend-delay-demo.jmx` | Scenario `SupplierIntegrations`, 10 threads. `T01_Product_Page` stays inside afterburner-fe. `T02_Check_Stock`, `T03_Price_Quote` and `T04_Delivery_Estimate` go through afterburner-fe and afterburner-be to WireMock. Each request sends `perfana-test-run-id` and `perfana-request-name`, so its traces can be filtered on the run and the request. |
| `jmeter/wiremock-backend.sh normal\|slow` | Sets the three WireMock stubs, with lognormal delays. `normal`: stock 60 ms, pricing 90 ms, carrier 70 ms (medians). `slow`: stock 450 ms, pricing 700 ms, carrier unchanged, so the demo also shows a backend that did not degrade. |
| `jmeter/perfana-backend-delay.yaml` | perfana-cli config. Workload `backendDelay`, so these runs are not compared with the webshop `loadTest` baselines. The `backend-delay` command event sets the stubs to `normal` before the test, after it and on abort. The `scheduleScript` fires `backend-delay` at `PT5M`, which runs `wiremock-backend.sh slow` and posts the event to Perfana. |
| `docker-compose.yml` | afterburner-be's `afterburner.remote.call.base_url` points at WireMock. Nothing else calls afterburner-be's `/remote/call`, so the webshop tests are unaffected. |

The scheduled event's title is the text in parentheses on the `scheduleScript` line. To change the moment, the delays or the wording, edit that line or the medians in `wiremock-backend.sh`.

## Run it

After `./init-demo.sh` (which puts the API key into `jmeter/perfana-backend-delay.yaml`):

```sh
./deploy-and-test-jmeter.sh backend-delay
```

This starts WireMock if it is not running, restarts afterburner, rebuilds the `jmetertest` container and runs a 10-minute test: 1 minute ramp-up, the event at 5 minutes. On an existing environment, the first run picks up the new afterburner-be setting because the script recreates the afterburner containers.

To run it by hand:

```sh
docker compose up -d wiremock
docker compose up -d --force-recreate afterburner-be
docker compose up -d --build jmetertest
docker compose exec -e JMETER_TEST="backend-delay-demo.jmx" -e JMETER_DURATION=600 \
  -e SUT_VERSION=2.4.3-good-baseline \
  jmetertest perfana-cli run start --config /tests/perfana-backend-delay.yaml --version 2.4.3-good-baseline
```

Check the stubs at any time with `curl -s localhost:8060/__admin/mappings`, or switch them yourself with `docker compose exec jmetertest /tests/wiremock-backend.sh slow` (or `normal`).

## Show it in Perfana

1. Open the run (PerfanaWebshop, acc, `backendDelay`). The **Events** card lists *Increased backend response times: supplier stock and pricing APIs* at about 5 minutes into the run.
2. In **Performance Analysis**, `supplier_stock_api` and `supplier_pricing_api` step up halfway through the run; `product_page_render` and `carrier_rates_api` stay flat. **View Time-Series Graph** on one of them shows the step at the event.
3. On the **Root Cause Analysis** tab, open the **Distributed Tracing** card, go to **Traces Diff**, choose scenario `SupplierIntegrations` and transaction `T03_Price_Quote` (or `T02_Check_Stock`).
4. Choose **Two time ranges in this run**. Set **Baseline range** to the first half after ramp-up (about 1 to 5 minutes) and **Compare range** to the second half (about 5 to 10 minutes), and select **Compare Traces**.
5. **Root Cause Analysis** in the result should rank afterburner-be's outgoing call to WireMock as the likely cause; spans whose time grew only through the spans they call show a 0% share. For a contrast, compare `T04_Delivery_Estimate`: nothing changes.

Tracing samples 10% of requests (`spring.sleuth.sampler.probability`), which gives a few hundred traces per half at this load.
