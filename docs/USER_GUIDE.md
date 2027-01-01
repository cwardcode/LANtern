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

## Additional workflows

- **First-layer review:** when a matching print reports layer 1, tap **Review first layer**. Mark Good, Needs attention or Stop and inspect. The last choice records a decision; it does not stop the printer.
- **Repeat attempts:** History → **Compare attempts** compares two selected attempts’ outcomes, presets, plate and usage.
- **Offline reprint:** History can reuse cached file details when the proxy is unavailable. It cannot verify that the SD file still exists; inspect the printer before retrying.
- **Batch slicing:** Files → Queue → **Batch slice** slices selected queued models with an optional preset. It never uploads or starts a print.
- **Mesh validation:** Import → **Validate mesh** reports open, non-manifold, degenerate, disconnected and very short edges plus suspicious units. Repair removes degenerate triangles only; holes and non-manifold geometry still need inspection.
- **Model revisions:** transformed or painted local models are saved as revisions. Files → Library → swipe a model → **Revisions** lets you restore one; the current model is saved before restore.
- **Share Sheet:** from Safari or Files, choose LANtern for STL, 3MF, STEP or ZIP. The next time LANtern is active it imports shared files to the local library.
- **Analytics:** Files → **Analytics** reports completed outcomes, estimated usage and elapsed versus slicer-estimated hours. Unconfirmed attempts are excluded from success rate.
- **Printer alerts:** Settings → **This printer’s alerts** has independent finished/failed/runout, quiet-hours and escalation settings.
- **Filament reorder:** edit a spool’s reorder threshold. The Filament tab lists spools at or below that threshold with vendor information; LANtern never places an order.
- **Room sensor:** optionally enter a Home Assistant state URL and bearer token in Settings. Only configured temperature/humidity fields are displayed. The token is stored in the iPhone Keychain.
- **Support bundle:** Diagnostics → **Export support bundle** exports redacted versions, firmware, results and slicer filament settings, not access codes or tokens.
- **iPad/watch:** iPad uses an adaptive sidebar on supported iOS versions. The optional watch app and complication show read-only printer status; they do not send controls.
- **Custom filament profiles:** Import → **Import filament profile** accepts Orca JSON, including exported profiles. LANtern shows the inherited profile, compatibility warning and app overrides. Profiles stay on the phone and are sent only for slices that select them.
- **HMS resolution:** tap **What to check** on an alert for safe guidance and notes. **Alert history** records first/last sightings, recurrences and clearing when the printer explicitly reports an empty list.
- **Calibration history:** Tools → **Calibration history** records requests and manual results/notes. A request is not proof that calibration completed.
- **Offline model cache:** recent search results and thumbnails are cached for seven days. When search fails, LANtern shows cached results and labels them as potentially stale.
- **Failure investigation:** History → swipe a failed/stopped/unconfirmed print → **Why?** combines printer events, your notes and camera captures.
- **Known-good baseline:** swipe a finished local or marketplace print → **Set baseline**. Comparison automatically selects that baseline when you choose a later attempt.
- **Printer-safe presets:** save a printer model and nozzle with a preset; applying it elsewhere shows a warning.
- **AMS confidence:** spool details show whether grams came from manual entry, AMS percentage or local usage estimates.
- **Timelapses:** Files → SD card → **Timelapses only** filters video files; file rows show size and modification information.
- **Print quality:** rate adhesion, stringing, warping or a clean result in History → Notes. Previous ratings surface when reopening a model.
- **Provenance:** Import → **Settings provenance** separates the selected profile from explicit app overrides.
- **Retry safety:** failed, stopped and unconfirmed records show file verification and checksum changes, and require explicit retry confirmation.
- **Cost report:** Files → Analytics → **Cost report** groups by model or material and labels estimates versus recorded duration.
- **Saved history filters:** save a filter name and reopen it from History → Filters; swipe to delete saved filters. Groups lists model titles for quick filtering.
- **Known-good recipes:** model bundles can store setup notes. History → swipe → **Recipe** edits reusable instructions for local and marketplace prints; failure investigation shows them and the known-good baseline when available. **Use baseline settings** opens reprint review without starting a print.
- **Model print workflow:** Files → Library → swipe a model → **Print workflow** shows revisions, recent attempts and a known-good print. **Print again** opens review without starting a print. Marketplace models show the same action when a successful attempt exists.
- **First-layer review:** when a tracked print reaches layer one, LANtern offers a review and can notify you. The screen shows a saved snapshot when available or lets you capture one and start live view. **Good** and **Needs attention** are manual observations; neither sends a printer command.
- **Closed-app notifications:** Settings → Diagnostics shows iPhone notification and Live Activity permissions, APNs token counts, Apple acceptance and token invalidations. Apple acceptance does not prove an alert appeared. Reopen LANtern after a token is invalidated so iOS can provide a fresh one.
- **Dashboard idle state:** when no job name is reported, stale completion, ETA and layer details are hidden. A named completed job still shows 100%.
- **Known-good comparison:** set a baseline from a finished print, including older prints without a model ID. Comparisons select it automatically for matching attempts.
- **AMS confidence:** spool details distinguish manual weights, AMS-reported estimates and local usage estimates. They do not imply a scale measurement.
- **Ready-to-print summary:** the print screen lists printer, file, plate, filament and nozzle and separates blockers from warnings.
- **History filters:** search print titles/notes and filter outcome, material, spool, date or printer.
- **Preset conflicts:** applying a saved preset shows settings that differ from current choices; printer/nozzle incompatibility is separately warned.
- **Read-only diagnostics:** shows phone-to-printer MQTT, phone-to-proxy and proxy-to-camera separately; camera checks read a frame and do not send printer commands.
- **Failure evidence:** History → Why? combines the recorded printer timeline with notes and camera captures for that attempt.
- **Known-good comparisons:** select a finished attempt as baseline; comparison highlights changed preset values.
- **Timelapses:** Files → SD card → Timelapses opens the folder directly when found; videos can be exported from the context menu.
- **Printer timeline:** dashboard menu → **Printer timeline** shows local state transitions, reconnects, HMS events and manual notes.
- **AMS trends:** Filament → **Trends** charts humidity and temperature from reports received by the phone. It does not request extra printer commands.
- **Dashboard:** dashboard menu → **Customize dashboard** hides or reorders cards for the selected printer.
- **Model bundles:** swipe a local model → **Project bundle** to save notes, a preset and reference links alongside revisions.
- **Knowledge base:** Settings → **Knowledge base** stores personally verified notes searchable by title, text or model/HMS tag.
- **Offline help:** Settings → **Offline help** caches selected Bambu guide text for later reading; it is labeled with its fetch date.
