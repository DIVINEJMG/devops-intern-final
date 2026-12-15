# devops-intern-final

[![ci](https://github.com/DIVINEJMG/devops-intern-final/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/DIVINEJMG/devops-intern-final/actions/workflows/ci.yml)

**Name:** Ogadinma Divine Destiny
**Submission date:** 2026-12-15
**Release:** [`v1.0.0`](https://github.com/DIVINEJMG/devops-intern-final/releases/tag/v1.0.0)

An end-to-end pipeline for a containerised NGINX site: source control on GitHub, a GitHub Actions pipeline that lints, builds, tests and publishes the image to GHCR, a Nomad job that deploys that image with a Consul health check and rolling updates, and Loki, Promtail and Grafana collecting the container's logs.

## Contents

- [Architecture](#architecture)
- [Prerequisites](#prerequisites)
- [Quick Start](#quick-start)
- [Task 1: Source control](#task-1-source-control)
- [Task 2: Linux scripting](#task-2-linux-scripting)
- [Task 3: Containerisation](#task-3-containerisation)
- [Task 4: Continuous integration](#task-4-continuous-integration)
- [Task 5: Orchestration with Nomad](#task-5-orchestration-with-nomad)
- [Task 6: Log aggregation with Grafana Loki](#task-6-log-aggregation-with-grafana-loki)
- [Optional extension: Metrics with Prometheus](#optional-extension-metrics-with-prometheus)
- [Troubleshooting](#troubleshooting)
- [Known limitations](#known-limitations)
- [Credits](#credits)

## Architecture

Each stage consumes the output of the stage before it. The commit SHA is the thread that ties them together: CI bakes it into the image as `BUILD_SHA`, tags the image with it in GHCR, Nomad deploys that exact tag, and the page and the `X-Build-SHA` header show it, so you can tell which commit is serving traffic.

```
  developer
     |  git push (feature/* -> PR -> main)
     v
+-----------+      +--------------------------------------------+      +------------------------------+
|  GitHub   | ---> |  GitHub Actions  (.github/workflows/ci.yml) | ---> |  GHCR                        |
|  source   |      |  lint -> build -> test -> publish (main)    |      |  ghcr.io/divinejmg/          |
+-----------+      +--------------------------------------------+      |  devops-intern-final:<sha>   |
                                                                        +--------------+---------------+
                                                                                       | docker pull by tag
                                                                                       v
+------------------------------+   registers service   +------------------------------------------+
|  Consul (dev agent)          | <-------------------- |  Nomad (dev agent, docker driver)        |
|  service nginx-app           |   HTTP check /healthz |  job nginx-app: 1 group, 1 task          |
|  check every 10s, timeout 2s | --------------------> |  container :8080 <- dynamic host port    |
+------------------------------+                       +--------------------+---------------------+
                                                                            | container stdout/stderr
                                                                            v
                          +-----------+    push     +--------+   query   +-----------+
                          | Promtail  | ----------> |  Loki  | <-------- |  Grafana  |
                          | docker_sd |             |  :3100 |           |  :3000    |
                          +-----------+             +--------+           +-----------+

Optional extension (metrics/), reading the same container:

  NGINX /stub_status <-- nginx-prometheus-exporter :9113 <-- Prometheus :9090 <-- Grafana :3001
                         (nginx_* metrics)                 (scrape 15s, alerts)   (committed dashboard)
```

| Path | Purpose |
| --- | --- |
| `app/` | Dockerfile, `nginx.conf` (port 8080, `/healthz`, `/stub_status`, `X-Build-SHA` header), `index.html` |
| `scripts/` | `sysinfo.sh` (host report) and `healthcheck.sh` (HTTP 200 gate used by CI) |
| `.github/workflows/ci.yml` | lint, build, test, publish |
| `nomad/nginx-app.nomad.hcl` | Nomad service job with Consul check, rolling update, restart and reschedule |
| `monitoring/` | Loki, Promtail and Grafana (Docker Compose) and their committed configs |
| `metrics/` | Optional extension: nginx-prometheus-exporter, Prometheus (with alert rules) and Grafana with a committed dashboard JSON |
| `docs/screenshots/` | Evidence referenced in this README |
| `LICENSE.web-app-gitops` | MIT licence of the vendored upstream site, kept as the licence requires |

## Prerequisites

Tested on Ubuntu 24.04 under WSL2 on Windows 11. Versions used:

| Tool | Version | Notes |
| --- | --- | --- |
| Docker Engine | PASTE: output of `docker version --format '{{.Server.Version}}'` | with the Compose v2 plugin (needed for `configs.content`, Compose 2.23.1 or newer) |
| Docker Compose | PASTE: output of `docker compose version --short` | |
| HashiCorp Nomad | 1.9.7 | `nomad version` |
| HashiCorp Consul | 1.20.5 | `consul version` |
| ShellCheck | PASTE: output of `shellcheck --version` (version line) | CI uses the version on the `ubuntu-24.04` runner |
| curl, jq | any recent | curl for `scripts/healthcheck.sh`, jq to read the Consul API |

Images pinned in this repo: `nginx:1.27.5-alpine`, `grafana/loki:3.4.2`, `grafana/promtail:3.4.2`, `grafana/grafana:11.5.2`, and for the metrics extension `nginx/nginx-prometheus-exporter:1.4.0` and `prom/prometheus:v3.2.1`.

## Quick Start

From a clean clone to a running, health-checked application:

```sh
git clone https://github.com/DIVINEJMG/devops-intern-final.git
cd devops-intern-final
docker build --build-arg BUILD_SHA="$(git rev-parse HEAD)" -t devops-intern-final:local app
docker run -d --name nginx-app -p 8080:8080 \
  --label logging=promtail --label job=nginx-app --label service=nginx-app \
  devops-intern-final:local
./scripts/healthcheck.sh http://localhost:8080
```

Open http://localhost:8080 to see the page. To run the published image under Nomad instead, see [Task 5](#task-5-orchestration-with-nomad). To stop: `docker rm -f nginx-app`.

## Task 1: Source control

- Work happened on `feature/nginx-nomad-pipeline` and was merged to `main` through a self-reviewed pull request (merge commit, so the feature commits stay in `main`'s history).
- Commit messages follow Conventional Commits (`feat:`, `fix:`, `ci:`, `docs:`, `refactor:`, `chore:`).
- The final state is tagged `v1.0.0`.
- `.gitignore` keeps IDE metadata (`.idea/`, `.vscode/`), OS files and local artefacts out of the repo.

Pull request: https://github.com/DIVINEJMG/devops-intern-final/pull/1

```text
$ git log --oneline --graph --decorate
PASTE OUTPUT HERE
```

```text
$ git tag -n
PASTE OUTPUT HERE
```

## Task 2: Linux scripting

Both scripts start with a shebang and `set -euo pipefail`, are committed executable (`git update-index --chmod=+x`), and are ShellCheck-clean.

The script bodies use POSIX `sh` syntax only (no arrays, `[[ ]]` or other bash-only features). The shebang is `#!/usr/bin/env bash` because the brief requires `set -euo pipefail`: `pipefail` only entered the POSIX standard in its 2024 edition, and dash, which is `/bin/sh` on Debian and Ubuntu 24.04, still rejects it, so a `#!/bin/sh` script would stop on its first line there. `shellcheck --shell=sh scripts/*.sh` reports only that one point (SC3040).

| Script | What it does | Exit codes |
| --- | --- | --- |
| `scripts/sysinfo.sh` | User and effective UID, hostname and kernel release, date in ISO-8601 (UTC), disk usage (`df -h`, POSIX `df -kP` fallback), memory (`free -h`, `/proc/meminfo` fallback), Docker daemon status | `0` (a report: a stopped daemon is printed, not fatal) |
| `scripts/healthcheck.sh [URL]` | Requests `URL` (default `http://localhost:8080`) with curl and asserts HTTP 200; prints the `X-Build-SHA` it saw. Timeout via `HEALTHCHECK_TIMEOUT` (default 5s) | `0` HTTP 200, `1` other status or unreachable, `2` bad URL or no curl |

```text
$ git ls-files -s scripts/
PASTE OUTPUT HERE   (both lines should start with 100755)
```

```text
$ shellcheck scripts/*.sh && echo "shellcheck: clean"
PASTE OUTPUT HERE
```

```text
$ ./scripts/sysinfo.sh
PASTE OUTPUT HERE
```

```text
$ ./scripts/healthcheck.sh; echo "exit=$?"
PASTE OUTPUT HERE

$ ./scripts/healthcheck.sh http://localhost:8080/does-not-exist; echo "exit=$?"
PASTE OUTPUT HERE

$ ./scripts/healthcheck.sh http://localhost:9999; echo "exit=$?"
PASTE OUTPUT HERE
```

## Task 3: Containerisation

`app/Dockerfile`:

- Base image pinned to `nginx:1.27.5-alpine` (an exact patch release, never `latest`).
- Replaces the stock config with `app/nginx.conf`: listens on **8080**, serves the static site, and answers `GET /healthz` with `200 ok` (not access-logged, so 10-second probes don't flood Loki), and serves `/stub_status` to private addresses for the [metrics extension](#optional-extension-metrics-with-prometheus).
- Runs as the unprivileged `nginx` user (uid 101) from the base image. The pid file and temp paths live in `/tmp/nginx`, which is the only place it writes.
- `ARG BUILD_SHA` is stamped into `index.html` and into an `X-Build-SHA` response header at build time.
- `EXPOSE 8080` and a `HEALTHCHECK` that calls `/healthz` with busybox `wget` (no extra packages, so the image stays small).
- `NGINX_ENTRYPOINT_QUIET_LOGS=1` silences the base image's start-up messages, so stdout carries only the access log that Loki queries parse.
- `worker_processes 2` instead of `auto`: inside a container `auto` counts every host CPU, which is far more workers than the 100 MHz Nomad gives the task.

Build and run:

```sh
docker build --build-arg BUILD_SHA="$(git rev-parse HEAD)" -t devops-intern-final:local app
docker run -d --name nginx-app -p 8080:8080 devops-intern-final:local
```

```text
$ docker images devops-intern-final:local
PASTE OUTPUT HERE   (SIZE must be under 60MB)
```

```text
$ docker inspect --format '{{.Config.User}} {{.State.Health.Status}}' nginx-app
PASTE OUTPUT HERE   (expect: nginx healthy)
```

```text
$ curl -i http://localhost:8080/
PASTE OUTPUT HERE
```

```text
$ curl -i http://localhost:8080/healthz
PASTE OUTPUT HERE
```

![The page served by the container, showing name, date and build SHA](docs/screenshots/app-page.png)

## Task 4: Continuous integration

`.github/workflows/ci.yml` runs on every push and pull request to `main`:

| Job | Needs | What it does |
| --- | --- | --- |
| `lint` | | `shellcheck scripts/*.sh`; hadolint on `app/Dockerfile` (fails on warnings); also checks both Compose files, the Prometheus config and alert rules (`promtool`) and the Grafana dashboard JSON |
| `build` | lint | Buildx builds `app/` with `BUILD_SHA=${{ github.sha }}` and saves the image as an artifact, so later jobs test and publish the same bytes |
| `test` | build | Loads the image, checks it is under 60 MB, starts it, waits for Docker to report `healthy`, runs `scripts/healthcheck.sh` on `/` and `/healthz`, checks the page and `X-Build-SHA` header carry the commit SHA, checks `/stub_status` serves counters for the metrics exporter, and checks `healthcheck.sh` rejects a 404. Any failure fails the job |
| `publish` | test | Push to `main` only: logs in to `ghcr.io` with `GITHUB_TOKEN` and copies the tested image tar with `skopeo` to `ghcr.io/divinejmg/devops-intern-final:<commit-sha>` and `:latest`, so the published bytes are the ones the test job ran |

Security choices:

- Workflow-level `permissions: contents: read`; only `publish` adds `packages: write`.
- Superseded runs are cancelled on pull requests only, so every commit on `main` finishes and gets its SHA tag in GHCR.
- Registry login uses the short-lived `GITHUB_TOKEN`; no secrets are stored in the repo.
- Third-party actions are pinned to a major version (`actions/checkout@v4`, `docker/build-push-action@v6`) or an exact release (`hadolint/hadolint-action@v3.1.0`), as the brief allows. Commit-SHA pins would be stricter; see [Known limitations](#known-limitations).
- Deployments use the commit-SHA tag. `latest` is published for convenience only.

Evidence:

- Green run on `main`: https://github.com/DIVINEJMG/devops-intern-final/actions/runs/49439076992
- Package: https://github.com/DIVINEJMG/devops-intern-final/pkgs/container/devops-intern-final

![All four CI jobs green on main](docs/screenshots/ci-green.png)

![Image tags in GHCR](docs/screenshots/ghcr-package.png)

## Task 5: Orchestration with Nomad

`nomad/nginx-app.nomad.hcl`:

- `type = "service"`, one group (`web`), one task (`nginx`), `docker` driver.
- Image `${var.image_repo}:${var.image_tag}`. `image_tag` has **no default**, so every deploy names a commit SHA that CI pushed.
- Resources: **100 MHz CPU, 64 MB memory**, as the brief asks. NGINX serving one static page idles at a few MB, so 64 MB is ample. PASTE: if you changed these, say why.
- Dynamic host port, named `http`, mapped to container port 8080.
- Consul service `nginx-app` with an HTTP check on `/healthz` every `10s`, timeout `2s`.
- `update`: `max_parallel = 1`, `min_healthy_time = "10s"`, `healthy_deadline = "2m"`, `auto_revert = true`, health judged by the Consul check.
- `restart`: 3 attempts in 5 minutes, 15s apart, then `mode = "fail"` hands over to `reschedule`: 5 attempts per hour, exponential back-off from 30s up to 5m.
- Docker labels `logging`, `job`, `service` and `nomad_alloc_id` let Promtail label the logs (Task 6).

Start the agents (dev mode, each in its own terminal), then deploy the SHA that CI published:

```sh
consul agent -dev
sudo nomad agent -dev
export TAG="$(git rev-parse HEAD)"    # a commit whose CI publish job succeeded
nomad job validate -var "image_tag=$TAG" nomad/nginx-app.nomad.hcl
nomad job plan     -var "image_tag=$TAG" nomad/nginx-app.nomad.hcl
nomad job run      -var "image_tag=$TAG" nomad/nginx-app.nomad.hcl
nomad job status nginx-app
```

```text
$ nomad job validate -var "image_tag=$TAG" nomad/nginx-app.nomad.hcl
PASTE OUTPUT HERE
```

```text
$ nomad job plan -var "image_tag=$TAG" nomad/nginx-app.nomad.hcl
PASTE OUTPUT HERE
```

```text
$ nomad job run -var "image_tag=$TAG" nomad/nginx-app.nomad.hcl
PASTE OUTPUT HERE
```

```text
$ nomad job status nginx-app
PASTE OUTPUT HERE   (allocation running, deployment "successful", Healthy = 1)
```

Find the port Nomad picked and check the app through it:

```text
$ curl -s http://127.0.0.1:8500/v1/health/service/nginx-app?passing | jq -r '.[0].Service.Port'
PASTE OUTPUT HERE

$ ./scripts/healthcheck.sh "http://127.0.0.1:<port>/healthz"
PASTE OUTPUT HERE
```

![Nomad UI: nginx-app allocation healthy](docs/screenshots/nomad-job-healthy.png)

![Consul UI: nginx-app health check passing](docs/screenshots/consul-service-passing.png)

## Task 6: Log aggregation with Grafana Loki

`monitoring/docker-compose.yaml` runs Loki, Promtail and Grafana with the committed configs `loki-config.yaml` and `promtail-config.yaml`; Grafana gets Loki as its default data source from an inline provisioning file. Promtail discovers containers through the Docker socket, keeps only those labelled `logging=promtail`, and applies these labels:

| Label | Source |
| --- | --- |
| `job` | Docker label `job` (`${NOMAD_JOB_NAME}` under Nomad) |
| `container` | Docker container name |
| `service` | Docker label `service` (same as the Consul service) |
| `nomad_alloc_id` | Docker label set from `${NOMAD_ALLOC_ID}` |
| `stream` | `stdout` (access log) or `stderr` (error log) |

```sh
docker compose -f monitoring/docker-compose.yaml up -d
```

The query that isolates NGINX access-log lines with a non-200 status, after requesting a missing path:

```logql
{job="nginx-app", stream="stdout"}
  | pattern `<ip> - <user> [<ts>] "<method> <path> <proto>" <status> <bytes> <_>`
  | status != ""
  | status != "200"
```

`status != ""` drops stdout lines that are not access-log lines, since the pattern leaves `status` empty on them.

Full setup notes, every query and its results, and the problems hit are in [monitoring/loki_setup.md](monitoring/loki_setup.md).

![Grafana Explore: non-200 NGINX access logs from Loki](docs/screenshots/grafana-explore-loki.png)

## Optional extension: Metrics with Prometheus

All of it lives in `metrics/`. Logs (Task 6) say what happened to each request; metrics say how much traffic the app is handling right now, cheaply enough to graph and alert on.

| File | Purpose |
| --- | --- |
| `app/nginx.conf` | `location = /stub_status`: NGINX's built-in counters (active connections, accepted, handled, requests, reading/writing/waiting). Not access-logged, and limited to loopback and private addresses; anything else gets `403` |
| `metrics/docker-compose.yaml` | `nginx/nginx-prometheus-exporter:1.4.0`, `prom/prometheus:v3.2.1`, `grafana/grafana:11.5.2` |
| `metrics/prometheus.yml` | Scrapes the exporter (`job="nginx-exporter"`, label `service="nginx-app"`) and Prometheus itself every 15s |
| `metrics/alert-rules.yml` | `NginxDown` (`nginx_up == 0`), `NginxExporterDown`, `NginxDroppedConnections` (accepted minus handled above 0) |
| `metrics/grafana/provisioning/` | Prometheus data source (fixed uid `prometheus`) and a dashboard provider |
| `metrics/grafana/dashboards/nginx-overview.json` | The committed dashboard: up/down, requests per second, active connections, dropped connections, connection states, accepted vs handled |

How the pieces connect: the exporter calls `/stub_status` on each Prometheus scrape and turns the text into `nginx_*` metrics on `:9113`; Prometheus stores them and evaluates the alert rules; Grafana reads Prometheus and is provisioned with the dashboard on start-up, so nothing is clicked together by hand.

Design choices:

- **Host networking, 127.0.0.1 only.** Nomad dev mode publishes the app's dynamic port on 127.0.0.1, which a container on a Docker bridge network cannot reach. All three services therefore use `network_mode: host` and bind to 127.0.0.1, so nothing is exposed beyond the machine.
- **Grafana on 3001**, so it runs next to the Loki Grafana on 3000.
- **The exporter's target is a variable**, `NGINX_STATUS_URL`, defaulting to the Quick Start container on port 8080.
- **The request counter includes health probes.** Docker's healthcheck and Consul's check each call `/healthz` every 10s, so an idle app shows about 0.1-0.2 requests per second. That is expected, not stray traffic.
- **CI checks the extension too**: `/stub_status` in the test job, and both Compose files, `promtool check config` and the dashboard JSON in the lint job.

Run it against the Nomad allocation from Task 5 (or skip the `export` to use the Quick Start container on 8080):

```sh
PORT=$(curl -s "http://127.0.0.1:8500/v1/health/service/nginx-app?passing" | jq -r '.[0].Service.Port')
export NGINX_STATUS_URL="http://127.0.0.1:$PORT/stub_status"
docker compose -f metrics/docker-compose.yaml up -d
for i in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/"; done
```

```text
$ curl -s "http://127.0.0.1:$PORT/stub_status"
PASTE OUTPUT HERE
```

```text
$ curl -s http://127.0.0.1:9113/metrics | grep '^nginx_'
PASTE OUTPUT HERE
```

```text
$ curl -s http://127.0.0.1:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job) \(.health)"'
PASTE OUTPUT HERE   (expect: nginx-exporter up, prometheus up)
```

```text
$ curl -s 'http://127.0.0.1:9090/api/v1/query' --data-urlencode 'query=sum(rate(nginx_http_requests_total[1m]))' | jq -r '.data.result[0].value[1]'
PASTE OUTPUT HERE
```

![Prometheus targets: nginx-exporter and prometheus up](docs/screenshots/prometheus-targets.png)

![Grafana NGINX overview dashboard after generating traffic](docs/screenshots/grafana-nginx-dashboard.png)

To stop: `docker compose -f metrics/docker-compose.yaml down` (add `-v` to delete the stored metrics).

## Troubleshooting

Failures actually hit while building and running this project.

### 1. CI publish to GHCR failed with `unknown blob`

- **Symptom:** after PR #1 was merged, the `publish` job on `main` failed in the "Tag and push" step ([run](https://github.com/DIVINEJMG/devops-intern-final/actions/runs/49436511679)). Lint, build and test were green. The log showed four layers `Pushed`, then:

  ```text
  The push refers to repository [ghcr.io/divinejmg/devops-intern-final]
  ...
  5b7b85612bfc: Pushed
  unknown blob
  Error: Process completed with exit code 1.
  ```

- **Cause:** the job loaded the image tar from the build job with `docker load` and re-pushed it with `docker push`. Login and the `packages: write` permission worked (layers were uploaded), but the push of the re-loaded image failed on the registry side with `unknown blob`, so the problem was the load-and-push path, not authentication.
- **Fix:** the publish job now copies the tested tar straight to GHCR with `skopeo copy docker-archive:image.tar docker://ghcr.io/divinejmg/devops-intern-final:<sha>`, then copies that tag to `latest`. Docker is no longer in the publish path, and the published image is still byte-for-byte the one the test job ran. Fixed in the `fix(ci): ...` commit, merged through [PR #2](https://github.com/DIVINEJMG/devops-intern-final/pull/2); the next run on `main` published both tags ([run](https://github.com/DIVINEJMG/devops-intern-final/actions/runs/49439076992)).

### 2. PASTE: short title

- **Symptom:** PASTE
- **Cause:** PASTE
- **Fix:** PASTE

### 3. PASTE: short title

- **Symptom:** PASTE
- **Cause:** PASTE
- **Fix:** PASTE

## Known limitations

What is not production-ready, and what I would change with more time:

- **Single node in dev mode.** Nomad and Consul run as `-dev` agents: in-memory state, no servers quorum, no TLS or ACLs. Production needs 3 or 5 servers per cluster, mTLS, ACLs and gossip encryption.
- **No secrets management or private registry auth.** The GHCR package is public so Nomad can pull without credentials. A private image would need registry auth from Vault or Nomad Variables.
- **`latest` is still pushed.** It is never used for deployment, but it is mutable. I would drop it and add semver tags from git tags.
- **No image scanning, SBOM or signing.** I would add Trivy or Grype in CI, generate an SBOM and sign images with cosign, and have Nomad verify them. The pinned versions (`nginx:1.27.5-alpine` and the Grafana images) are not the newest releases, so a scanner would likely report CVEs that a version bump fixes; Renovate or Dependabot would keep the pins current.
- **Actions are pinned by tag, not commit SHA.** A tag such as `@v4` can be moved by the action's owner. Pinning each action to a full commit SHA (with the version in a comment) would close that supply-chain gap.
- **Promtail is deprecated.** Grafana has replaced Promtail with Grafana Alloy and Promtail no longer receives updates. It is used here because its config is short and widely documented; a real setup should use Alloy.
- **Logging stack is local-only.** Loki stores data on a local Docker volume in single-binary mode, Grafana allows anonymous admin, and Promtail keeps its read position in `/tmp`, so a restart can re-ship or skip lines. Production would use object storage (S3, GCS), real Grafana auth and a persisted read position.
- **Metrics are basic and alerts go nowhere.** `stub_status` has no per-status or latency figures, so 5xx rates and response times still come from the Loki logs. The alert rules are evaluated but there is no Alertmanager to notify anyone, and Prometheus finds the exporter from a fixed address instead of through Consul. With more time: Alertmanager, Consul service discovery for the exporter (run as a sidecar task), and the NGINX Plus API or log-derived metrics for status codes and latency.
- **`/stub_status` is protected by IP only.** The allow list (loopback and private ranges) keeps it off the public internet but not away from other hosts on the same private network.
- **Plain HTTP.** No TLS in front of NGINX and no ingress or load balancer in front of the dynamic port; Fabio or Traefik reading Consul would fix that.
- **Metrics stack needs a Linux Docker Engine.** `metrics/` uses host networking, which Docker Engine on Linux (including inside WSL2) supports; Docker Desktop only supports it in recent versions with a setting switched on.

## Credits

The starting point was the static NGINX site in [aelmizeb/web-app-gitops](https://github.com/aelmizeb/web-app-gitops) (MIT licence), vendored in the first app commit. Its Kubernetes and Argo CD manifests were replaced with the Nomad job in `nomad/`, and its Dockerfile, config and page were rewritten as described above. Its copyright and MIT licence notice are kept, unchanged, in [`LICENSE.web-app-gitops`](LICENSE.web-app-gitops).
