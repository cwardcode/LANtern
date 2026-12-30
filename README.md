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
| Files | Browse the printer's SD card |
| Models | Browse popular/newest and search across all enabled sites at once, infinite scroll, NSFW toggle |
| Printing | Pick file and material → slice on the proxy → per-filament AMS mapping (auto-suggested) → upload → start |
| Alerts | Local notifications for finished/failed/paused prints (only while the app is running) |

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

### 3. Configure the app
Settings tab:
1. **Find printer on network** (or type the IP), enter the **Access code**. Serial can stay blank.
2. Proxy URL, for example `http://homeassistant.local:8787`, plus the `LANTERN_TOKEN` if set.
3. Optionally turn on **Show adult (NSFW) models**.
4. **Save & reconnect**. The Printer tab should show *Connected*.

### 4. Print a model
Models → pick a model → choose file and material → **Slice model** → check the filament assignments →
**Start print**. Models that are already sliced `.gcode.3mf` skip slicing.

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
- Verified: proxy unit tests, Docker image build, a real OrcaSlicer slice of an STL inside the container, `LANternKit` tests on Linux.
- **Not verified**: the SwiftUI app (only syntax-checked; needs Xcode) and any traffic to a real printer or to the Printables/Thingiverse/MyMiniFactory APIs (no network access during development). Cults3D's GraphQL field names and Printables' unofficial API are unconfirmed, and Printables' NSFW and sort arguments are unconfirmed; the proxy retries without them if rejected. Expect small fixes on first run.
- Background push is not possible without cloud; notifications only fire while the app is alive.
- Slicing uses one material for the whole model; multi-colour works for files already sliced or authored as multi-colour 3MF.
- The SD-card browser is read-only.

## Roadmap ideas
- Reprint from the SD card / print history, with timelapse and thumbnails
- Multi-colour slicing from a single-colour model (per-part filament assignment) and plate/profile options (layer height, infill, supports)
- Favourites, collections and a local slice cache
- Home Assistant integration (MQTT sensors, print-done automations) and a push relay for notifications while the app is closed
- Filament inventory with spool weight tracking and low-filament warnings
- Home-screen widget and Live Activity for print progress
- Maintenance/HMS error lookup with plain-language explanations
- More sources (Thangs, MakerWorld imports of files you've downloaded yourself)
