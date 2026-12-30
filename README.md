# LANtern

A Bambu Handy-style iPhone app for printers in **LAN-only mode** (developer mode on), plus a small Docker
service that searches model sites and slices with OrcaSlicer. Built for an X1C with AMS.

```
iPhone app ──MQTT/TLS :8883──▶ printer         (status, controls, AMS, start print)
    │
    └─HTTP─▶ lantern-proxy (home server) ──FTPS :990──▶ printer   (file upload)
                 ├─ search: Printables, Thingiverse
                 └─ slice: OrcaSlicer CLI → .gcode.3mf
```

## Proxy
```
cp .env.example .env   # optional: LANTERN_TOKEN, THINGIVERSE_TOKEN
docker compose up -d --build
curl localhost:8787/health
```
Printables works without a key; Thingiverse is enabled when `THINGIVERSE_TOKEN` is set.
The proxy never stores the printer access code; the app sends it per upload.
Printables uses an unofficial GraphQL API and may need query updates.

## iOS app
Requires Xcode 15+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen):
```
cd ios && xcodegen && open LANtern.xcodeproj
```
Enter the printer IP, serial and access code (Settings on the printer), and the proxy URL.
Core logic lives in `LANternKit` (`swift test`).

## Status
Implemented: card-based UI with live status ring, job controls, temperature targets, speed, fans, light,
AMS spool view with load/unload/edit, multi-site model search, slicing, **per-filament AMS mapping**
(auto-suggested by material and color), upload and start print, **printer discovery** (subnet scan on :8883,
serial auto-detected), and **local notifications** for finished/failed/paused prints.
The proxy pins the printer's TLS certificate on first use (`printer_pins.json`) and rejects later changes.

Not yet: live camera, SD-card file browser, push notifications while the app is suspended (iOS limits
background MQTT).
The iOS code was written without a Swift toolchain and has not been compiled or run against hardware.
