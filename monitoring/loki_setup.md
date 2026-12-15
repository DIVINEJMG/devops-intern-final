# Loki setup notes

How the log pipeline was started, the labels it applies, the LogQL queries run against it, what they returned, and the problems hit on the way.

Components (all pinned): `grafana/loki:3.4.2`, `grafana/promtail:3.4.2`, `grafana/grafana:11.5.2`, defined in `docker-compose.yaml` next to this file.

## 1. Starting the stack

The app must be running first, either from the README Quick Start (`docker run` with the `logging=promtail` label) or under Nomad (the job file sets the same labels).

```sh
docker compose -f monitoring/docker-compose.yaml up -d
docker compose -f monitoring/docker-compose.yaml ps
curl -s http://localhost:3100/ready
```

```text
$ docker compose -f monitoring/docker-compose.yaml ps
NAME                    IMAGE                    COMMAND                  SERVICE    CREATED          STATUS          PORTS
monitoring-grafana-1    grafana/grafana:11.5.2   "/run.sh"                grafana    19 seconds ago   Up 17 seconds   0.0.0.0:3000->3000/tcp, [::]:3000->3000/tcp
monitoring-loki-1       grafana/loki:3.4.2       "/usr/bin/loki -conf…"   loki       19 seconds ago   Up 18 seconds   0.0.0.0:3100->3100/tcp, [::]:3100->3100/tcp
monitoring-promtail-1   grafana/promtail:3.4.2   "/usr/bin/promtail -…"   promtail   19 seconds ago   Up 17 seconds   
```

```text
$ curl -s http://localhost:3100/ready
ready
```

Grafana is at http://localhost:3000 with Loki already set as the default data source (provisioned from the `configs:` block in `docker-compose.yaml`).

## 2. Label set

Promtail uses `docker_sd_configs` on the mounted Docker socket and only scrapes containers with the Docker label `logging=promtail`, so the monitoring containers do not ship their own logs.

| Loki label | Taken from | Example |
| --- | --- | --- |
| `job` | Docker label `job`, set to `${NOMAD_JOB_NAME}` by the Nomad job | `nginx-app` |
| `container` | Docker container name, leading `/` removed | `nginx-<alloc-id>` under Nomad |
| `service` | Docker label `service` (the Consul service name) | `nginx-app` |
| `nomad_alloc_id` | Docker label set from `${NOMAD_ALLOC_ID}` | `ffaa1fd2-75dc-5b5f-4ce2-807584749c6c` (Nomad only) |
| `stream` | Docker log stream | `stdout` = access log, `stderr` = error log |

Loki 3 also adds `service_name` by itself (copied from `service`); it shows up in the label list below but is not configured anywhere in this repo.

The HTTP status is not a label on purpose: it would multiply the number of streams. It is parsed at query time with `pattern` instead.

Check which labels and values Loki has received:

```text
$ curl -s http://localhost:3100/loki/api/v1/labels
{"status":"success","data":["container","job","nomad_alloc_id","service","service_name","stream"]}

$ curl -s http://localhost:3100/loki/api/v1/label/job/values
{"status":"success","data":["nginx-app"]}
```

## 3. Generating traffic

A few good requests and a few to a path that does not exist:

Run against the Nomad allocation from Task 5, whose dynamic port was 23664:

```sh
PORT=23664   # dynamic port from Consul; 8080 for the Quick Start container
for i in 1 2 3; do curl -s -o /dev/null -w '%{http_code}\n' "http://localhost:$PORT/"; done
for i in 1 2 3; do curl -s -o /dev/null -w '%{http_code}\n' "http://localhost:$PORT/missing-page"; done
```

```text
200
200
200
404
404
404
```

## 4. LogQL queries and results

Run in Grafana Explore (data source Loki, last 15 minutes) and against the Loki HTTP API, for example:

```sh
curl -G -s http://localhost:3100/loki/api/v1/query_range \
  --data-urlencode 'query={job="nginx-app", stream="stdout"}' --data-urlencode 'since=15m' | jq
```

