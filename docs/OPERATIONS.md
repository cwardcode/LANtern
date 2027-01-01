# Operations

[Documentation index](../README.md) · [Setup](SETUP.md) · [Troubleshooting](TROUBLESHOOTING.md)

## Proxy configuration

| Variable | Purpose |
|---|---|
| `LANTERN_TOKEN` | Required shared API token; enter the same value on the phone. |
| `LANTERN_ADMIN_TOKEN` | Separate admin UI token. Generate it independently; `/admin` remains unavailable without it. |
| `ALLOW_UNAUTHENTICATED` | Defaults to `false`; only enable on an isolated, trusted LAN if intentionally disabling authentication. |
| `PRINTER_TARGETS` | Optional comma-separated printer IPs/hostnames; otherwise only private LAN IPs are accepted. |
| `PRINTER_IP`, `PRINTER_SERIAL`, `PRINTER_ACCESS_CODE` | Primary always-on monitor. |
| `PRINTERS_JSON` | Additional monitors: JSON list with `ip`, `serial`, `code` and optional `name`. |
| `SLICER_CONCURRENCY` | Default `2`; maximum concurrent Orca jobs. |
| `MAX_JOB_COUNT`, `MAX_CACHE_MB`, `MAX_JOURNAL_MB`, `MAX_ZIP_MB` | Defaults `50`, `1024`, `256`, `500`; cache limit also bounds completed job directories. |
| `THINGIVERSE_TOKEN`, `MYMINIFACTORY_KEY` | Optional marketplace credentials. |
| `CULTS3D_USER`, `CULTS3D_KEY` | Optional Cults3D search credentials; downloads still require the website. |
| `JOURNAL_CAPTURE` | Default `false`; enables proxy camera captures while the phone is offline. |

## Health and logs

```bash
curl http://localhost:8787/health
curl http://localhost:8787/ready
docker compose logs --tail 100 lantern-proxy
```

`/health` is liveness and enabled-provider information. `/ready` reports slicer/profile access and monitor connectivity/freshness. Docker disables access logs to avoid recording access codes and tokens in URL query strings.

## Backend admin UI

Open `http://YOUR_SERVER_IP:8787/admin` in a browser on a trusted LAN, then enter `LANTERN_ADMIN_TOKEN` from the server’s `.env`. This is **not** `LANTERN_TOKEN`, which the phone uses. Generate separate values for the two tokens; to generate an admin token on the server, run `openssl rand -hex 32`. If the admin token is missing, the UI reports that it is unavailable. After changing it in the host `.env`, restart the proxy. Sign out when finished; sessions also expire after one hour and are invalidated by a proxy restart.

Keep port 8787 private. The default URL uses HTTP, so use HTTPS through a trusted reverse proxy if it crosses an untrusted network, and avoid sharing the token in URLs or screenshots. The admin UI is for service operations only: it cannot move, heat or print on a printer, and it does not expose Docker controls or send test notifications. The dashboard refreshes about every ten seconds while the settings editor is closed.

### Dashboard

| Section | What it tells you |
|---|---|
| **Service** | OrcaSlicer binary access, readable profile directories and machine/process/filament profile counts; disk free, cache, jobs and journal usage. |
| **Printer monitors** | Configured printers and their names/serials. **Connected** is the proxy’s MQTT connection; **Fresh** means a relevant printer report arrived in the last 120 seconds. These are read-only indicators, not controls. |
| **Marketplace providers** | Which providers are enabled, whether optional credentials are configured, and the most recent failure seen by the proxy. A blank failure is not proof that a marketplace works; a search must actually be attempted. |
| **Notifications** / **Delivery status** | Which integrations are configured, plus the latest recorded result and timestamp for ntfy, Home Assistant and APNs. “No delivery recorded” means there is no retained event, not that delivery failed. APNs also reports whether sandbox mode is enabled. |
| **Push diagnostics** | Per-printer APNs start/update token counts, registration, last Apple acceptance, failure and invalidation count, plus a redacted failure detail. Apple acceptance does not confirm that an iPhone displayed it. |
| **Slicing jobs** | Up to 50 jobs with title, state, plate and error; filter by `queued`, `downloading`, `slicing`, `done` or `failed`. The list is not a live command interface. |
| **Slicing profiles** | Browse machine, process and filament profiles. Select a second profile to compare changed settings. Job provenance shows the selected profiles, overrides and whether an input was already sliced. |
| **Limits** | Effective slicer concurrency, maximum job count, and cache/journal/ZIP size limits. These reflect the running service; saved edits take effect after restart. |
| **Service events** | The most recent 100 service, provider, monitor, configuration and cleanup events, plus notification delivery events. Events persist across restarts in `/data/admin-events.json`. |

### Edit service settings

1. Open **Maintenance → Edit non-printer settings**.
2. Change the allowed settings below and select **Save (restart required)**.
3. Restart on the Docker host to apply the change:

   ```bash
   cd ~/lantern
   docker compose -p lantern up -d --no-build
   ```

4. Reopen the dashboard and check **Limits**, **Marketplace providers** or **Notifications** as appropriate. `--no-build` is sufficient when only configuration changed; use `--build` when deploying a new code revision.

