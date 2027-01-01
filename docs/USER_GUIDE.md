# User guide

[Documentation index](../README.md) · [Compatibility](COMPATIBILITY.md) · [Troubleshooting](TROUBLESHOOTING.md)

## Printer and AMS

- **Printer** shows status, progress, ETA, temperatures, fans, speed, light, camera and HMS alerts.
- **Filament** shows standard AMS trays, detected spools, inventory and maintenance information.
- Pause, resume, stop, temperature and movement controls act on the selected printer. Confirm the printer name before using them.
- The app does not automatically start a queued job or change a running job’s filament mapping.

## Find and download models

1. **Models**: browse or search enabled marketplaces. Use the globe menu for sites that require a browser.
2. Open a model and tap **Download from website**. Sign in or complete the site’s check yourself if required.
3. Tap the site’s download button. LANtern supports STL, 3MF, STEP and ZIP.
4. Open **Models → Downloads** or **Files → Downloads** to see progress when reported, failures, retry options and saved status.
5. By default, completed downloads are copied to **Files → Library**. Turn off **Settings → Model downloads → Save downloads to local library** to keep them only in Downloads.

If WebKit provides resume data, **Retry** resumes automatically. Otherwise it reopens the site and asks you to tap its download button again. Download history is local to the phone and is not included in backups; saved library files are included when model files are selected for export.
Swipe a completed or failed download to remove its download copy. Removing it does not delete a separately saved library model.

## Slice and print

1. In **Files → Import**, choose a file or use a downloaded model.
2. Choose material, filament profile, plate and slicing options; optionally transform or paint.
3. Slice and review plate, time, weight and warnings. Use **Inspect layer toolpaths** for a projection, not collision detection.
4. Map each filament to an AMS slot or external spool. Resolve blockers and review shortfalls.
5. Tap **Start print** only after physically checking the printer and build plate.

The app distinguishes an MQTT request from printer confirmation. Check the touchscreen or live status before assuming a job started.

## Interrupted prints and recovery

If LANtern sees an interrupted or ambiguous attempt, the Printer tab offers **Review recovery**. History also exposes **Recovery** for failed, paused or unconfirmed records.

The screen separates:

- **Confirmed:** for example, the printer previously confirmed the job started and its last recorded progress/layer.
- **Unknown:** current state, physical attachment, cause or outcome when telemetry is missing or ambiguous.
- **What to check:** printer touchscreen, HMS alert, adhesion, filament path and obstructions.

LANtern does **not** resume, restart, heat or move from this screen. Follow the printer’s own power-loss recovery prompt when present. An idle printer with an old job name does not prove that a print finished.

## History, inventory and backups

- Swipe a history row for notes, usage corrections, saved settings or recovery.
- Journal notes can include outcome ratings, photos and linked spool information.
- Inventory estimates are based on slicer grams and confirmed progress, not measured extrusion.
- **Settings → Backup & restore** includes history and journal photos. Credentials are excluded and must be re-entered.

## Accessibility

LANtern supports VoiceOver labels for primary actions, text-based states alongside colours, and Dynamic Type for primary text. The Files section menu provides an alternative to horizontal scrolling. Destructive printer actions require confirmation; recovery guidance itself sends no printer commands.
