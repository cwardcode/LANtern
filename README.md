# LANtern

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
| Files | History with thumbnails and one-tap **reprint**; browse the SD card (reprint any `.3mf`, play timelapse videos); **import** STL/3MF/STEP/ZIP files, from Files or the in-app model browser |
| Models | Browse popular/newest and search all enabled sites at once, infinite scroll, NSFW toggle, **favourites** |
| Printing | Pick file and material → optional layer height / infill / supports → slice on the proxy (results are **cached**) → per-filament AMS mapping (auto-suggested) → print options (bed leveling, flow, vibration, first-layer inspection, timelapse) → upload → start |
| Tools | Jog X/Y/Z, home, extrude/retract, calibration, G-code console (wrench icon on the Printer tab) |
| Inventory | Track spools by weight, assign them to AMS slots; prints deduct estimated usage; warnings for shortfalls and low spools |
| Alerts | Local notifications (finished/failed/paused, low AMS filament); plain-English **HMS** explanations; Live Activity + home-screen widget |
| Push relay | The proxy can watch the printer 24/7 and push to your phone via ntfy, fire a Home Assistant webhook, and publish HA sensors over MQTT |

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
`.env` options:

| Variable | Purpose |
|---|---|
| `LANTERN_TOKEN` | Shared secret the app sends (recommended). Leave empty to disable auth. |
| `THINGIVERSE_TOKEN` | Enables Thingiverse ([app token](https://www.thingiverse.com/developers)) |
| `MYMINIFACTORY_KEY` | Enables MyMiniFactory ([API key](https://www.myminifactory.com/settings/developer)) |
| `CULTS3D_USER`, `CULTS3D_KEY` | Enables experimental Cults3D search (your username and an [API key](https://cults3d.com/en/api/keys)); download on Cults3D and import the file |

Printables and MakerWorld need no key. `/health` lists the enabled providers. The first build downloads OrcaSlicer
and takes several minutes. Do not expose port 8787 to the internet; the camera URL carries the access code.
On first contact the proxy pins the printer's TLS certificate in the `lantern-data` volume
(`printer_pins.json`); delete the entry if you reset the printer.
The iPhone MQTT client currently accepts the printer's self-signed certificate without pinning;
use only a trusted LAN. The proxy uses HTTP by default, so credentials and tokens are visible to
other devices on the network path.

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
- **Home Assistant webhook**: create an automation with a *Webhook* trigger (ID `lantern`) to react to print events.
- **Home Assistant MQTT**: with the MQTT integration enabled, LANtern publishes discovery messages, so printer sensors (state, progress, temperatures, ETA) appear automatically.

### 2. Build the iPhone app
Requires a Mac with Xcode 15+ and a free Apple ID (paid account not required for personal devices).
```
brew install xcodegen
cd LANtern/ios
xcodegen            # generates LANtern.xcodeproj (adds the CocoaMQTT package)
open LANtern.xcodeproj
```
Don't run a build made with `CODE_SIGNING_ALLOWED=NO`: it can't use the Keychain, so the access code is
forgotten on restart.
Set your team when generating, so it survives the next `xcodegen`: `DEVELOPMENT_TEAM=YOURTEAMID xcodegen`
(or pick it in *Signing & Capabilities* for both targets). If you aren't the repo owner, replace
`com.cwardcode.lantern` in `ios/project.yml` with your own identifier, including the app group and widget ID.
Plug in the iPhone, enable *Developer Mode* (iOS Settings → Privacy & Security), choose it as the run
destination and press **Run**. With a free Apple ID the app must be re-installed every 7 days.

Signing problems:
- *PLA Update available*: accept the latest agreement at developer.apple.com/account.
- *Profile doesn't match the application-groups entitlement*: in *Signing & Capabilities*, under App Groups,
  tick the group (or press ↻) for both targets.
On first launch, allow **Local Network** access and notifications.

**Live Activity / widget**: the project includes a `LANternWidgets` extension (lock-screen Live Activity and a home-screen widget). The Live Activity updates while the app is running (background updates would need APNs). The home-screen widget shares data through the App Group `group.com.cwardcode.lantern`, which may require a paid developer account; with a free Apple ID remove the two `entitlements` blocks from `project.yml` (the widget then shows "Open LANtern").

### 3. Configure the app
Settings tab:
1. **Find printer on network** (or type the IP), enter the **Access code**. Serial can stay blank.
2. Proxy URL, for example `http://homeassistant.local:8787`, plus the `LANTERN_TOKEN` if set.
3. Optionally turn on **Show adult (NSFW) models**.
4. **Save & reconnect**. The Printer tab should show *Connected*.

### 4. Print a model
Models → pick a model → **Download from website** → tap the site's download button → choose material and
build plate → **Slice** → check the filament assignments → **Start print**. Models that are already sliced `.gcode.3mf` skip slicing.
The app reports **Print request sent**, not confirmation: check the printer's screen or status
to verify it actually started. History and estimated inventory deductions occur when the request
is sent, even if the printer subsequently rejects it.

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

## Development
```
cd proxy && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt && .venv/bin/pytest
cd ios && swift test          # LANternKit (protocol, parsing, AMS mapping, client)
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
- **Certificate changed error**: remove the printer's entry from `printer_pins.json` in the `lantern-data` volume.

## Verification status and known limits
- **Firmware target, not a compatibility guarantee:** Bambu's [X1/X1C release history](https://wiki.bambulab.com/zh/x1/manual/X1-X1C-firmware-release-history) lists 01.12.01.00 and documents Developer Mode from 01.08.05.00. Its [Developer Mode guide](https://wiki.bambulab.com/zh/knowledge-sharing/enable-developer-mode) says LAN mode opens MQTT, live view, and FTP; it does not specify every command. See the [accessible release-history mirror](https://github.com/kuaner/bambu-wiki/blob/3fa99cd7ad603e8f0c2e1d1102ed2de66045677d/pages/zh/x1/manual/X1-X1C-firmware-release-history.md) and [guide mirror](https://github.com/kuaner/bambu-wiki/blob/3fa99cd7ad603e8f0c2e1d1102ed2de66045677d/pages/zh/knowledge-sharing/enable-developer-mode.md).
- **Partly verified** on an X1C with 01.12.01.00 (iOS 26.5 Simulator, not a physical iPhone): MQTT status, motion and fan controls, SD card listing and file info, upload, and the camera. This printer has no `/cache` folder (uploading there fails with FTPS 553), so uploads go to the storage root. **Not verified:** changing printer options, print start, AMS load/unload and editing, external spool commands, calibration.
- Live marketplace search worked for Printables, MyMiniFactory and Cults3D. Thingiverse was blocked. In-app browser downloads are not yet verified against each site.
- Marketplace changes are based on community clients for [Printables](https://github.com/Danial-Changez/Nexus/blob/5a0b836b365077747c53a050dd334d07d1c240d6/server/models/printables.ts), [Printables downloads](https://github.com/GLechevalier/OpenGalatea/blob/76efbd933996f5bf33ab5321891804339fcae707/src/tools/printables_mcp.py), [Thingiverse](https://github.com/hanwol525/3d-scraper/blob/e613a26a7ccb417be54cce28634667d66da8f42b/providers/thingiverse.py), [MyMiniFactory](https://github.com/codeofaxel/Kiln/blob/d93f53c70d6149989f7c1f44a2df31d383c31cf0/kiln/src/kiln/marketplaces/myminifactory.py) and [Cults3D](https://github.com/Danial-Changez/Nexus/blob/5a0b836b365077747c53a050dd334d07d1c240d6/server/models/cults3d.ts). APIs, sort options and authorization can change.
- Adult filtering depends on each site's response and is **not a parental-control guarantee**. Printables and Cults3D results with unknown safety are excluded by default; Thingiverse and MyMiniFactory may omit safety information. Search with adult content enabled can still be limited by provider policies.
- The UI disables control/mapping for nonstandard AMS units such as AMS-HT until their commands are verified. Calibration and AMS settings remain community-derived and unverified on this firmware; use caution.
- Not implemented from Bambu Handy: skipping objects mid-print, AMS drying, flow (K) profiles, firmware updates, and anything that needs Bambu's cloud (MakerWorld account, remote access away from home).
- MakerWorld search uses the website's unofficial search service and may break. Thangs answers servers with a Cloudflare bot challenge, so it is browser-only, as are Nexprint, MakerOnline and Creality Cloud.
- Slicing uses one material for the whole model; true multi-colour from a single-colour model isn't supported (multi-colour 3MFs and pre-sliced files work, and you can map each filament to a slot).
- Push while the app is closed requires the proxy monitor and ntfy; Live Activities update only while the app runs.
- Inventory deduction uses the slicer's estimate when a request is sent and does not detect rejected or failed prints.

### Hardware acceptance checklist
With the printer supervised, bed clear, and no active job: enable LAN-only mode and Developer Mode;
enable LAN live view separately if wanted. Enter IP, serial and access code, then check connection,
temperature and AMS status against the printer screen. List the SD card and start live view. Send a
small test print with a known standard AMS slot; verify upload and actual print start at the printer.
Test pause/resume and reprint only after the first print works. Do not rely on manual movement,
calibration, AMS settings, inventory deductions or unattended printing until independently verified.
