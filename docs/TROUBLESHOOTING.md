# Troubleshooting

[Documentation index](../README.md) · [Setup](SETUP.md) · [Compatibility](COMPATIBILITY.md)

| Symptom | Check |
|---|---|
| Printer offline or refused | Verify LAN-only/Developer Mode, IP and access code. Allow Local Network access in iOS Settings. Check the printer’s touchscreen. |
| Proxy returns 401 | Set the same `LANTERN_TOKEN` in the server `.env` and iPhone Settings; restart the proxy after changing it. |
| Proxy ready is false | Check `/ready`: Orca binary and profiles must be readable; inspect Docker logs and the non-root volume ownership. |
| Admin page unavailable or login rejected | Set a separate `LANTERN_ADMIN_TOKEN` in the server `.env` and restart; the phone API token is not an admin token. The admin session expires after one hour or a proxy restart. |
| Admin settings won’t save or don’t take effect | Editing requires `LANTERN_ENV_FILE` (Compose sets `/data/admin.env`). Check field ranges and volume permissions; restart after saving. Existing dashboard overrides take precedence over host `.env` values. |
| Admin shows no notification delivery | No retained event is not proof of failure. Check integration configuration and service events; the dashboard does not send test notifications. |
| Camera blank | Enable LAN live view separately. The proxy must reach port 322. Check Diagnostics and proxy logs. |
| Certificate changed | Verify an intentional printer reset/certificate change. Reset the phone pin in Settings and the corresponding proxy entry in `printer_pins.json` only after verifying. |
| Download failed or no progress | Some sites do not report total size. Retry from the download manager; if no resume data exists, reopen the site and tap download again. |
| Unsupported download | Use an STL, 3MF, STEP or ZIP file. For a ZIP with multiple models, select one in Import. |
| Thingiverse unavailable | The site can return a Cloudflare challenge to servers. Use its website or import a manually downloaded file. |
| Slicing fails | Check proxy readiness, profile availability and Docker logs. A marketplace download failure is separate from a slicer failure. |
| Bed warning in preview | This is a slicer warning about programmed bed temperature, not the live bed reading. |
| Interrupted print | Open **Review recovery**. LANtern never resumes automatically; follow the printer’s screen and inspect the model before deciding. |
| Corrupt saved data | LANtern preserves a `.corrupt` copy and surfaces the error. Restore a valid backup rather than overwriting it blindly. |

Do not send movement, heating or print commands while diagnosing an unfamiliar failure unless the printer is supervised and the action is explicitly approved.
