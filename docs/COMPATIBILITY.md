# Hardware and feature compatibility

LANtern is designed for Bambu printers in **LAN-only mode with Developer Mode on**. The X1 Carbon is the primary verified target; do not assume another printer or firmware behaves identically.

| Feature | Status |
|---|---|
| X1C MQTT status, camera, SD listing and upload | Verified on firmware 01.12.01.00 |
| X1C physical iPhone printing | Confirmed by the owner |
| Printer options, AMS load/unload/edit, external spool | Implemented; not independently verified |
| AMS-HT / AMS 2 Pro drying | Experimental; gated on reported firmware capability and explicit confirmation; no physical unit tested |
| Firmware staging | Official X1 offline package can be staged unchanged to the SD card; touchscreen starts installation |
| MQTT firmware update | Experimental, shown below 01.08.05.00 only; documented for Chinese region-locked X1 models, not global/US |
| Second physical printer / fleet APNs | Not verified; token isolation and configuration are tested |
| Slicing and 3D editing | Tested in software; physical output depends on model and filament |
| Marketplace downloads | Provider-dependent; Cults3D has no download API; some sites require browser login |
| Download manager and recovery guidance | Software-tested; marketplace resume support depends on WebKit and the site; recovery never sends printer commands |
| Accessibility | Primary actions have labels and hints; Simulator smoke tests cover all tabs, not a full VoiceOver audit on hardware |
| Mesh validation / repair | Software-tested; removes degenerate triangles only, not a guarantee that a model is watertight |
| First-layer review / offline reprint | Manual review and cached metadata; offline reprint cannot verify SD file existence |
| Watch companion / iPad | Watch sources are read-only and optional; iPad uses an adaptive sidebar on supported iOS versions |
| Custom filament profiles / calibration history | Software-tested; custom profiles are sent per slice; calibration requests are not proof of completion |
| HMS guidance / offline search | Guidance is generic and links to Bambu; offline search uses cached metadata and thumbnails, not live availability |
| Telemetry and camera freshness | Stale printer status and camera frames are labeled; partial AMS and progress reports preserve known values |
| Timeline, AMS trends and offline help | Local, read-only collection; no printer commands are sent for sampling or guidance |

## Safety

Never start, resume, heat or move a printer without supervision when testing a new command. LANtern never automatically starts a queued job or powers a printer off. SD deletion and rename require explicit actions. The proxy uses FTPS certificate pinning and the phone MQTT client pins the printer’s self-signed certificate on first use; reset a pin only after verifying an intentional certificate change. Use a trusted LAN.

## Sources

- [Bambu Developer Mode](https://wiki.bambulab.com/en/knowledge-sharing/enable-developer-mode)
- [X1/X1C firmware history](https://wiki.bambulab.com/en/x1/manual/X1-X1C-firmware-release-history)
- [Bambu flow dynamics calibration](https://wiki.bambulab.com/en/software/bambu-studio/calibration_pa)
- [OrcaSlicer bed-temperature warning implementation](https://github.com/SoftFever/OrcaSlicer/blob/v2.5.5/src/libslic3r/GCode/GCodeProcessor.cpp)
- [Community AMS drying protocol reference](https://github.com/lcCode-dev/BambuDry/blob/main/docs/PROTOCOL.md) (not official; hardware-unverified)
