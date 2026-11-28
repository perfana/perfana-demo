#!/usr/bin/env python3
"""
Splunk REST API mock for the Perfana demo (Splunk log metrics integration).

Implements just enough of the management API (port 8089) for Perfana:

  GET  /services/server/info?output_mode=json        connection test
  POST /servicesNS/-/<app>/search/v2/jobs/export     search, streamed as JSON lines:
       | tstats count ... by index, sourcetype, host  -> source discovery
       ... | fieldsummary ...                        -> candidate split fields
       ... | timechart span=Ns <agg> [by <field>]    -> the metric series Perfana stores

Values are DETERMINISTIC per (series, bucket start): Perfana re-queries the last minutes on
every live tick, and the same bucket must come back with the same number. Volume follows the
demo apps' rhythm: a base rate, a slow wave, and an error burst a few minutes in every hour.

Auth: Bearer $SPLUNK_TOKEN (default mock-token) or Basic $SPLUNK_USER:$SPLUNK_PASSWORD
(default perfana:perfana). Anything else is a 401, like Splunk.

Standard library only, so it runs on python:3.13-alpine with no build step.
"""

import base64
import hashlib
import json
import math
import os
import re
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT = int(os.environ.get("PORT", "8089"))
TOKEN = os.environ.get("SPLUNK_TOKEN", "mock-token")
USER = os.environ.get("SPLUNK_USER", "perfana")
PASSWORD = os.environ.get("SPLUNK_PASSWORD", "perfana")
# Pods the demo runs; host patterns like afterburner-be-* expand to these.
HOSTS = os.environ.get(
    "HOSTS", "afterburner-be-0,afterburner-be-1,afterburner-be-2,afterburner-fe-0,afterburner-fe-1"
).split(",")

SOURCES = (
    [("app", "log4j", h) for h in HOSTS if "-be-" in h]
    + [("app", "nodejs", h) for h in HOSTS if "-fe-" in h]
    + [("web", "nginx", "nginx-0")]
)
# Events per minute across all hosts. High enough that ERROR is non-zero in a 5 s bucket.
LEVELS = {"INFO": 600.0, "DEBUG": 180.0, "WARN": 45.0, "ERROR": 12.0}
EXCEPTIONS = {"SQLTimeoutException": 5.0, "NullPointerException": 3.0, "IOException": 2.0, "IllegalStateException": 1.0}


def noise(*parts) -> float:
    """Stable pseudo-random number in [0, 1) for the given key."""
    digest = hashlib.sha256("|".join(str(p) for p in parts).encode()).digest()
    return int.from_bytes(digest[:8], "big") / 2**64


