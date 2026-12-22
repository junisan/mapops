# 📈 Monitoring (optional)

Alert rules, probes and a dashboard to plug MapOps into **your own Prometheus**. Nothing here is needed to run the services, and `mapops.sh` does not start any of it.

| File | What it is |
|---|---|
| `mapops.rules.yml` | Alert rules |
| `blackbox.yml` | `blackbox_exporter` modules: they check the answer, not only the 200 |
| `prometheus.example.yml` | Example job with the probes |
| `grafana-dashboard.json` | Grafana dashboard |
| `docker-compose.yml` | A small, hardened `blackbox_exporter`, if you do not have one |
| `mapops.rules.test.yml` | Unit tests of the rules |

## Setup

**1. blackbox_exporter.** It makes the queries, so it has to be on the `mapops` docker network.

*You do not have one:* start this one. It publishes no port and does not start without a password. Create the password, which never appears on the screen or in your shell history:

```sh
cd monitoring
(umask 077; openssl rand -hex 32 > blackbox_password)
(umask 077; printf 'basic_auth_users:\n  prometheus: %s\n' \
  "$(docker run --rm -i httpd:2-alpine htpasswd -niB prometheus < blackbox_password | cut -d: -f2)" > web.yml)
sudo chown 65534:65534 web.yml blackbox_password
sudo chmod 400 web.yml blackbox_password
```

`web.yml` (the hash) is for `blackbox_exporter`. `blackbox_password` is for Prometheus: move it next to your `prometheus.yml`. Both are gitignored. 65534 is the user of this `blackbox_exporter` and of the official Prometheus image; if your Prometheus runs as another user, make that one the owner of `blackbox_password`.

```sh
docker compose up -d
docker network connect mapops-monitoring <your-prometheus-container>
```

`docker network connect` is lost when the container is recreated: declare `mapops-monitoring` as an external network in the compose file of your Prometheus to make it permanent. Prometheus itself does not need to join `mapops`.

