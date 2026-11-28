#!/usr/bin/env python3
"""Prometheus exporter that fakes cAdvisor/kube-state-metrics pod series.

Exists to exercise Perfana's series grouping (perfana PR #701). That feature
targets a problem the demo stack cannot otherwise reproduce: Kubernetes names a
series after the pod (`afterburner-fe-7d9f8c6b5-x2k4p`), pod names change on
every deployment, so two runs of one build share no series name, ADAPT reads
every pod as `incomparable`, and a CPU or memory regression on those panels is
never reported.

Docker container names in this demo are stable, so nothing here rotates on its
own. This exporter generates pod names the way Kubernetes does — a per-
deployment ReplicaSet hash plus a per-pod suffix — and **regenerates them on
every start**. Restarting the container therefore stands in for a redeployment:

    docker compose restart k8s-pod-mock      # new ReplicaSet hash, new pods

Both the ReplicaSet hash and the pod suffix are drawn from Kubernetes' own
alphabet (see K8S_ALPHABET): getting one right and the other wrong is the easy
mistake, and it silently makes most pods ungroupable.

The metric names, labels and value shapes are the ones
grafana/dashboards/template-k8s-pod-metrics.json queries. Values are a bounded
random walk per pod, not a replay of anything real: the point is comparable
series with plausible movement, not accurate numbers.

Env:
  PORT            listen port (default 9099)
  NAMESPACE       the `namespace` label, matched by the dashboard's
                  $test_environment variable (default acc)
  REPLICAS        pods per deployment (default 3)
  DEPLOYMENTS     comma-separated deployment names
                  (default afterburner-fe,afterburner-be)
"""
import os
import random
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(os.environ.get("PORT", "9099"))
NAMESPACE = os.environ.get("NAMESPACE", "acc")
REPLICAS = int(os.environ.get("REPLICAS", "3"))
DEPLOYMENTS = [d.strip() for d in os.environ.get(
    "DEPLOYMENTS", "afterburner-fe,afterburner-be").split(",") if d.strip()]

NODES = ["node-worker-1", "node-worker-2"]


# Kubernetes generates both the ReplicaSet hash and the pod's own suffix with
# rand.SafeEncodeString, over this alphabet: no vowels, no 0/1, 27 characters.
# BOTH must use it. Drawing the suffix from a-z0-9 instead looks right and is
# not: only (27/36)^5 = 23.7% of such suffixes fall inside the real alphabet, so
# three in four pods are correctly declined by the k8s grouping preset
#   -[bcdfghjklmnpqrstvwxz2456789]{6,10}-[bcdfghjklmnpqrstvwxz2456789]{5}
# and the harness understates the feature rather than exercising it.
K8S_ALPHABET = "bcdfghjklmnpqrstvwxz2456789"


def rs_hash():
    """A ReplicaSet pod-template-hash."""
    return "".join(random.choice(K8S_ALPHABET) for _ in range(9))


def pod_suffix():
    """A pod's generated suffix. Same alphabet as the hash — see above."""
    return "".join(random.choice(K8S_ALPHABET) for _ in range(5))


class Pod:
    def __init__(self, deployment, replicaset, node):
        self.deployment = deployment
        # One ReplicaSet hash per deployment, a distinct suffix per pod — the
        # shape Kubernetes produces, and the shape the Deployment/ReplicaSet
        # grouping preset expects.
        self.name = f"{deployment}-{replicaset}-{pod_suffix()}"
        self.node = node
        self.container = deployment
        # Monotonic counters, as cAdvisor exposes them.
        self.cpu_seconds = random.uniform(10, 60)
        self.cfs_periods = random.uniform(1000, 5000)
        self.cfs_throttled = random.uniform(0, 50)
        self.restarts = 0
        # Gauge, random-walked within a band.
        self.memory_bytes = random.uniform(180e6, 320e6)
        self.cpu_limit_cores = 1.0
        self.memory_limit_bytes = 512e6

    def tick(self, dt):
        # 5-40% of one core, drifting.
        self.cpu_seconds += dt * random.uniform(0.05, 0.40)
        self.cfs_periods += dt * 10
        self.cfs_throttled += dt * random.uniform(0, 0.8)
        self.memory_bytes = min(
            self.memory_limit_bytes * 0.92,
            max(120e6, self.memory_bytes + random.uniform(-6e6, 6e6)),
        )


