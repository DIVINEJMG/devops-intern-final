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
PASTE OUTPUT HERE
```

```text
$ curl -s http://localhost:3100/ready
PASTE OUTPUT HERE   (expect: ready)
```

Grafana is at http://localhost:3000 with Loki already set as the default data source (provisioned from the `configs:` block in `docker-compose.yaml`).

## 2. Label set

Promtail uses `docker_sd_configs` on the mounted Docker socket and only scrapes containers with the Docker label `logging=promtail`, so the monitoring containers do not ship their own logs.

| Loki label | Taken from | Example |
| --- | --- | --- |
| `job` | Docker label `job`, set to `${NOMAD_JOB_NAME}` by the Nomad job | `nginx-app` |
| `container` | Docker container name, leading `/` removed | `nginx-<alloc-id>` under Nomad |
| `service` | Docker label `service` (the Consul service name) | `nginx-app` |
| `nomad_alloc_id` | Docker label set from `${NOMAD_ALLOC_ID}` | `3f2a...` (Nomad only) |
| `stream` | Docker log stream | `stdout` = access log, `stderr` = error log |

The HTTP status is not a label on purpose: it would multiply the number of streams. It is parsed at query time with `pattern` instead.

Check which labels and values Loki has received:

```text
$ curl -s http://localhost:3100/loki/api/v1/labels
PASTE OUTPUT HERE

$ curl -s http://localhost:3100/loki/api/v1/label/job/values
PASTE OUTPUT HERE
```

## 3. Generating traffic

A few good requests and a few to a path that does not exist:

```sh
PORT=8080   # or the dynamic port from Nomad/Consul
for i in 1 2 3; do curl -s -o /dev/null -w '%{http_code}\n' "http://localhost:$PORT/"; done
for i in 1 2 3; do curl -s -o /dev/null -w '%{http_code}\n' "http://localhost:$PORT/missing-page"; done
```

```text
PASTE OUTPUT HERE   (expect 200 200 200 404 404 404)
```

## 4. LogQL queries and results

Run in Grafana Explore (data source Loki, last 15 minutes) or with `logcli`/`curl`.

### Query 1: all access-log lines from the app

```logql
{job="nginx-app", stream="stdout"}
```

Result: PASTE: number of lines and one example line

### Query 2: only non-200 responses (the missing-path requests)

```logql
{job="nginx-app", stream="stdout"}
  | pattern `<ip> - <user> [<ts>] "<method> <path> <proto>" <status> <bytes> <_>`
  | status != ""
  | status != "200"
```

`status != ""` drops any stdout line that is not an access-log line (the pattern leaves `status` empty on those), so only real non-200 responses remain.

Result: PASTE: the lines returned (expect the three `GET /missing-page ... 404` lines)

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

Result: PASTE: the values per status, e.g. 200 = 3, 404 = 3

### Query 4 (Nomad run): logs for one allocation

```logql
{service="nginx-app", nomad_alloc_id="<alloc id from nomad job status>"}
```

Result: PASTE

## 5. Problems hit and how they were resolved

### PASTE: short title

- **Symptom:** PASTE
- **Cause:** PASTE
- **Fix:** PASTE

### PASTE: short title (add more as needed, or delete this one)

- **Symptom:** PASTE
- **Cause:** PASTE
- **Fix:** PASTE

## 6. Stopping

```sh
docker compose -f monitoring/docker-compose.yaml down      # keep stored logs
docker compose -f monitoring/docker-compose.yaml down -v   # also delete the loki-data volume
```
