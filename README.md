# LANtern

<p align="center"><img src="ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="110" alt="LANtern app icon"></p>

<p align="center"><strong>Local-first 3D printing for iPhone.</strong><br>
Monitor, slice and print to Bambu Lab printers without Bambu Cloud.</p>

LANtern combines a SwiftUI iPhone app with a FastAPI/OrcaSlicer Docker proxy. It is designed for Bambu printers in **LAN-only mode with Developer Mode enabled**. The X1 Carbon is the primary verified target; see [compatibility](docs/COMPATIBILITY.md) before relying on another printer or firmware.

## Start here

| Guide | What it covers |
|---|---|
| [Setup](docs/SETUP.md) | Printer preparation, Docker, proxy token, Xcode, iPhone installation, Simulator and updates |
| [User guide](docs/USER_GUIDE.md) | Models, downloads, slicing, AMS, print history, recovery and accessibility |
| [Operations](docs/OPERATIONS.md) | Proxy configuration, notifications, APNs, backups, data locations and upgrades |
| [Troubleshooting](docs/TROUBLESHOOTING.md) | Connection, camera, downloads, slicing, certificates and recovery |
| [Compatibility](docs/COMPATIBILITY.md) | Firmware, physical verification, safety and known limits |
| [Development](docs/DEVELOPMENT.md) | Architecture, tests, Simulator smoke checks and contributing |
| [Full reference](docs/REFERENCE.md) | Detailed original walkthrough, configuration and hardware checklist |

## What you can do

- View printer state, temperatures, fans, AMS, HMS alerts and live camera.
- Search model marketplaces, download through their websites, manage downloads and save files to the local library.
- Slice STL, 3MF, STEP and ZIP files with OrcaSlicer; preview plates, inspect toolpaths, paint colours and compare G-code.
- Map filaments to standard AMS slots, track spools, review print preflight and explicitly start or reprint.
- Track print outcomes, notes, photos and recovery guidance. LANtern never automatically resumes or restarts a print.
- Manage a manual per-printer queue, maintenance reminders and backups.
- Review first layers manually, compare repeat attempts, batch-slice queued models and keep model revisions.
- Validate meshes, import files from the iOS Share Sheet, use an adaptive iPad layout and optionally build the read-only watch companion.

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
<p align="center">
  <a href="docs/screenshots/downloads.png"><img src="docs/screenshots/downloads.png" width="190" alt="Model download manager"></a>
  <a href="docs/screenshots/recovery.png"><img src="docs/screenshots/recovery.png" width="190" alt="Interrupted print recovery"></a>
</p>

These are Simulator screenshots using fictional data, not live printer captures. See [Development](docs/DEVELOPMENT.md) to regenerate them.

## Safety and verification

LANtern does not implement Bambu Cloud accounts, automatic queue starts or unattended recovery. Firmware staging is separate from installation on the printer touchscreen. The [compatibility guide](docs/COMPATIBILITY.md) distinguishes software tests from physical verification and lists experimental features.

## License

No license file is currently included; confirm intended licensing before redistribution.
