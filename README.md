# LANtern

<p align="center">
  <img src="ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="110" alt="LANtern app icon">
</p>

<p align="center"><strong>Local-first 3D printing for iPhone.</strong><br>
Monitor, slice and print to Bambu Lab printers without Bambu Cloud.</p>

<p align="center">
  <a href="#step-by-step-setup">Install</a> · <a href="#screenshots">Screenshots</a> · <a href="docs/COMPATIBILITY.md">Compatibility</a> · <a href="#troubleshooting">Troubleshooting</a>
</p>

## Screenshots

<p align="center">
  <a href="docs/screenshots/printer.png"><img src="docs/screenshots/printer.png" width="190" alt="Printer dashboard"></a>
  <a href="docs/screenshots/filament.png"><img src="docs/screenshots/filament.png" width="190" alt="AMS filament view"></a>
  <a href="docs/screenshots/files.png"><img src="docs/screenshots/files.png" width="190" alt="Files and history"></a>
</p>
<p align="center">
  <a href="docs/screenshots/queue.png"><img src="docs/screenshots/queue.png" width="190" alt="Print queue"></a>
  <a href="docs/screenshots/library.png"><img src="docs/screenshots/library.png" width="190" alt="Local model library"></a>
  <a href="docs/screenshots/settings.png"><img src="docs/screenshots/settings.png" width="190" alt="Printer settings"></a>
</p>

To regenerate: build the Simulator app into `/tmp/lantern-docs-sim`, then run `ios/scripts/screenshots.sh`.

A Bambu Handy-style iPhone app for printers in **LAN-only mode** (developer mode on), plus a Docker service
that searches several model sites and slices with OrcaSlicer. Built for an X1 Carbon with AMS.

```
iPhone app ──MQTT/TLS :8883──▶ printer          status, controls, AMS, start print
    │
    └─HTTP─▶ lantern-proxy (home server) ──FTPS :990──▶ printer       file upload / file browser
                 ├─ RTSPS :322 ─▶ ffmpeg ─▶ MJPEG                     live camera
                 ├─ search/browse: Printables, Thingiverse, MyMiniFactory, Cults3D (incl. optional adult content)
                 └─ slice: OrcaSlicer CLI → .gcode.3mf
```

