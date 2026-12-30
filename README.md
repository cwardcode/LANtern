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
| Status | Progress ring, ETA, layer, state, nozzle/bed/chamber temps, fans, speed, light, HMS alerts |
| Controls | Pause/resume/stop (with confirm), speed profile, light, fans, temperature targets, home |
| AMS | Spool view with remaining %, humidity, load/unload, edit material and colour, external spool |
| Camera | Live view (inline + full screen) |
| Files | History with thumbnails and one-tap **reprint**; browse the SD card (reprint any `.3mf`, play timelapse videos); **import** your own STL/3MF/STEP (e.g. downloaded from MakerWorld) |
| Models | Browse popular/newest and search all enabled sites at once, infinite scroll, NSFW toggle, **favourites** |
| Printing | Pick file and material → optional layer height / infill / supports → slice on the proxy (results are **cached**) → per-filament AMS mapping (auto-suggested) → print options (bed leveling, flow, vibration, first-layer inspection, timelapse) → upload → start |
| Tools | Jog X/Y/Z, home, extrude/retract, calibration, AMS RFID settings, G-code console (wrench icon on the Printer tab) |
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
| `CULTS3D_USER`, `CULTS3D_KEY` | Enables Cults3D (your username and an [API key](https://cults3d.com/en/api/keys)); only free models can be downloaded |

Printables needs no key. `/health` lists the enabled providers. The first build downloads OrcaSlicer
and takes several minutes. Do not expose port 8787 to the internet; the camera URL carries the access code.
On first contact the proxy pins the printer's TLS certificate in the `lantern-data` volume
(`printer_pins.json`); delete the entry if you reset the printer.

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
In Xcode: select the **LANtern** target → *Signing & Capabilities* → pick your Team and set a unique bundle
identifier → plug in the iPhone (enable *Developer Mode* in iOS Settings → Privacy & Security) → choose it as
the run destination → **Run**. With a free Apple ID the app must be re-installed every 7 days.
On first launch, allow **Local Network** access and notifications.

**Live Activity / widget**: the project includes a `LANternWidgets` extension (lock-screen Live Activity and a home-screen widget). Select the *LANternWidgets* target and set the same Team. The Live Activity updates while the app is running (background updates would need APNs). The home-screen widget needs an **App Group** (`group.<your bundle id>`) added to both targets in *Signing & Capabilities*, which may require a paid developer account; without it the Live Activity works but the widget shows "Open LANtern".

### 3. Configure the app
Settings tab:
1. **Find printer on network** (or type the IP), enter the **Access code**. Serial can stay blank.
2. Proxy URL, for example `http://homeassistant.local:8787`, plus the `LANTERN_TOKEN` if set.
3. Optionally turn on **Show adult (NSFW) models**.
4. **Save & reconnect**. The Printer tab should show *Connected*.

### 4. Print a model
Models → pick a model → choose file and material → **Slice model** → check the filament assignments →
**Start print**. Models that are already sliced `.gcode.3mf` skip slicing.

Sites without a public API (MakerWorld, Thangs) are not searchable. Download the file in Safari, then use **Files → Import**.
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
- **No models**: open `http://server:8787/health`; with no tokens only Printables is enabled.
- **Camera blank**: the proxy needs to reach the printer on port 322, and the printer's "LAN mode liveview" must be on.
- **Slicing fails**: the error text is shown in the app; check `docker compose logs`.
- **Certificate changed error**: remove the printer's entry from `printer_pins.json` in the `lantern-data` volume.

## Verification status and known limits
- Verified: proxy unit tests (18), Docker image build and a real OrcaSlicer slice inside the container, `LANternKit` tests (12) on Linux.
- **Not verified**: the SwiftUI app (only syntax-checked; needs Xcode, expect compile fixes on first build), the widget extension, and any traffic to a real printer, ntfy, Home Assistant or the Printables/Thingiverse/MyMiniFactory/Cults3D APIs (no network access during development). Cults3D's GraphQL fields and Printables' NSFW/sort arguments are unconfirmed; the proxy retries without them if rejected.
- Calibration bit flags and AMS settings commands come from community documentation; verify on your firmware.
- Thangs and MakerWorld have no usable public API; use file import.
- Slicing uses one material for the whole model; true multi-colour from a single-colour model isn't supported (multi-colour 3MFs and pre-sliced files work, and you can map each filament to a slot).
- Push while the app is closed requires the proxy monitor and ntfy; Live Activities update only while the app runs.
- Inventory deduction uses the slicer's estimate and does not detect failed prints.