All results below are from the run on 2026-12-15 against Nomad allocation `ffaa1fd2-75dc-5b5f-4ce2-807584749c6c`.

### Query 1: all access-log lines from the app

```logql
{job="nginx-app", stream="stdout"}
```

Result: 1 stream (`container="nginx-ffaa1fd2-75dc-5b5f-4ce2-807584749c6c"`, `job="nginx-app"`, `service="nginx-app"`, `stream="stdout"`), 6 lines: the six test requests. The health probes on `/healthz` are not there, because `nginx.conf` does not log them. Example line:

```text
172.17.0.1 - - [15/Dec/2026:02:32:57 +0000] "GET / HTTP/1.1" 200 1425 "-" "curl/8.5.0" rt=0.000
```

### Query 2: only non-200 responses (the missing-path requests)

```logql
{job="nginx-app", stream="stdout"}
  | pattern `<ip> - <user> [<ts>] "<method> <path> <proto>" <status> <bytes> <_>`
  | status != ""
  | status != "200"
```

`status != ""` drops any stdout line that is not an access-log line (the pattern leaves `status` empty on those), so only real non-200 responses remain.

Result: exactly the three requests for the missing path, with `status="404"` extracted by `pattern`:

```text
172.17.0.1 - - [15/Dec/2026:02:32:57 +0000] "GET /missing-page HTTP/1.1" 404 146 "-" "curl/8.5.0" rt=0.000
172.17.0.1 - - [15/Dec/2026:02:32:57 +0000] "GET /missing-page HTTP/1.1" 404 146 "-" "curl/8.5.0" rt=0.000
172.17.0.1 - - [15/Dec/2026:02:32:57 +0000] "GET /missing-page HTTP/1.1" 404 146 "-" "curl/8.5.0" rt=0.000
```

![Grafana Explore showing the non-200 query](../docs/screenshots/grafana-explore-loki.png)

### Query 3: count of requests by status over 5 minutes

```logql
sum by (status) (
  count_over_time(
    {job="nginx-app", stream="stdout"}
      | pattern `<ip> - <user> [<ts>] "<method> <path> <proto>" <status> <bytes> <_>`
      | status != ""
    [5m]
  )
)
```

Result (instant query):

```text
status=200 count=3
status=404 count=3
```

### Query 4 (Nomad run): logs for one allocation

The full allocation id comes from `nomad job allocs -json nginx-app | jq -r '.[0].ID'` (`nomad job status` shows only the first 8 characters).

```logql
{service="nginx-app", nomad_alloc_id="ffaa1fd2-75dc-5b5f-4ce2-807584749c6c"}
```

Result: the same 6 lines as Query 1, all from that one allocation's container; selecting by `nomad_alloc_id` separates the logs of one allocation from those of earlier or later ones.

## 5. Problems hit and how they were resolved

### Logs only arrived once the Nomad deployment was healthy

- **Symptom:** on the first attempt there was nothing to query: the Nomad allocation was still `pending` and no `nginx-app` container existed for Promtail to discover.
- **Cause:** the first deployment failed while pulling the image over a slow connection (`Failed to pull ...: context deadline exceeded`), so the container never started. Full details are in the README, Troubleshooting 2.
- **Fix:** pre-pulled the image and re-ran the job. Promtail found the new container within its 5-second refresh, without a restart, because it discovers containers by the `logging=promtail` label rather than by name.

### An extra `service_name` label

- **Symptom:** `/loki/api/v1/labels` listed `service_name`, which `promtail-config.yaml` does not set.
- **Cause:** Loki 3 adds `service_name` automatically, copying it from the `service` label when one is present.
- **Fix:** none needed. It is documented in section 2 so it is not mistaken for config drift.

## 6. Stopping

```sh
docker compose -f monitoring/docker-compose.yaml down      # keep stored logs
docker compose -f monitoring/docker-compose.yaml down -v   # also delete the loki-data volume
```