## Features
| Area | What you get |
|---|---|
| Status | Progress ring, ETA, layer, state and current stage, nozzle/bed/chamber temps, fans, speed, light, HMS alerts, nozzle, Wi-Fi, SD card |
| Printer options | AI monitoring (spaghetti, first layer, print monitor, build plate, sensitivity), step-loss recovery, sounds, recording, AMS filament backup and RFID/remaining settings |
| Controls | Pause/resume/stop (with confirm), speed profile, light, fans, temperature targets, home |
| AMS | Standard AMS spool view with remaining %, humidity and temperature, load/unload, edit material and colour, external spool; AMS-HT control and mapping are not supported |
| Camera | Live view (inline + full screen) |
| Files | History with thumbnails, print outcomes and one-tap **reprint**; browse the SD card (reprint any `.3mf`, play timelapse videos); **import** STL/3MF/STEP/ZIP files, from Files or the in-app model browser; compare two sliced G-code files |
| Models | Browse popular/newest and search all enabled sites at once, infinite scroll, NSFW toggle, **favourites** |
| Printing | Pick file, material and filament profile → reuse a saved preset or choose layer height / infill / supports → optionally paint up to four colours on STL or unsliced 3MF → slice on the proxy (results are **cached**) → per-filament AMS mapping (auto-suggested) → print options (bed leveling, flow, vibration, first-layer inspection, timelapse) → upload → start |
| Preview and plates | Plate render, time, weight and slicer warnings before printing; plate picker for multi-plate projects; auto-arrange for projects laid out for another printer |
| Skip objects | Stop printing one object on a multi-object plate (prints started from LANtern) |
| Tools | Jog X/Y/Z, home, extrude/retract, calibration, G-code console (wrench icon on the Printer tab) |
| Inventory | Track spools by weight, assign them to AMS slots; confirmed print progress deducts estimated usage; correct failed/stopped usage manually; warnings for shortfalls and low spools |
| AMS filament library | Loaded AMS filaments are automatically added to the inventory and appear in print-start material/filament selectors; RFID/tag IDs prevent duplicates when available, and manual names are preserved |
| Spool tracking | Edit names, RFID, remaining grams, K-value and Orca profile; recognize a tagged spool across printers; merge duplicates; see loaded backup suggestions and pre-print shortfalls |
| Spool history | Per-spool load/replacement events and linked print usage; replacement confirmation; archive/empty controls; vendor, price and purchase date |
| Reliability | Partial AMS reports preserve known tray data; print preflight checks status, geometry, nozzle and spool shortfalls; journal photos and service timeline; explicit merge preview |
| Hardware verification | A supervised checklist records which physical checks were completed; it does not send printer commands |
| Firmware lookup | Bambu’s official X1 release-history wiki plus bundled official CDN links; the main download page may return a Cloudflare challenge |
| Alerts | Local notifications (finished/failed/paused, low AMS filament); plain-English **HMS** explanations; Live Activity + home-screen widget |
| Push relay | The proxy can watch the printer 24/7 and push to your phone via ntfy (with a camera snapshot), keep the Live Activity current via APNs, fire a Home Assistant webhook, and publish HA sensors over MQTT |
| Multiple printers | Add named Bambu printers with separate IP, serial, access code, proxy URL and token; fleet status and printer selection on the Printer tab |
| Print queue | Per-printer manual queue; reorder jobs, add models from the local library, review the file and explicitly confirm each start |
| Filament recovery | Runout alerts, matching loaded AMS backups, and guidance to check the printer before resuming |
| Toolpaths | Scrub sliced layers and filter travel/extrusion and filament; estimate material and optional electricity cost |
| Local library | Save model files on the phone, search names/tags, add notes and open files for slicing |
| Maintenance | Per-printer reminders for plate cleaning, nozzle replacement and other tasks; record completion dates |
| Reliability | Read-only diagnostics with copyable redacted output; backup/restore for settings and local models; per-printer Live Activity push; AMS mapping checks and a manual queue handoff checklist |
| File management | SD card search, download to Files, upload, rename, delete with confirmation, and create folders; destructive actions are explicit |
| Editing and inspection | Basic mesh move, scale, rotate and duplicate; advanced slicing options; toolpath move speed and type; camera snapshots and sharing; G-code macros with confirmation |
| Firmware | Stage official X1 offline packages unchanged on the printer SD card; an explicitly confirmed experimental MQTT button is shown only below 01.08.05.00 |
| Print journal | Rate outcomes (adhesion, stringing, clog and more), keep notes/photos, inspect settings and linked spools, and optionally capture start/first layer/completion |
| G-code diagnostics | Compare retraction, wipe, Z-hop, purge and tool-change/start commands between a known-good file and a LANtern slice |

## Step-by-step setup

### 0. On the printer
1. Printer screen → **Settings → WLAN**: note the **IP address** and **Access Code**.
2. Settings → **LAN Only Mode** on, **Developer Mode** on.
3. Note the serial number (optional; the app detects it).

### 1. Run the proxy on your server (e.g. the Home Assistant host)
Needs Docker with Compose, and the server must reach the printer on your LAN.
```
git clone https://github.com/cwardcode/LANtern.git && cd LANtern
cp .env.example .env     # edit; see below
docker compose up -d --build
curl http://localhost:8787/health
```
Generate a proxy token with `openssl rand -hex 32` and put it in `.env` and the iPhone’s Settings.
`.env` options:

