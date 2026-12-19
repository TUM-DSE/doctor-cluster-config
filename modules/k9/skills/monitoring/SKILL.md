---
name: monitoring
description: Query metrics (Prometheus) and logs (Loki) of the chair's servers through Grafana. Use for questions about load, disk, GPU, failed units, outages or what a host logged.
version: 1.0.0
metadata:
  hermes:
    category: devops
    requires_toolsets: [terminal]
---

# Monitoring

Read-only access through Grafana's data source proxy. `$GRAFANA_URL` and
`$GRAFANA_TOKEN` are set in the environment. Call it with plain `curl -G`
and pass every parameter with `--data-urlencode`, so the queries need no
escaping.

- Prometheus: `$GRAFANA_URL/api/datasources/proxy/uid/PBFA97CFB590B2093/api/v1/...`
- Loki: `$GRAFANA_URL/api/datasources/proxy/uid/P8E80F9AEF21F6940/loki/api/v1/...`

If a uid stops working, list them with `$GRAFANA_URL/api/datasources`.

## Metrics (PromQL)

Hosts report through telegraf; the host label is `host`. Look metric names
up (`.../api/v1/label/__name__/values`) before guessing them.

```bash
curl -sS -G -H "Authorization: Bearer $GRAFANA_TOKEN" \
  "$GRAFANA_URL/api/datasources/proxy/uid/PBFA97CFB590B2093/api/v1/query" \
  --data-urlencode 'query=system_load5{host="jack"}'
```

For a time series use `query_range` with `start`, `end` (unix seconds) and
`step`. `up == 0` lists targets that are down.

## Logs (LogQL)

The journal of every host, kept for 5 days. Labels: `host`, `unit`,
`coredump_unit`; `job` is always `systemd-journal`. `priority`,
`syslog_identifier`, `pid` and `container_name` are structured metadata, so
filter them after the selector: `{host="jack"} | priority <= 3`.

```bash
curl -sS -G -H "Authorization: Bearer $GRAFANA_TOKEN" \
  "$GRAFANA_URL/api/datasources/proxy/uid/P8E80F9AEF21F6940/loki/api/v1/query_range" \
  --data-urlencode 'query={host="jack",unit="docker-vllm.service"} |= "error"' \
  --data-urlencode since=1h --data-urlencode limit=50
```

`.../loki/api/v1/label/host/values` lists the hosts that send logs. Always
set `limit` and a time range; logs are large. Quote log lines exactly and
give their timestamps when you report them.