def rate_factor(t: int) -> float:
    """Shared shape over time: slow wave plus an error-ish burst at minutes 20-24 of every hour."""
    wave = 1.0 + 0.3 * math.sin(t / 900.0)
    burst = 3.0 if 20 <= (t // 60) % 60 < 24 else 1.0
    return wave * burst


def hosts_for(search: str):
    patterns = re.findall(r'host="([^"]+)"', search)
    if not patterns:
        return HOSTS
    regexes = [re.compile("^" + re.escape(p).replace(r"\*", ".*") + "$") for p in patterns]
    return [h for h in HOSTS if any(r.match(h) for r in regexes)] or HOSTS


def series_for(search: str, split_by, t: int, span: int, agg: str):
    """{series name: value} for one bucket."""
    level_filter = re.search(r'(?:log_level|level|severity)\s*=\s*"?(\w+)"?', search)
    only_level = level_filter.group(1).upper() if level_filter else None
    hosts = hosts_for(search)
    f = rate_factor(t)

    def count(base: float, *key) -> int:
        expected = base * span / 60.0 * f
        return int(expected * (0.7 + 0.6 * noise(t, *key)) + 0.5)

    def level_rate(level: str) -> float:
        burst = 4.0 if level in ("ERROR", "WARN") and f > 2 else 1.0
        return LEVELS.get(level, 0.0) * burst

    levels = [only_level] if only_level else list(LEVELS)

    if agg != "count":
        # avg(duration_ms) and friends: a latency-like number per series.
        keys = hosts if split_by == "host" else (levels if split_by in ("log_level", "level", "severity") else ["value"])
        return {k: round(80 * f * (0.8 + 0.4 * noise(t, k, agg)), 2) for k in keys}

    if split_by in ("log_level", "level", "severity"):
        return {lv: count(level_rate(lv) * len(hosts) / len(HOSTS), lv) for lv in levels}
    if split_by == "host":
        return {h: sum(count(level_rate(lv) / len(HOSTS), h, lv) for lv in levels) for h in hosts}
    if split_by == "exception":
        return {e: count(r * (4.0 if f > 2 else 1.0), e) for e, r in EXCEPTIONS.items()}
    total = sum(count(level_rate(lv) * len(hosts) / len(HOSTS), lv) for lv in levels)
    return {"count": total}


def iso(t: int) -> str:
    return datetime.fromtimestamp(t, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000+00:00")


def timechart(search: str, form: dict):
    m_span = re.search(r"timechart\s+span=(\d+)s", search)
    # Perfana sends the range as earliest_time/latest_time form params; inline is the old shape.
    m_earliest = re.fullmatch(r"(\d+)", (form.get("earliest_time") or [""])[0]) or re.search(r"earliest=(\d+)", search)
    m_latest = re.fullmatch(r"(\d+)", (form.get("latest_time") or [""])[0]) or re.search(r"latest=(\d+)", search)
    if not (m_span and m_earliest and m_latest):
        return None, "Mock only understands absolute earliest/latest epochs and span=<N>s"
    span = max(1, int(m_span.group(1)))
    earliest, latest = int(m_earliest.group(1)), int(m_latest.group(1))
    m_agg = re.search(r"timechart\s+span=\d+s\s+(\S+)", search)
    agg = m_agg.group(1) if m_agg else "count"
    m_by = re.search(r"\sby\s+([A-Za-z_][\w.]*)", search.split("timechart", 1)[1])
    split_by = m_by.group(1) if m_by else None
    m_limit = re.search(r"limit=(\d+)", search)
    limit = int(m_limit.group(1)) if m_limit else 10

    rows = []
    t = earliest - earliest % span
    while t < latest:
        values = series_for(search, split_by, t, span, agg)
        if split_by and len(values) > limit:
            ranked = sorted(values, key=lambda k: -values[k])
            kept = {k: values[k] for k in ranked[:limit]}
            # Like Splunk: OTHER exists only when series were folded into it, and only with useother=t.
            if "useother=t" in search:
                kept["OTHER"] = sum(values[k] for k in ranked[limit:])
            values = kept
        row = {"_time": iso(t), "_span": str(span)}
        row.update({k: str(v) for k, v in values.items()})
        rows.append(row)
        t += span
    return rows, None


def fieldsummary():
    return [
        {"field": "log_level", "distinct_count": "4", "values": json.dumps([{"value": v, "count": 1} for v in LEVELS])},
        {"field": "host", "distinct_count": str(len(HOSTS)), "values": json.dumps([{"value": h, "count": 1} for h in HOSTS])},
        {"field": "logger", "distinct_count": "12", "values": json.dumps([{"value": "nl.stokpop.afterburner.Db", "count": 1}])},
        {"field": "thread", "distinct_count": "40", "values": json.dumps([{"value": "http-nio-8080-exec-1", "count": 1}])},
    ]


def tstats():
    return [
        {"index": i, "sourcetype": s, "host": h, "count": str(int(50000 * (0.5 + noise(i, s, h))))}
        for i, s, h in SOURCES
    ]


class Handler(BaseHTTPRequestHandler):
    server_version = "Splunkd-mock"

    def log_message(self, fmt, *args):
        print(f"[splunk-mock] {self.address_string()} {fmt % args}", flush=True)

    def authorized(self) -> bool:
        header = self.headers.get("Authorization", "")
        if header in (f"Bearer {TOKEN}", f"Splunk {TOKEN}"):
            return True
        if header.startswith("Basic "):
            try:
                return base64.b64decode(header[6:]).decode() == f"{USER}:{PASSWORD}"
            except Exception:
                return False
        return False

    def send_json(self, status: int, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def send_lines(self, rows):
        body = "".join(json.dumps({"preview": False, "result": r}) + "\n" for r in rows).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def fatal(self, text: str):
        body = (json.dumps({"messages": [{"type": "FATAL", "text": text}]}) + "\n").encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urlparse(self.path).path
        if path == "/health":
            return self.send_json(200, {"status": "ok"})
        if not self.authorized():
            return self.send_json(401, {"messages": [{"type": "WARN", "text": "call not properly authenticated"}]})
        if path == "/services/server/info":
            return self.send_json(200, {"entry": [{"content": {"serverName": "splunk-mock", "version": "9.4.0"}}]})
        self.send_json(404, {"messages": [{"type": "ERROR", "text": f"Unknown endpoint {path}"}]})

    def do_POST(self):
        path = urlparse(self.path).path
        if not self.authorized():
            return self.send_json(401, {"messages": [{"type": "WARN", "text": "call not properly authenticated"}]})
        if not re.fullmatch(r"/servicesNS/[^/]+/[^/]+/search/v2/jobs/export", path):
            return self.send_json(404, {"messages": [{"type": "ERROR", "text": f"Unknown endpoint {path}"}]})
        length = int(self.headers.get("Content-Length", "0"))
        form = parse_qs(self.rfile.read(length).decode())
        search = (form.get("search") or [""])[0]
        print(f"[splunk-mock] search: {search} earliest_time={form.get('earliest_time')} latest_time={form.get('latest_time')}", flush=True)

        if search.lstrip().startswith("| tstats"):
            return self.send_lines(tstats())
        if "fieldsummary" in search:
            return self.send_lines(fieldsummary())
        if "timechart" in search:
            rows, err = timechart(search, form)
            return self.fatal(err) if err else self.send_lines(rows)
        self.fatal("Mock supports tstats, fieldsummary and timechart searches only")


if __name__ == "__main__":
    print(f"[splunk-mock] listening on :{PORT} (token auth or basic {USER})", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