| Variable | Purpose |
|---|---|
| `LANTERN_TOKEN` | Required shared secret for the app. Generate a random token and enter the same value in iPhone Settings. |
| `ALLOW_UNAUTHENTICATED` | Defaults to `false`. Set `true` only for a trusted, isolated LAN if you intentionally want to disable auth. |
| `PRINTER_TARGETS` | Optional comma-separated printer IPs/hostnames; otherwise only private LAN IPs are accepted. Explicit entries are an allowlist exception. |
| `SLICER_CONCURRENCY`, `MAX_JOB_COUNT`, `MAX_CACHE_MB`, `MAX_JOURNAL_MB`, `MAX_ZIP_MB` | Resource limits; defaults `2`, `50`, `1024`, `256`, `500`. The cache limit also bounds completed job directories. |
| `THINGIVERSE_TOKEN` | Enables Thingiverse ([app token](https://www.thingiverse.com/developers)) |
| `MYMINIFACTORY_KEY` | Enables MyMiniFactory ([API key](https://www.myminifactory.com/settings/developer)) |
| `CULTS3D_USER`, `CULTS3D_KEY` | Enables experimental Cults3D search (your username and an [API key](https://cults3d.com/en/api/keys)); download on Cults3D and import the file |
| `PRINTERS_JSON` | Optional JSON list of extra printers for the same proxy: `[{ "ip": "192.168.1.51", "serial": "SERIAL", "code": "ACCESSCODE", "name": "Second printer" }]`. The primary `PRINTER_*` values remain optional; extra monitors support notifications/HA and scoped Live Activity push. |

Printables and MakerWorld need no key. `/health` lists the enabled providers. The first build downloads OrcaSlicer
and takes several minutes. `/ready` reports slicer/profile availability and monitor connection/freshness. Do not expose port 8787 to the internet; the camera URL carries the access code. Docker disables access logs so query credentials are not written to logs.
On first contact the proxy pins the printer's TLS certificate in the `lantern-data` volume
(`printer_pins.json`); delete the entry if you reset the printer.
The iPhone MQTT client pins the printer's self-signed certificate on first use; reset the pin in Settings only after verifying an intentional certificate change. The proxy uses HTTP by default, so credentials and tokens are visible to other devices on the network path.
The proxy runs as a non-root user. If upgrading an existing named volume owned by root, run
`docker compose run --rm --user root --entrypoint chown lantern-proxy lantern:lantern /data` once before starting the updated service.

#### Optional: notifications while the app is closed, and Home Assistant
Set these in `.env` (then `docker compose up -d`). The proxy then connects to the printer itself:
```
PRINTER_IP=192.168.1.50
PRINTER_ACCESS_CODE=12345678
PRINTER_SERIAL=01P00A000000000     # printer screen → Settings → Device
NTFY_URL=https://ntfy.sh/my-secret-topic    # or your self-hosted ntfy topic
HA_WEBHOOK_URL=http://homeassistant.local:8123/api/webhook/lantern
HA_MQTT_HOST=homeassistant.local   # Mosquitto broker; also HA_MQTT_PORT/USER/PASSWORD
```
- **Phone push**: install the free *ntfy* iOS app and subscribe to the same topic. You get print finished/failed/paused and HMS alerts with the app closed. Use a hard-to-guess topic or self-host ntfy.
- **Camera snapshots**: notifications include a photo from the chamber camera. The photo is uploaded to your ntfy server (the public `ntfy.sh` if you use it, where anyone who knows the topic can see it). Set `NTFY_SNAPSHOT=false` to send text only.
- **Home Assistant webhook**: create an automation with a *Webhook* trigger (ID `lantern`) to react to print events.
- **Home Assistant MQTT**: with the MQTT integration enabled, LANtern publishes discovery messages, so printer sensors (state, progress, temperatures, ETA) appear automatically.

#### Optional: Live Activity updates while the app is closed (APNs)
Needs a paid Apple Developer account and the monitor settings above (`PRINTER_*`).
1. [developer.apple.com](https://developer.apple.com/account/resources/authkeys/list) → **Keys** → **+**, enable *Apple Push Notifications service (APNs)*, and download the `.p8` file (only offered once). Note the Key ID and your Team ID.
2. Add to `.env`:
   ```
   APNS_KEY_ID=ABC123DEFG
   APNS_TEAM_ID=YOURTEAMID
   APNS_SANDBOX=true          # true for apps installed from Xcode, false for TestFlight/App Store
   # APNS_BUNDLE_ID=com.cwardcode.lantern
   ```
3. Start the proxy, then copy the key into its data volume and restart:
   ```
   docker compose up -d
   docker compose cp AuthKey_ABC123DEFG.p8 lantern-proxy:/data/apns.p8
   docker compose restart lantern-proxy
   ```
4. Open LANtern once while the proxy is reachable so it can register its push tokens.

Updates are sent at most every 30 seconds, plus on state changes. Starting an activity remotely needs iOS 17.2 or later.

To send a **test alert to an existing Live Activity** while a print is active, open LANtern on the iPhone
first so it registers an update token, then run this from `~/lantern` on the server:

```bash
docker compose exec -T lantern-proxy python - <<'PY'
import json, ssl, threading, time
from pathlib import Path
import httpx, jwt
import paho.mqtt.client as mqtt
from app import apns, config, monitor

ready, state = threading.Event(), {}
c = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
c.username_pw_set("bblp", config.PRINTER_CODE)
c.tls_set(cert_reqs=ssl.CERT_NONE)
c.tls_insecure_set(True)
def connected(c, *_):
    c.subscribe(f"device/{config.PRINTER_SERIAL}/report")
    c.publish(f"device/{config.PRINTER_SERIAL}/request",
              json.dumps({"pushing": {"sequence_id": "0", "command": "pushall"}}))
def received(c, _, msg):
    try: monitor.merge_report(state, json.loads(msg.payload))
    except ValueError: return
    if state.get("gcode_state") and "mc_percent" in state and "layer_num" in state: ready.set()
c.on_connect, c.on_message = connected, received
c.connect(config.PRINTER_IP, 8883); c.loop_start()
ready.wait(12); c.disconnect(); c.loop_stop()
if not ready.is_set() or state.get("gcode_state") not in ("PREPARE", "RUNNING", "PAUSE"):
    raise SystemExit("No active print with complete status; no push sent.")
if not apns.enabled() or not apns.tokens("update"):
    raise SystemExit("APNs disabled or no Live Activity update token; no push sent.")
key = jwt.encode({"iss": config.APNS_TEAM_ID, "iat": int(time.time())},
                 Path(config.APNS_KEY_FILE).read_text(), algorithm="ES256",
                 headers={"kid": config.APNS_KEY_ID})
host = "api.sandbox.push.apple.com" if config.APNS_SANDBOX else "api.push.apple.com"
headers = {"authorization": f"bearer {key}", "apns-push-type": "liveactivity",
           "apns-topic": f"{config.APNS_BUNDLE_ID}.push-type.liveactivity", "apns-priority": "10"}
body = apns.payload("update", state)
body["aps"]["alert"] = {"title": "LANtern test", "body": "APNs is working if you see this."}
with httpx.Client(http2=True, timeout=15) as http:
    r = http.post(f"https://{host}/3/device/{apns.tokens('update')[-1]}", headers=headers, json=body)
    print(f"Apple HTTP {r.status_code}", r.text.strip() or "accepted")
PY
```

`Apple HTTP 200 accepted` means Apple accepted the request, not that the phone displayed it. A `410`
or `400 BadDeviceToken` means the token is stale; reopen LANtern while a print is active to register
a fresh one. This test only reads printer status and sends a push; it does not start, pause, or stop a print.

#### Optional: use LANtern away from home (Tailscale)
The app talks to the printer and proxy by their LAN addresses, so a VPN into your network is enough; no app
settings change and nothing is exposed to the internet.
1. On the server, [install Tailscale](https://tailscale.com/download/linux), enable IP forwarding as described in the
   [subnet router guide](https://tailscale.com/kb/1019/subnets), then advertise the subnets that hold the server and printer, for example:
   ```
   sudo tailscale up --advertise-routes=192.168.1.0/24
   ```
2. In the Tailscale admin console, approve the routes under the server's **Edit route settings**.
3. Install the Tailscale iPhone app, sign in to the same account, and connect when away.

Printer discovery only works at home, so enter the IP address. If the network you're visiting uses the same
subnet as yours, its local addresses can take priority.

### 2. Build and install the iPhone app

#### Prerequisites
- A Mac with Xcode 15 or newer and several GB of free disk space. Open Xcode once to accept the licence and
  install the iOS platform (*Xcode → Settings → Components*).
- An Apple ID added in *Xcode → Settings → Accounts*. A free one works, with the limits noted below.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
- An iPhone with iOS 17 or newer.

#### Generate the project
```
git clone https://github.com/cwardcode/LANtern.git
cd LANtern/ios
DEVELOPMENT_TEAM=YOURTEAMID xcodegen     # writes LANtern.xcodeproj
```
Your Team ID is listed at developer.apple.com/account under *Membership details*. You can also run plain
`xcodegen` and pick the team in Xcode, but you have to pick it again after each regeneration.
If you aren't the repo owner, first replace `com.cwardcode.lantern` in `ios/project.yml` with your own
identifier, including the app group and widget ID. The app icon is in `App/Assets.xcassets`.

#### Install with Xcode
1. Connect the iPhone by cable, unlock it and tap **Trust**.
2. On the iPhone, turn on **Settings → Privacy & Security → Developer Mode** and restart when asked.
3. `open LANtern.xcodeproj`, select the **LANtern** scheme and your iPhone as the destination.
4. Press **Run** (⌘R). The first build downloads the Swift packages.
5. With a free Apple ID, if iOS says the developer is untrusted, trust it under
   *Settings → General → VPN & Device Management*.

#### Or install from the command line
Run these in `LANtern/ios`, after the project has been generated with your team:
```
xcrun devicectl list devices        # note your iPhone's name and identifier
xcodebuild -project LANtern.xcodeproj -scheme LANtern \
  -destination 'platform=iOS,name=YOUR IPHONE NAME' \
  -derivedDataPath build -allowProvisioningUpdates build
xcrun devicectl device install app --device DEVICE_IDENTIFIER \
  build/Build/Products/Debug-iphoneos/LANtern.app
```

#### Or run in the Simulator
```
xcodebuild -project LANtern.xcodeproj -scheme LANtern \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build build
xcrun simctl list devices available     # pick an iPhone
xcrun simctl boot "iPhone 17"
open -a Simulator
xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/LANtern.app
xcrun simctl launch booted com.cwardcode.lantern
```

#### Update to a newer version
On the server, run `git pull && docker compose up -d --build` in the repo. On the Mac, run `git pull`, then
repeat the generate and install steps. Installing over the existing app keeps its settings and history.

Don't use a build made with `CODE_SIGNING_ALLOWED=NO`: it can't use the Keychain, so the access code is
forgotten on restart. With a free Apple ID the app must be re-installed every 7 days.

Signing problems:
- *PLA Update available*: accept the latest agreement at developer.apple.com/account.
- *Profile doesn't match the application-groups entitlement*: in *Signing & Capabilities*, under App Groups,
  tick the group (or press ↻) for both targets.
- *Package resolution fails with `safe.bareRepository`*: your Git config blocks bare repositories. Prefix the
  `xcodebuild` command with `GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.bareRepository GIT_CONFIG_VALUE_0=all`.

On first launch, allow **Local Network** access and notifications.

**Live Activity / widget**: the project includes a `LANternWidgets` extension (lock-screen Live Activity and a home-screen widget). The app updates the Live Activity while it runs; with [APNs](#optional-live-activity-updates-while-the-app-is-closed-apns) configured the proxy continues when it is closed. The home-screen widget shares data through the App Group `group.com.cwardcode.lantern`, which may require a paid developer account; with a free Apple ID (which also has no push notifications) remove the two `entitlements` blocks from `project.yml` (the widget then shows "Open LANtern").

### 3. Configure the app
Settings tab:
1. **Find printer on network** (or type the IP), enter the **Access code**. Serial can stay blank.
2. Proxy URL, for example `http://homeassistant.local:8787`, plus the `LANTERN_TOKEN` if set.
3. Optionally turn on **Show adult (NSFW) models**.
4. **Save & reconnect**. The Printer tab should show *Connected*.
5. To add another printer, use **Settings → Printers → Add printer**. Give it a name, IP, access code and its own proxy URL/token if it uses a separate server. Save it before switching. The Printer tab shows fleet status and lets you select the active printer; commands, history and queues are scoped to that selection. Existing single-printer settings migrate automatically.

**Queue and local library:** Files → Library saves model files on the phone; swipe a row to add tags/notes or delete it. Files → Queue adds a library model to the active printer. Reorder rows with Edit, review the job and clear the bed before explicitly starting it. The queue never starts a job automatically. The saved file remains local to that phone.

**Toolpaths and costs:** After slicing, use **Inspect layer toolpaths**; select a layer, toggle travel or filter by filament. The viewer is a G-code projection, not collision detection. Configure filament price/kg, electricity price/kWh and average watts in Settings → Costs. The estimate uses slicer grams and slicer time, or elapsed time after completion; it is not a meter reading.

**Runout and maintenance:** The Filament and Printer tabs suggest loaded compatible AMS backups and flag a runout pause. LANtern does not silently change a running job's filament mapping. Follow the printer's refill prompt before resuming. Add per-printer maintenance reminders in Settings → Printer care and mark them done when completed.

**Diagnostics and backups:** Settings → Diagnostics runs read-only checks for proxy reachability/authentication, printer MQTT freshness, SD-card access, camera and APNs; it can copy redacted results. Settings → Backup & restore exports printers, presets, queues, local model files, inventory, costs, maintenance, print history and journal photos. Credentials are excluded; re-enter access codes and proxy tokens after restoring. The backup can be large when it includes model files and photos. Corrupt data is preserved as `.corrupt`; restore a valid backup rather than overwriting it.

**Print handoff:** In Files → Queue, open a job and confirm the bed is clear, correct plate installed, filament checked and printer selected before reviewing the file. The queue still never starts automatically. Before starting a sliced job, incompatible, empty, missing or zero-percent mapped AMS slots are flagged and block sending; an unreported external spool is a warning to verify manually.

**Files and editing:** Files → SD card → Manage uploads a file or makes a folder. Swipe a row to rename or delete, or use its context menu to download it. Downloads are saved through the iOS file picker. In Import, Transform / duplicate moves, scales, rotates or duplicates an object; Advanced slicing exposes infill pattern, seam position, walls, top/bottom layers and skirts. Camera → Snapshot saves/shares a still. The G-code console supports a saved macro and asks before sending; extrusion is disabled below 170°C. These are not substitutes for a full desktop slicer or physical safety checks.

Painting supports undo; presets retain advanced slicing values; filament profiles can be exported as JSON. Backups can omit model files, and Settings can export a printer setup without credentials. The queue identifies missing local files before review.

### 4. Print a model
Models → pick a model → **Download from website** → tap the site's download button → choose material and
build plate → **Slice** → check the filament assignments → **Start print**. Models that are already sliced `.gcode.3mf` skip slicing.
Before slicing, multi-plate projects show a plate picker, and **Auto-arrange** is on by default for projects laid
out for a printer other than an X1. After slicing, check the preview, estimated time and weight, and any warnings.
To drop a failing object mid-print, use **Printer → Skip objects**. It can't be undone, and only works for prints
started from LANtern with more than one object.
The app reports **Print request sent**, not confirmation: check the printer's screen or status
to verify it actually started. History records the submission and then tracks accepted, preparing,
running, paused, finished, failed, stopped, rejected or unconfirmed outcomes. Inventory is only
deducted after the printer reports that the matching print started; progress-based usage is an
estimate. For a failed or stopped print, swipe its History row → **Usage** to correct grams or choose
**No filament was used**. The retry action keeps the saved settings.

**Presets and colours:** In Files → Import, choose a material and the actual filament profile (the
picker lists X1C profiles from the proxy), set your slicing/print options, then **Save as preset**.
Apply saved presets from the same screen. For STL or unsliced 3MF, **Paint colours** opens a brush:
choose a colour (1 is the base), drag to paint, and switch Top/Front/Right/Back/Left/Bottom to reach
other faces. The preview is a projection of the actual facets; slicing uses the painted 3MF. The
four palette colours default to white, red, blue and yellow and can be changed; map their filaments
to your AMS slots before starting. Pre-sliced `.gcode.3mf` files cannot be painted here; select
their original unsliced file.

**Compare G-code:** Files → Compare accepts two sliced `.gcode.3mf` files. Pick a working export
from your PC on the left and a LANtern result on the right (or tap **Use latest LANtern slice**).
It compares reported filament, temperature, retraction, wipe and Z-hop settings plus start/end
G-code differences. Missing settings are shown as “Not listed”; this is not a print simulation.

**Why the website?** Sites require the download to come from you (December 2026: Printables asks for a human
check, MyMiniFactory for a signed-in account, Thingiverse blocks servers, Cults3D has no download API), so
sign in or pass the check yourself on their page. Once the file arrives, LANtern shows the print screen.
If a ZIP holds several models you're asked which one. The globe button on the Models tab browses
Printables, MakerWorld, Thingiverse, MyMiniFactory, Cults3D, Thangs, Nexprint, MakerOnline and Creality
Cloud the same way. Adult content
there follows your account settings on each site. Some sign-in providers (notably Google) refuse
embedded browsers; use the site's email login, or download in Safari and use **Files → Import**.
To reprint: **Files → History** (or the SD card tab → tap a `.3mf`), assign filaments, **Reprint**.
Timelapse: enable *Timelapse* before printing, then play the video from **Files → SD card → timelapse**.

### Print quality, recovery and server interfaces

- **Files → History → swipe a print → Notes**: rate the result, add notes/photos and inspect linked spool and slicing settings. The camera’s **To journal** button saves a frame from a live view to the active print.
- **Settings → Print journal** enables start, first-layer and completion captures for prints started in LANtern. The phone requests a frame from the proxy when it is connected. To also capture while the phone is offline, set `JOURNAL_CAPTURE=true` on the proxy and configure `PRINTER_IP`, `PRINTER_SERIAL` and `PRINTER_ACCESS_CODE` (or `PRINTERS_JSON`). The proxy keeps the latest ten runs per printer/job; photos remain on the proxy volume and are copied to the phone when it reconnects. Disable the feature to stop automatic captures.
- **Files → Compare**: compare a known-good sliced 3MF from your PC with a LANtern slice. The new nozzle/purge section highlights retraction, wipe, Z-hop, purge and start-command count differences. It is not a hardware diagnosis or proof of which profile supplied a value.
- The proxy exposes authenticated `GET /api/printer/telemetry?serial=…`, `GET /api/camera/snapshot?ip=…&code=…`, and `GET /api/printer/journal?serial=…&job=…` plus `GET /api/printer/journal/{id}?serial=…&job=…`. The monitor only reports printers configured on that proxy; an unavailable/stale monitor is not presented as a direct printer connection. A camera request is read-only, and failures never block printing.
- Reconnects reconcile matching job names and confirmed terminal states. If the phone was offline and only sees a different active job, or an idle printer with an ambiguous old job name, LANtern marks the outcome **Not confirmed** instead of guessing. The UI shows the recovery note. The always-on proxy can provide a recent status when direct MQTT is offline.
- Preflight checks printer freshness, SD card, model bounds, nozzle and build plate when the file reports them, plus filament mapping and exact estimated shortfalls. It does not verify the physically installed plate when the printer does not report it. A slicer geometry warning is a blocker; a filament shortfall is a warning, not an automatic print stop.

## Development
```
cd proxy && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt && .venv/bin/pytest
cd ios && swift test          # LANternKit (protocol, parsing, AMS mapping, client)
cd ios && bash scripts/smoke.sh # Simulator tab smoke test; uses fictional demo data
```
The SwiftUI app target only builds on macOS/Xcode. Layout: `proxy/app` (FastAPI, providers, slicer, FTPS),
`ios/Sources/LANternKit` (testable core), `ios/App` (views).

## Troubleshooting
- **Offline / refused**: re-check the access code; confirm LAN-only mode and that the phone is on the same network. Accept the Local Network prompt (Settings → LANtern).
- **No models**: open `http://server:8787/health`; with no tokens only Printables and MakerWorld are enabled.
- **Marketplace unavailable**: a provider failure is shown in Models and logged by the proxy; `/health` only reports configured providers, not API connectivity.
- **Thingiverse unavailable**: `api.thingiverse.com` can answer servers with a Cloudflare bot challenge (HTTP 403, seen December 2026) even with a valid token. The proxy log says so; it does not try to get around the block. Remove `THINGIVERSE_TOKEN` to hide the provider.
- **Camera blank**: the app shows the proxy's error; the proxy needs to reach the printer on port 322, and the printer's "LAN mode liveview" must be on.
- **Slicing fails**: the error text is shown in the app; check `docker compose logs`.
- **“The bed is warm” during preview**: this is a slicer warning about the programmed bed temperature, not the live temperature. LANtern now labels it explicitly and shows a recent live bed reading when available. OrcaSlicer compares G-code `M140`/`M190` targets to the filament’s vitrification temperature; it does not inspect your printer’s current bed.
- **Certificate changed error**: remove the printer's entry from `printer_pins.json` in the `lantern-data` volume.

## Verification status and known limits
- **Firmware target, not a compatibility guarantee:** Bambu's [X1/X1C release history](https://wiki.bambulab.com/zh/x1/manual/X1-X1C-firmware-release-history) lists 01.12.01.00 and documents Developer Mode from 01.08.05.00. Its [Developer Mode guide](https://wiki.bambulab.com/zh/knowledge-sharing/enable-developer-mode) says LAN mode opens MQTT, live view, and FTP; it does not specify every command. See the [accessible release-history mirror](https://github.com/kuaner/bambu-wiki/blob/3fa99cd7ad603e8f0c2e1d1102ed2de66045677d/pages/zh/x1/manual/X1-X1C-firmware-release-history.md) and [guide mirror](https://github.com/kuaner/bambu-wiki/blob/3fa99cd7ad603e8f0c2e1d1102ed2de66045677d/pages/zh/knowledge-sharing/enable-developer-mode.md).
- **Verified on an X1C with 01.12.01.00:** MQTT status, motion and fan controls, SD card listing and file info, upload, camera and printing from the physical iPhone (confirmed by the owner). This printer has no `/cache` folder (uploading there fails with FTPS 553), so uploads go to the storage root. **Not independently verified:** changing printer options, AMS load/unload/editing, external spool commands, calibration, or the new SD-card delete/rename controls.
- Live marketplace search worked for Printables, MyMiniFactory and Cults3D. Thingiverse was blocked. In-app browser downloads are not yet verified against each site.
- Marketplace changes are based on community clients for [Printables](https://github.com/Danial-Changez/Nexus/blob/5a0b836b365077747c53a050dd334d07d1c240d6/server/models/printables.ts), [Printables downloads](https://github.com/GLechevalier/OpenGalatea/blob/76efbd933996f5bf33ab5321891804339fcae707/src/tools/printables_mcp.py), [Thingiverse](https://github.com/hanwol525/3d-scraper/blob/e613a26a7ccb417be54cce28634667d66da8f42b/providers/thingiverse.py), [MyMiniFactory](https://github.com/codeofaxel/Kiln/blob/d93f53c70d6149989f7c1f44a2df31d383c31cf0/kiln/src/kiln/marketplaces/myminifactory.py) and [Cults3D](https://github.com/Danial-Changez/Nexus/blob/5a0b836b365077747c53a050dd334d07d1c240d6/server/models/cults3d.ts). APIs, sort options and authorization can change.
- Adult filtering depends on each site's response and is **not a parental-control guarantee**. Printables and Cults3D results with unknown safety are excluded by default; Thingiverse and MyMiniFactory may omit safety information. Search with adult content enabled can still be limited by provider policies.
- The UI disables mapping for nonstandard AMS units such as AMS-HT. Drying is explicitly gated on firmware capability and remains hardware-unverified. Calibration and AMS settings remain community-derived and unverified on this firmware; use caution.
- Firmware updates: LANtern stages official X1 offline packages; the printer touchscreen starts installation. The MQTT button is shown only below 01.08.05.00 and is documented for Chinese region-locked X1 printers, not global/US models. Bambu Cloud account features are not implemented. Remote access needs your own VPN. K values are shown when reported; LANtern does not claim to write printer-side K profiles.
- Firmware staging preserves Bambu’s original ZIP filename and does not unzip it. The printer must be idle, and the SD card must not report missing. The update is only started from the printer touchscreen. The MQTT button additionally requires explicit confirmation that the printer is region-locked; it is not shown for 01.08.05.00 or newer.
- MakerWorld search uses the website's unofficial search service and may break. Thangs answers servers with a Cloudflare bot challenge, so it is browser-only, as are Nexprint, MakerOnline and Creality Cloud.
- Painting supports STL and unsliced 3MF meshes, up to four colours of the same material. It is not a full 3D editor; multi-material 3MFs and pre-sliced files are still supported by the existing filament mapping.
- Push while the app is closed requires the proxy monitor and ntfy; Live Activity push additionally needs your APNs key. Apple accepted a test push (HTTP 200); display on the phone was not confirmed.
- Skipping objects is built on the community-documented `skip_objects` command; object listing is verified, the command itself has **not** been tried on the printer.
- Inventory deduction is a slicer-based estimate scaled by confirmed progress; it cannot measure actual extrusion. Correct failed/stopped usage in History.
- Multi-printer routing and profile selection are implemented; only the X1C was available for hardware verification. The queue never starts a job automatically. Extra printers sharing one proxy can register separate Live Activity tokens by serial; each printer must be opened on the phone so it can register, and Apple delivery for a second physical printer has not been verified.
- Firmware flashing and marketplace account/cloud features are not implemented. AMS drying controls are experimental and require explicit confirmation; they are based on community protocol documentation and have not been tested on AMS-HT/AMS 2 Pro hardware. LANtern does not add camera-based failure detection.
- The model editor now adds, renames and deletes project plates, moves objects between them, and deletes objects. It also keeps an undo history within the editing session. AMS drying time and K values are displayed when reported. Drying controls require firmware capability bit 5 and explicit confirmation; no physical AMS-HT/AMS 2 Pro was available to verify them. Print requests recognize numeric rejection replies and time out across all printers.
- Transform / duplicate includes an interactive 3D preview. Painting offers a separate support mode (erase, enforce, block); it writes Orca’s `paint_supports` data without replacing existing colour paint.

### Hardware acceptance checklist
With the printer supervised, bed clear, and no active job: enable LAN-only mode and Developer Mode;
enable LAN live view separately if wanted. Enter IP, serial and access code, then check connection,
temperature and AMS status against the printer screen. List the SD card and start live view. Send a
small test print with a known standard AMS slot; verify upload and actual print start at the printer.
Test pause/resume and reprint only after the first print works. Do not rely on manual movement,
calibration, AMS settings, inventory deductions or unattended printing until independently verified.
To check **Skip objects**, print two small objects on one plate and skip one after the first few layers;
confirm that the other keeps printing.