| Editable setting | Accepted values / purpose |
|---|---|
| `SLICER_CONCURRENCY` | `1`–`16`; concurrent Orca jobs. |
| `MAX_JOB_COUNT` | `1`–`500`; retained job count. |
| `MAX_CACHE_MB` | `64`–`10000`; completed slicing cache limit in MiB. |
| `MAX_JOURNAL_MB` | `1`–`10000`; journal size limit in MiB. |
| `MAX_ZIP_MB` | `1`–`5000`; expanded ZIP size limit in MiB. |
| `NTFY_SNAPSHOT`, `JOURNAL_CAPTURE` | `true` or `false`; attach a camera snapshot to ntfy alerts / capture journal photos from the proxy. |
| `THINGIVERSE_TOKEN`, `MYMINIFACTORY_KEY`, `CULTS3D_KEY`, `CULTS3D_USER` | Optional marketplace credentials and Cults3D username. |
| `NTFY_URL`, `HA_WEBHOOK_URL` | Notification destination URLs. |
| `HA_MQTT_HOST`, `HA_MQTT_PORT`, `HA_MQTT_USER`, `HA_MQTT_PASSWORD` | Home Assistant MQTT connection settings; port `1`–`65535`. |

Docker Compose sets `LANTERN_ENV_FILE=/data/admin.env`. The dashboard writes its overrides to that separate file in the named data volume, not to the host `.env`. Overrides take precedence over matching host `.env` values after restart; changing a host variable alone will not override an existing dashboard value. Leave a secret field blank to preserve the current value; it is never redisplayed. To clear a secret, remove its override from `/data/admin.env` and also remove it from the host `.env` if set there, then restart. Printer IPs, serials and access codes, API/admin tokens, APNs keys and Docker settings are not editable here; manage those on the host.

### Clear failed jobs or slice cache

Use **Maintenance → Clear failed jobs** or **Clear slice cache**; each asks for confirmation. Failed-job cleanup preserves interrupted jobs marked failed after a restart and does not remove active jobs. Cache cleanup removes completed `.3mf` cache files, not model uploads, phone history or printer SD-card files. The proxy may need to slice again after clearing cache. The dashboard shows how many entries were removed.

### Backup and restore

The dashboard can create and verify a server-side backup, preview its paths, and explicitly restore archived paths. The backup stays in `/data/backups`; it includes job manifests/results, journal JPEGs and service events, but excludes `admin.env`, printer certificate pins, APNs keys/tokens and their diagnostics. Restore replaces only archived paths and is blocked while slicing jobs are active. It does not restore host `.env` or phone data. For a full volume backup, stop the service on the Docker host first. The named volume is declared as `lantern-data`; Compose prefixes it with the project name (for example `lantern_lantern-data`). Confirm the name with `docker volume ls` and use it below:

```bash
cd ~/lantern
docker compose -p lantern stop lantern-proxy
VOLUME=lantern_lantern-data
umask 077
docker run --rm -v "$VOLUME:/data:ro" -v "$PWD:/backup" alpine:3.21 \
  tar -czf /backup/lantern-data.tgz -C /data .
docker compose -p lantern up -d --no-build
```

Restore only to a verified empty volume or a disposable copy after stopping the service:

```bash
docker compose -p lantern stop lantern-proxy
docker run --rm -v "$VOLUME:/data" -v "$PWD:/backup:ro" alpine:3.21 \
  tar -xzf /backup/lantern-data.tgz -C /data
docker compose -p lantern run --rm --no-deps --user root --entrypoint chown \
  lantern-proxy -R lantern:lantern /data
docker compose -p lantern up -d --no-build
```

Back up the host `.env` separately and securely; it is not in this volume. The archive may contain printer certificate pins, APNs keys/tokens and admin overrides with marketplace or notification secrets. Do not share it. The phone’s history, inventory, local models and downloads require a separate backup in **Settings → Backup & restore**.

## Notifications

- `NTFY_URL`: use a hard-to-guess topic or self-host ntfy; `NTFY_SNAPSHOT=false` sends text only.
- `HA_WEBHOOK_URL`: Home Assistant webhook for alerts.
- `HA_MQTT_HOST`, `HA_MQTT_PORT`, `HA_MQTT_USER`, `HA_MQTT_PASSWORD`: optional MQTT discovery and sensors.
- APNs: configure `APNS_KEY_ID`, `APNS_TEAM_ID` and `APNS_SANDBOX`; copy the private key to `/data/apns.p8`. Keep keys out of Git. `APNS_SANDBOX=true` is for Xcode installs.

See the [full reference](REFERENCE.md#optional-live-activity-updates-while-the-app-is-closed-apns) for APNs setup and a manual push test.

## Upgrades and data

```bash
git pull
docker compose up -d --build
```

The named volume `lantern-data` holds printer certificate pins, APNs tokens/key, caches, job manifests and optional camera captures. The phone stores its history, inventory, local models and downloads separately. Export backups from **Settings → Backup & restore** before major changes. If a volume was previously owned by root, follow the ownership migration in [Setup](SETUP.md).

## API notes

Protected endpoints require `Authorization: Bearer TOKEN`. The app may send a token query parameter only for browser/image URLs that cannot set headers. Do not expose port 8787 publicly. Printer telemetry and journal endpoints are read-only; camera capture failures do not block printing.

Mesh validation and repair are available at authenticated `POST /api/models/validate` and `POST /api/models/repair`. They do not send printer commands. The optional room sensor is read directly from a user-configured HTTP endpoint; its token is stored in the phone Keychain, not in backups.

Custom filament data is accepted per slicing job (`custom_filament`) and is not stored globally on the proxy. Profiles are validated for filament settings and resolved inheritance; printer compatibility is flagged in the app. HMS lookup returns generic safe guidance plus the Bambu link.
