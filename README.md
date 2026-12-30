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
Implemented: live status, job controls, temperatures, speed, fans, light, AMS view/load/unload/edit,
model search, slice, upload, and start print with AMS slot mapping (single filament).
Not yet: camera (RTSPS :322), SSDP discovery, multi-color AMS mapping UI, file browser/history, notifications.
The iOS code was written without a Swift toolchain and has not been compiled or run against hardware.
