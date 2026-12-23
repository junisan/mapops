# 📍 MapOps

[![CI](https://github.com/junisan/mapops/actions/workflows/ci.yml/badge.svg)](https://github.com/junisan/mapops/actions/workflows/ci.yml)

**MapOps** is a production-ready, self-hosted geospatial services stack. It includes the following components:

-   **Nominatim** – Forward and reverse geocoding service.
-   **Photon** – Search-as-you-type geocoder built on top of Nominatim data.
-   **OpenRouteService (ORS)** – Routing and navigation service.

This repository contains everything needed to import, initialise and run these services from `.osm.pbf` files. All three services share the same map (`maps/map.osm.pbf`) to keep them spatially consistent.

**Requirements:** Docker with Compose v2 (`docker compose`), `bash`, `curl`, and `flock` (any Linux) or `perl` (macOS). For disk, count on about 50 times the size of the `.osm.pbf` for the whole stack, preferably on an SSD.

---
## ⚙️ 0. Initial setup

Clone the repository, on the disk that will hold the data, and run everything from its directory.

**1. Password.** Create `importer/vars.env` with a random password for the Nominatim database. It must be the same in `NOMINATIM_PASSWORD` and `DB_PASSWORD`, and this does it for you:

```sh
sed "s/CHANGE_ME/$(openssl rand -hex 16)/" importer/vars.env.example > importer/vars.env
chmod 600 importer/vars.env
```

The file is gitignored: never commit it. If the host has less than 32GB of RAM, uncomment its memory settings too.

**2. ORS configuration.** Start from the minimal one (car routing):

```sh
cp ors/config/ors-config.min.yml ors/config/ors-config.yml
```

**3. Directory owners.** Photon runs as `PHOTON_UID:PHOTON_GID` (1000:1000 by default) and ORS always as 1000:1000:

```sh
sudo chown -R 1000:1000 photon-data ors/graphs ors/elevation_cache ors/logs
```

Nominatim sets the owner of `nominatim-data` by itself; leave that directory alone.

**4. Mode (optional).** Not every installation needs all three services. Choose with `MAPOPS_MODE` in a `.env` file next to `docker-compose.yml`:

| Mode | Services | Typical use |
|---|---|---|
| `full` (default) | Nominatim + Photon + ORS | The whole stack |
| `geocoding` | Nominatim + Photon | Full geocoding, no routing |
| `photon` | Photon only | Lightweight geocoding and autocomplete. Nominatim is only used to import, and its data **is destroyed after each import**, once Photon is ready |
| `ors` | ORS only | Routing only |

To change the mode later, run `./mapops.sh down` first, and `import` afterwards if the new mode needs data you do not have.

> If your user needs `sudo` for docker, run `mapops.sh` always with `sudo`, not only sometimes: its files belong to whoever ran it first.

## 🗺️ 1. Load a map

`mapops.sh` downloads [Geofabrik](https://download.geofabrik.de/) extracts, verifies their md5 and, when you name several regions, merges them into a single map at `maps/map.osm.pbf`, shared by all the services:

```sh
./mapops.sh fetch europe/andorra                          # tiny: ideal for a first try
./mapops.sh fetch europe/spain                            # one country
./mapops.sh fetch spain-full                              # alias: Spain + Canary Islands
./mapops.sh fetch europe/spain/madrid europe/spain/castilla-la-mancha   # individual regions
./mapops.sh fetch europe/spain africa/canary-islands europe/andorra     # any combination
```

Any Geofabrik extract path works (continent, country or sub-region). The regions and the date are saved in `maps/manifest.txt`.

> Merged extracts must be from the same day, because they overlap at borders: name them all in a single `fetch`.

You can also place any `.osm.pbf` by hand (for example a [BBBike](https://extract.bbbike.org/) custom extract). The name must be exactly `maps/map.osm.pbf`.

**A different map for ORS (optional).** `./mapops.sh fetch --ors <region...>` builds an independent `maps/ors.osm.pbf`. To use it, point `source_file` in `ors-config.yml` at `/home/ors/files/ors.osm.pbf`. Useful when you want, say, mainland-only routing but geocoding with islands.

## 🚀 2. Import and start

```sh
./mapops.sh import
```

That is all: it checks the configuration, the map and the disk space before touching anything, imports Nominatim and then Photon, builds the ORS graphs, and leaves the services running. It takes minutes for a small region, and hours or days for a large country or a continent. Over SSH, run it inside `tmux` or `screen`: closing the session interrupts it.

> **It is a maintenance window.** An import wipes the current data. Nominatim and Photon are down until theirs is ready; ORS keeps serving the old graphs until its turn comes at the end. `-y` skips the confirmation.

Check the result, with places and coordinates that are inside your map:

```sh
curl "http://localhost:17070/search?q=Madrid&format=json"   # Nominatim
curl "http://localhost:17071/api?q=Gran+Via"                # Photon
curl "http://localhost:17072/ors/v2/health"                 # ORS: "status":"ready"
curl -X POST "http://localhost:17072/ors/v2/directions/driving-car" \
  -H "Content-Type: application/json" \
  -d '{
    "coordinates": [
      [-5.512451, 40.352344],
      [-4.683147, 40.647345]
    ],
    "instructions": true,
    "language": "es",
    "units": "km"
  }'
```

### All the commands

| Command | What it does |
|---|---|
| `fetch [--ors] <region...>` | Download the map. The services are not touched |
| `import [-y]` | Reimport everything in the mode from the maps in `maps/` |
| `import --ors-only [-y]` | Rebuild only the ORS graphs, for example after changing `ors-config.yml` or upgrading ORS. Nominatim and Photon keep running |
| `update [-y] [region...]` | `fetch` + `import`. Without regions, it repeats those of the last `fetch` |
| `up` | Create or update the containers and start them. It leaves out, with an error, any service whose data cannot be used, and ORS if `ors-config.yml` is missing |
| `down` | Stop the three services and remove their containers. **The data stays** |
| `status` | Containers, data sizes, maps, and interrupted operations |
| `warm` | Load the geocoding data into memory (see [Performance](#-performance)) |
| `pack [dir]`, `restore <dir> [-y]` | Save and recover the data (see [below](#-builder-node-and-serving-node-pack--restore)) |
| `help` | The built-in help |

To keep a service down use `down`, not `docker stop`: the restart policy is `always`, so stopped containers come back when docker or the host restarts.

## 🌍 3. The services

**Nominatim** resolves a name or address into coordinates (geocoding) and the other way around (reverse geocoding). It is the de-facto standard of OpenStreetMap: precise and well structured, but heavier, and without autocompletion.

**Photon** fills that gap: less precise, but extremely fast and with search-as-you-type. It imports its data from the Nominatim database. A complete system can autocomplete with Photon and ask Nominatim once the user finishes typing. The languages it indexes are in `PHOTON_LANGUAGES`, in `importer/vars.env`.

**ORS** calculates routes. `ors/config/example-ors-config.yml` lists all its options. Two worth knowing: each profile you enable (car, bike, walking…) needs its own graph, and routes are limited to 100 km unless you raise `maximum_distance`. The first needs `./mapops.sh import --ors-only`; for the second, `docker restart ors` is enough.

### Ports and access from other applications

| Service | On the host | In the `mapops` docker network |
|---|---|---|
| Nominatim | `127.0.0.1:17070` | `http://nominatim:8080` |
| Photon | `127.0.0.1:17071` | `http://photon:2322` |
| ORS | `127.0.0.1:17072` | `http://ors:8082` |

Other containers should join the network, which `mapops.sh` creates when missing:

```yaml
services:
  my-app:
    networks: [default, mapops]
networks:
  mapops:
    external: true
```

The host ports are for a proxy on the same host and for troubleshooting. Nominatim's Postgres and the JMX port of ORS only listen inside their own containers: neither the host nor the shared network can reach them.

### Settings (`.env`)

All optional. Variables of the environment win over `.env`. Run `./mapops.sh up` to apply changes to ports, users or memory.

| Variable | Default | Purpose |
|---|---|---|
| `MAPOPS_MODE` | `full` | Services to run: `full`, `geocoding`, `photon` or `ors` |
| `NOMINATIM_PORT`, `PHOTON_PORT`, `ORS_PORT` | `17070`, `17071`, `17072` | Host ports, always on `127.0.0.1` |
| `PHOTON_UID`, `PHOTON_GID` | `1000`, `1000` | User that runs Photon and owns `photon-data` |
| `PHOTON_XMX` | `2g` | Java memory of Photon when serving. For the import, set it in `importer/vars.env` |
| `POSTGRES_SHARED_BUFFERS` | `2GB` (image) | Nominatim's own cache when serving. For the import, set it in `importer/vars.env` |
| `POSTGRES_EFFECTIVE_CACHE_SIZE` | `24GB` (image) | Hint for the query planner, it takes no memory: about 3/4 of the RAM, less if other things use it |
| `ORS_XMS`, `ORS_XMX` | `1g`, `8g` | Java memory of ORS: initial and maximum |
| `ORS_MEM_LIMIT` | `10g` | Limit of the ORS container: `ORS_XMX` plus about 2g |
| `NOMINATIM_CPUS`, `PHOTON_CPUS`, `ORS_CPUS` | `0` (no limit) | Processor cores that each service may use, such as `2` or `1.5`: a flood of requests then slows down that service, not the whole host. The one of ORS also applies while it builds its graphs |
| `MAPOPS_WARM_LIMIT_MB` | 3/4 of the available memory | How much `warm` may load; `0` disables it |
| `MAPOPS_METRICS_DIR` | unset | Write metrics there. The directory must belong to the user that runs `mapops.sh`, and nobody else may write in it (see [monitoring](./monitoring/README.md)) |
| `MAPOPS_BUILD` | `0` | `1` builds the Photon image from `importer/` instead of pulling it |
| `MAPOPS_ORS_TIMEOUT` | `172800` | Seconds to wait for the ORS graphs |
| `MAPOPS_READY_TIMEOUT` | `1800` | Seconds to wait for each service after an import or a restore |
| `MAPOPS_SKIP_DISK_CHECK` | `0` | `1` skips the estimates of free space |
| `MAPOPS_ALLOW_IMAGE_MISMATCH` | `0` | `1` accepts data made with another version, or an unknown one, in `restore`, `up` and `pack`. ORS **deletes** graphs that it cannot read: use it for a single command, never in `.env` |

For anything else, use a `docker-compose.override.yml`. Overrides are respected, but if you move the data of Nominatim or Photon, make the same change in `importer/docker-compose.override.yml`.

## 📱 Web app

`web/` is a small app to use the three services from a browser, above all from a phone: search with Photon and Nominatim and compare them, tap the map to see what is there, and calculate routes, reachable areas and distance matrices. It also shows each request with its answer, ready to edit, send again or copy as `curl`. It is static and already compiled, in `web/dist/`: no container, no Node on the server.

**Serve it** from the same site as the APIs, as `nginx.example.conf` does. Copy the compiled files to a directory of their own that nginx can read:

```sh
sudo sh -c 'umask 022; mkdir -p /srv/www/mapops-web'
sudo rsync -rtp --chmod=D755,F644 web/dist/ /srv/www/mapops-web/
```

- To update them, repeat the second command with `--exclude=/config.json`, which keeps your settings. The old files that stay in `assets/` do no harm. Think twice before adding `--delete`: with a wrong destination, such as `/srv/www/`, it deletes the other sites there.
- `umask` and `-p --chmod` matter if your system creates private files (umask 077): without them nginx could not read the copies. Its user (`www-data` or `nginx`) also has to be able to enter every directory above them. That is why it is better to copy the files than to serve them from the checkout: do not loosen the permissions of a home directory for this.
- To serve it under a path such as `/map/`, follow the comment in the nginx example. The slash at the end of both `location` and `alias` is a matter of security: without the first one, nginx also gives out what is beside the directory.

> **The app has no login.** It is as open as the site that serves it, and so are the APIs behind it. The nginx example only lets in private address ranges, and that list covers the app too.

**Settings (optional)**, in the `config.json` next to `index.html`; reload the page to apply them. If a value is not valid, the app ignores it and says so in *Services* (the button on the map). If the whole file cannot be read, there is no background map either.

| Key | Purpose |
|---|---|
| `api.ors`, `api.nominatim`, `api.photon` | Path of each API on this same site |
| `tiles.url`, `tiles.maxZoom` | Server of the background map, with `{z}`, `{x}` and `{y}` (and `{s}` or `{r}` if it uses them): HTTPS, or a path of this site |
| `tiles.attribution`, `tiles.attributionUrl` | The credit that server requires: plain text, and its link |
| `tiles` | `null` for no background map |
| `view` | Where the map starts the first time, such as `{"lat": 42.5, "lon": 1.5, "zoom": 11}` |

With another tile server, change its address in the `Content-Security-Policy` of nginx too, or the browser will block it.

**Privacy.** The background map comes from OpenStreetMap: its servers see the visitor's IP address, the address of your site (without the path) and the area on screen. They do not see searches, routes or anything else that goes to the APIs. Their [usage policy](https://operations.osmfoundation.org/policies/tiles/) is meant for light use; for more, or to keep that traffic at home, use another server or none. There are no cookies or statistics: the browser only keeps the last map view, the geocoder and the profile. "My location" needs HTTPS (or localhost).

**Browsers:** Safari or iOS 16, Chrome 108, Firefox 115, or later.

**Change it.** With Node 24, in `web/`: `npm ci --ignore-scripts`, then `npm run dev` to try it against the services of this machine, and `npm run check`, `npm test` and `npm run build`. Commit `web/dist` together with the sources: CI compiles them again and fails if the result is not identical.

## 🔒 Security

- **The services have no authentication.** Never expose their ports directly, neither to the Internet nor to a network you do not trust. They are published on `127.0.0.1` only: keep it that way.
- **The `mapops` network is a circle of trust.** Any container in it can use the three APIs without the limits of the proxy. Join only the applications that need them, and on a shared host set `NOMINATIM_CPUS`, `PHOTON_CPUS` and `ORS_CPUS` in `.env`.
- **To give access from outside the host, use a proxy.** `nginx.example.conf` has TLS, rate limits, and only these ORS endpoints: `directions`, `matrix`, `isochrones`, `snap`, `match`, `health` and `status`; add any other by hand. It rejects everyone except localhost and the private address ranges: narrow that list to your own networks, and add authentication before opening it any further.
- **The database password is visible during an import**: in the process list of the host, and in `docker logs nominatim-importer`. Do not share those logs, nor reuse that password elsewhere.
- **Restore bundles only from nodes you trust.** A bundle contains a whole Postgres database, and restoring somebody else's amounts to running their code. The checksums detect a damaged copy, not a malicious one.

**Reporting a vulnerability:** please do not publish the details in an issue. If the *Security* tab of the repository offers *Report a vulnerability*, use it (GitHub only shows it when private reporting is enabled). Otherwise, open an issue that only asks for a private contact.

## ⚡ Performance

A geocoding query reads many small pieces scattered over the disk. With the data in memory it is fast; on a cold spinning disk, the first ones can take many seconds. So:

- **Use an SSD** for `nominatim-data` and `photon-data` if you can: it helps more than any setting. ORS loads its graphs into memory, so there the disk only matters at startup.
- **`./mapops.sh warm`** loads the data in advance. It runs by itself after an import or a restore, and is safe with the services in use. Run it after rebooting the host.
- **After a restart**, Postgres reloads by itself what it had in its own cache (`POSTGRES_SHARED_BUFFERS`). The rest, usually most of it, was in the system's cache, which only a reboot of the host or lack of memory empties.
- **Leave memory free.** What no program takes, the system uses to cache the data.

Starting points for a country with one ORS profile and all the services on the same host. Measure and adjust:

| Host RAM | `POSTGRES_SHARED_BUFFERS` | `POSTGRES_EFFECTIVE_CACHE_SIZE` | `ORS_XMX` | `ORS_MEM_LIMIT` | `PHOTON_XMX` |
|---|---|---|---|---|---|
| 16GB | `1GB` | `8GB` | `5g` | `7g` | default |
| 32GB | default | `16GB` | default | default | default |
| 64GB or more | `4GB` | `48GB` | default | default | default |

Building the ORS graphs takes more memory than serving them: about the size of the `.osm.pbf` × profiles × 2. Raise `ORS_XMX` and `ORS_MEM_LIMIT` together for larger maps. On an SSD, also raise `effective_io_concurrency` in `nominatim/postgres.conf` from 2 to 200 or more, and run `docker restart nominatim`.

## 🔁 Builder node and serving node (pack / restore)

A full reimport can take a day for a large country. To avoid that downtime, a second machine with this same repository can act as the **builder**:

```sh
# Node B (builder): import and package
./mapops.sh update -y
./mapops.sh pack                 # → exports/mapops-<date>/

# Copy the bundle to node A (repeat the command to resume)
rsync -avP exports/mapops-<date> nodeA:/path/to/mapops/exports/

# Node A (serving): its downtime shrinks to the restore time
./mapops.sh restore exports/mapops-<date>
```

- `pack` stops the services while it copies. Before that it gets any missing image, and it refuses if ORS is still building its graphs or a service is in a restart loop. The directory, if you give one, must be new or empty. The bundle is readable only by the user who made it, as it holds a whole database: keep it that way when you copy it. Old bundles are never deleted for you.
- `restore` replaces the data of the current mode's services. First it checks the checksums, that no component is empty, the free space, the architecture and the versions, and if something is wrong it stops without touching your data.
- Use the same commit of this repository on both nodes. **ORS graphs made with another ORS version are refused**; so is the data of another Nominatim `major.minor` or Photon version.
- `nominatim-data` does not move between architectures (such as arm64 and x86_64). Photon data and ORS graphs do.
- The bundle does not include your configuration or the map: node A needs its own `.env` and, to restore ORS, an `ors-config.yml` equal to the one on B.

## 🩺 Operations

**Updating the map.** Imports are frozen: they cannot receive OpenStreetMap's incremental changes, so updating always means reimporting. To schedule it, saving a bundle first so that you can go back with `restore`:

```cron
# Monthly, 1st day at 03:00
0 3 1 * * cd /path/to/mapops && { ./mapops.sh pack && ./mapops.sh update -y; } >> /path/to/mapops-update.log 2>&1
```

If `pack` fails, the update does not run. Two operations never overlap: the second one refuses to start. Choose a time far from any automatic reboot of the host (unattended upgrades, for example): a reboot halfway through an import means starting it again.

**If an operation is interrupted** (reboot, power cut, Ctrl-C), run `./mapops.sh status`:

| What you see | What to do |
|---|---|
| No `INCOMPLETE data`, with or without `INTERRUPTED operation` | The data is whole. Run `./mapops.sh up`, and repeat the operation |
| `INCOMPLETE data` for `ors` only | `./mapops.sh import --ors-only`, or restore a bundle. It also appears, without any interruption, when the graphs are from another ORS version |
| `INCOMPLETE data` for the others | `./mapops.sh import`, or restore a bundle |

`up` starts the other services, says which ones it left out and why, and exits with an error. `pack` refuses that data too. An interrupted `fetch` leaves the previous map in place.

**Health and logs.** The services have health checks, which `status` and `docker ps` show. The restart policy `always` revives a service that exits, but not one that is running and unhealthy: for that, see [Monitoring](#-monitoring). Logs rotate on their own (5 files of 10MB per service).

**Security patches for Photon.** Photon has no official docker image, so this project publishes [`ghcr.io/junisan/photon`](https://github.com/junisan/mapops/pkgs/container/photon) (amd64 and arm64). Its tags are `<Photon version>-<revision>`, and each month the current one is rebuilt on an up-to-date base **with the same tag**. To get it:

```sh
docker compose pull photon
./mapops.sh up
```

## 📈 Monitoring

Optional: alert rules, probes that check real answers and a Grafana dashboard, for your own Prometheus. See [monitoring/README.md](./monitoring/README.md).

## ⬆️ Upgrading from an earlier version

ORS moves from v9 to v10, which **cannot read the old graphs**: routing is down while they are rebuilt. Nominatim and Photon need no reimport, only a restart.

**Before you start**

- Wait for any `mapops.sh` operation to finish.
- Check that the map ORS uses is still in `maps/`. If it is not, `fetch` it again, or restore a bundle from a node that is already upgraded instead of rebuilding here.
- To be able to go back, copy the old graphs: `mkdir -p exports && sudo cp -a ors/graphs exports/ors-graphs-v9`

**1. Get the new version** with `git pull`. Your `ors-config.yml`, `.env`, `importer/vars.env` and overrides are gitignored and stay as they are: keep your own `ors-config.yml`. If git complains about `ors/config/example-ors-config.*`, it is because the old version let ORS rewrite those examples: discard the changes with `git checkout -- ors/config/example-ors-config.yml ors/config/example-ors-config.env`.

**2. Review your settings**

- ORS memory: if an override sets `XMX` or `mem_limit`, move them to `.env` as `ORS_XMX` and `ORS_MEM_LIMIT`. There is now a swap limit that has to match, and with a larger `mem_limit` alone the container does not start.
- `UID` and `GID` in `.env` are now `PHOTON_UID` and `PHOTON_GID`.
- `ORS_MONITOR_PORT` (17073) is gone, and Postgres can no longer be reached from the `mapops` network.
- `importer/vars.env`: the next import refuses the example password, or two different ones.
- If you use the nginx example, compare your copy with the new one: it now lets through only a list of ORS endpoints, and serves the [web app](#-web-app).

**3. Rebuild the graphs, then update the rest**

```sh
./mapops.sh import --ors-only   # skip it if your mode has no ORS
./mapops.sh up                  # recreates Nominatim and Photon with their current data
```

If you run `up` first, nothing is lost: it updates the rest, leaves ORS and its old graphs as they are, and asks for the import. **A plain `docker compose up` has no such check, and ORS would delete the old graphs.**

<details>
<summary>Going back to ORS v9</summary>

Pin the old image in `docker-compose.override.yml`:

```yaml
services:
  ors:
    image: openrouteservice/openrouteservice:v9.10.0
```

And put the copy of the graphs back:

```sh
./mapops.sh down
sudo rm -rf ors/graphs
sudo cp -a exports/ors-graphs-v9 ors/graphs
sudo rm -f .mapops-import.lock/incomplete-ors   # only because the graphs are complete again
MAPOPS_ALLOW_IMAGE_MISMATCH=1 ./mapops.sh up   # this once: it vouches for the copied graphs
```

If you use `sudo`, put the variable after it: `sudo MAPOPS_ALLOW_IMAGE_MISMATCH=1 ./mapops.sh up`.

</details>

### Commands to be careful with

The data lives inside the checkout, in gitignored directories:

- **`git clean -fdx` deletes everything gitignored**: maps, graphs, databases, bundles in `exports/`, your configuration and your password. With `sudo`, also what belongs to other users, such as the database. Never use it here.
- **`docker compose down`** does not delete data in these directories, but it ignores the lock of `mapops.sh`: run in `importer/`, it kills an import in progress. **With `-v` it also deletes docker volumes**, and your data with them if an override keeps it there. Use `./mapops.sh down`.
- **Never start `nominatim` by hand during an import.** Two Postgres on the same directory destroy the database. That is why there is no manual import procedure any more: `./mapops.sh import` covers it.

## 🤝 Contributing

If you want to help, open a *pull request* or create an *issue* with suggestions, improvements or bug reports.

## 📄 License

MapOps — Geospatial Services Platform. Copyright (C) 2025 Juan Nicolás.

This project is distributed under the terms of the **GNU General Public License v3.0 (GPLv3)**.

This means:

- You may use, modify and redistribute this software freely.
- Any modification or redistribution must remain under GPLv3.
- You must always include the original license text.

MapOps includes GPLv3-licensed components (such as Nominatim and OpenRouteService), so this license applies to the project as a whole.

For details, see the [LICENSE](./LICENSE) file or visit [gnu.org/licenses/gpl-3.0](https://www.gnu.org/licenses/gpl-3.0.html).