*You already have one:* copy the modules of `blackbox.yml` into its configuration, reload it and join it to `mapops`. Read [Security](#-security) first, above all if it has no password.

**2. Prometheus.** Copy `mapops.rules.yml` next to your `prometheus.yml`, and the `rule_files` entry and the job of `prometheus.example.yml` into it. Then:

- **Change the sample queries.** They are in Andorra: use names and coordinates inside your own map, or the probes will always fail.
- Delete the targets of the services your `MAPOPS_MODE` does not run.
- Set `password_file` to where you put `blackbox_password` (by default, next to `prometheus.yml`).
- Point `replacement` at your `blackbox_exporter` if it is not the one from here.
- Keep the job name `mapops` and the labels `service` and `probe`: the rules and the dashboard use them.
- Uncomment the long route only if you raised `maximum_distance` in `ors-config.yml`.

**3. Grafana.** *Dashboards → New → Import*, upload `grafana-dashboard.json` and choose your Prometheus at the top.

**4. Metrics of `mapops.sh` (recommended).** They silence the service alerts during an import and warn about failed or stuck operations and old maps. You need a `node_exporter`.

Create a directory only for them. It must belong to the user that runs `mapops.sh` (root, if you run it with `sudo`) and nobody else may write in it:

```sh
# If you run sudo ./mapops.sh
sudo install -d -o root -g root -m 755 /var/lib/mapops-metrics
```

```sh
# If you run it without sudo
sudo install -d -o "$(id -un)" -g "$(id -gn)" -m 755 /var/lib/mapops-metrics
```

Otherwise `mapops.sh` warns and writes no metrics: whoever controls that directory could trick root into overwriting other files. Set it in `.env`:

```sh
MAPOPS_METRICS_DIR=/var/lib/mapops-metrics
```

And add it to `node_exporter`, which only reads it. The option can be repeated, so an existing textfile directory stays as it is:

```sh
--collector.textfile.directory=/var/lib/mapops-metrics
```

If `node_exporter` runs in a container, mount the directory read-only: `/var/lib/mapops-metrics:/var/lib/mapops-metrics:ro`.

Without them the service alerts also fire during an import: silence them in Alertmanager first.

**5. Memory (optional).** The memory alert and the container panels use the metrics of cAdvisor, if your Prometheus already has them.

## 🔒 Security

- **`blackbox_exporter` is a request proxy.** Whoever reaches port 9115 can make it request any address *it* can reach, on every network it is joined to, and learn whether it answers. Never publish that port, and do not join it to networks it does not need.
- Every container on `mapops` can reach it, so the one here always asks for a password, and refuses to start if `web.yml` is missing, unreadable or has no hash. If you use your own, give it a password too (`--web.config.file`), or accept that any of those containers can use it.
- The password travels unencrypted between Prometheus and `blackbox_exporter`: keep both on the same host.
- `web.yml` belongs to uid 65534 with mode 400, so nobody else can read it, but you need `sudo` to edit it. Without `sudo`, `chmod 644 web.yml` also works: any user of the host can then read the hash, which is useless against a random password like the one above, but not against a short one. Never do that with `blackbox_password`: that is the password itself.
- Do not publish the ports of Prometheus or `node_exporter` to the Internet either: they describe your server in detail.

## 🚨 Alerts

Thresholds are plain numbers in `mapops.rules.yml`, marked with `THRESHOLD`. To see which probe fails, use the dashboard or query `probe_success{job="mapops"}`.

| Alert | Meaning | What to do |
|---|---|---|
| `MapopsServiceDown` (critical) | For 5 minutes, a service has not answered or has answered something wrong or empty | `./mapops.sh status` and `docker logs <service>`. If only `search`, `reverse` or `route` fail and it is a new installation, the sample query is probably outside your map |
| `MapopsServiceUnstable` (critical) | In the last 30 minutes a service has failed over 20 % of the queries of one probe, going down and up: it restarts in a loop, or answers only now and then | `docker ps` (look at the uptime) and `docker logs <service>`: usually out of memory, or queries that time out on a busy disk |
| `MapopsLongRouteRejected` (warning) | ORS calculates short routes but not the long one | Check `maximum_distance` in `ors-config.yml` and restart ORS: without it, the limit is 100 km |
| `MapopsSlow` (warning) | The median of a probe over 15 minutes is above 3 s | Look for memory pressure or a busy disk on the host. Probes repeat the same query, so users notice it more |
| `MapopsMemoryHigh` (warning) | ORS has used over 90 % of its memory limit for 30 minutes | Raise `ORS_XMX` and `ORS_MEM_LIMIT` together in `.env` and run `./mapops.sh up`, or use a smaller map or fewer profiles |
| `MapopsOperationFailed` (critical) | The last run of that operation failed | Read its output, fix the cause and run it again. It clears when that operation succeeds. `import`, `update` and `restore` all replace the data, so a later success of any of them clears the others. Answering no to the confirmation does not count as a failure; interrupting with Ctrl-C does |
| `MapopsOperationStuck` (critical) | An operation has run for over 48 h (`import`, `update`) or 12 h (`fetch`, `pack`, `restore`) | If it is still working, raise the threshold. If it was killed, check `./mapops.sh status` and run it again |
| `MapopsMapStale` (warning) | The imported map is over 45 days old | Check that your scheduled update runs. Raise the threshold, or delete the rule, if you do not update on purpose. Bundles made by older versions do not say the date of their map: after restoring one, this alert stays quiet until the next import |
| `MapopsProbesBroken` (warning) | Prometheus cannot run the probes: the state of the services is **unknown** | Check `blackbox_exporter`, its password and that it has the `mapops_` modules |
| `MapopsProbesMissing` (warning) | Prometheus has no job called `mapops` | Review step 2 |

**Maintenance window.** While `import`, `update`, `pack` or `restore` run, the alerts about the services stay quiet. A killed operation cannot silence them forever: when it is considered stuck, they work again.

**Several installations** (a builder and a serving node) in one Prometheus: give the probes, the `node_exporter` and the cAdvisor of each one the same `mapops_node` label. Otherwise, an import on one silences the alerts of both.

## Checks

```sh
cd monitoring
promtool() { docker run --rm --network none -v "$PWD:/m:ro" -w /m --entrypoint promtool prom/prometheus:v3.17.0 "$@"; }
promtool check rules --lint=all --lint-fatal mapops.rules.yml
promtool check config prometheus.example.yml
promtool test rules mapops.rules.test.yml
docker run --rm --network none --user 65534 -v "$PWD:/m:ro" prom/blackbox-exporter:v0.30.0 --config.file=/m/blackbox.yml --config.check
```