# Built once at import, so the pod identities live for the life of the process.
REPLICASETS = {dep: rs_hash() for dep in DEPLOYMENTS}
PODS = [
    Pod(dep, REPLICASETS[dep], NODES[i % len(NODES)])
    for dep in DEPLOYMENTS
    for i in range(REPLICAS)
]
LAST_TICK = time.time()


def render():
    global LAST_TICK
    now = time.time()
    dt = max(0.0, now - LAST_TICK)
    LAST_TICK = now
    for p in PODS:
        p.tick(dt)

    out = []
    a = out.append

    a("# HELP container_cpu_usage_seconds_total Cumulative cpu time consumed.")
    a("# TYPE container_cpu_usage_seconds_total counter")
    for p in PODS:
        a(f'container_cpu_usage_seconds_total{{container="{p.container}",'
          f'pod="{p.name}",namespace="{NAMESPACE}",node="{p.node}",'
          f'image="registry.local/{p.deployment}:1.0.0"}} {p.cpu_seconds:.4f}')

    a("# HELP container_memory_working_set_bytes Current working set.")
    a("# TYPE container_memory_working_set_bytes gauge")
    for p in PODS:
        a(f'container_memory_working_set_bytes{{container="{p.container}",'
          f'pod="{p.name}",namespace="{NAMESPACE}",node="{p.node}",'
          f'image="registry.local/{p.deployment}:1.0.0"}} {p.memory_bytes:.0f}')

    a("# TYPE container_cpu_cfs_periods_total counter")
    for p in PODS:
        a(f'container_cpu_cfs_periods_total{{container="{p.container}",'
          f'container_name="{p.container}",pod="{p.name}",namespace="{NAMESPACE}",'
          f'image="registry.local/{p.deployment}:1.0.0"}} {p.cfs_periods:.0f}')

    a("# TYPE container_cpu_cfs_throttled_periods_total counter")
    for p in PODS:
        a(f'container_cpu_cfs_throttled_periods_total{{container="{p.container}",'
          f'container_name="{p.container}",pod="{p.name}",namespace="{NAMESPACE}",'
          f'image="registry.local/{p.deployment}:1.0.0"}} {p.cfs_throttled:.0f}')

    # kube-state-metrics. The dashboard's "% of limit" panels join on these.
    a("# TYPE kube_pod_container_resource_limits gauge")
    for p in PODS:
        a(f'kube_pod_container_resource_limits{{container="{p.container}",'
          f'pod="{p.name}",namespace="{NAMESPACE}",node="{p.node}",'
          f'resource="cpu",unit="core"}} {p.cpu_limit_cores}')
        a(f'kube_pod_container_resource_limits{{container="{p.container}",'
          f'pod="{p.name}",namespace="{NAMESPACE}",node="{p.node}",'
          f'resource="memory",unit="byte"}} {p.memory_limit_bytes:.0f}')

    a("# TYPE kube_pod_container_status_restarts_total counter")
    for p in PODS:
        a(f'kube_pod_container_status_restarts_total{{container="{p.container}",'
          f'pod="{p.name}",namespace="{NAMESPACE}"}} {p.restarts}')

    a("# TYPE node_cpu_seconds_total counter")
    for n in NODES:
        for mode in ("user", "system", "idle"):
            a(f'node_cpu_seconds_total{{node="{n}",mode="{mode}"}} '
              f'{now % 100000:.2f}')

    return "\n".join(out) + "\n"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/metrics"):
            body = render().encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path in ("/", "/pods"):
            body = ("\n".join(p.name for p in PODS) + "\n").encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()

    def log_message(self, *args):
        pass  # one line per scrape is noise


if __name__ == "__main__":
    print(f"k8s-pod-exporter on :{PORT}, namespace={NAMESPACE}", flush=True)
    for p in PODS:
        print(f"  {p.name}  ({p.node})", flush=True)
    HTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
