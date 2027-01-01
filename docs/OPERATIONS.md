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

Open `http://YOUR_SERVER:8787/admin` from a trusted LAN and sign in using `LANTERN_ADMIN_TOKEN`. It shows service health, disk/cache usage, configured monitors, marketplace failures, notification configuration and slicing jobs. It has no printer controls, Docker socket, credential display or automatic test notifications. The admin token is separate from the phone API token. Keep port 8787 private; use HTTPS if the connection crosses an untrusted network.

Maintenance actions explicitly clear failed jobs or completed slice cache. Interrupted jobs are preserved. Configuration editing is limited to service settings and writes to the separate `admin.env` file in the Docker data volume; restart the proxy to apply. Secrets are masked and blank fields preserve existing values. The recent 100 service events are persisted in that volume; marketplace failures and the last ntfy/Home Assistant delivery result are shown separately. Backup guidance describes the Docker volume without exporting sensitive files.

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
