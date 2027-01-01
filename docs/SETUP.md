# Setup

[Documentation index](../README.md) · [Operations](OPERATIONS.md) · [Troubleshooting](TROUBLESHOOTING.md)

## Requirements

- Bambu printer in LAN-only mode with Developer Mode enabled; X1C is the primary verified target.
- iPhone running iOS 17 or newer.
- A Docker host that can reach the printer’s LAN.
- macOS with Xcode 15+ and XcodeGen to build and install from source.

## 1. Prepare the printer

1. On the printer: **Settings → WLAN**. Note the IP and access code.
2. Enable **LAN Only Mode** and **Developer Mode**.
3. Enable LAN live view separately if you want the camera.
4. Note the serial number if available; LANtern can detect it from MQTT.

## 2. Start the proxy

```bash
git clone https://github.com/cwardcode/LANtern.git
cd LANtern
cp .env.example .env
openssl rand -hex 32
```

Put the generated value in `.env` as `LANTERN_TOKEN`; enter the same value on the iPhone. To enable the separate browser admin interface, run `openssl rand -hex 32` again and put that **different** value in `.env` as `LANTERN_ADMIN_TOKEN`. Do not commit `.env`.

```bash
docker compose up -d --build
curl http://localhost:8787/health
curl http://localhost:8787/ready
```

The first build downloads OrcaSlicer and can take several minutes. The proxy uses HTTP on the LAN; do not expose port 8787 publicly. The container runs non-root. When upgrading an older named volume owned by root:

```bash
docker compose run --rm --user root --entrypoint chown lantern-proxy lantern:lantern /data
```

See [Operations](OPERATIONS.md) for variables, notifications, APNs, upgrades and backups. The [backend admin interface](OPERATIONS.md#backend-admin-ui) is available at `http://YOUR_SERVER_IP:8787/admin` on a trusted LAN; it manages the proxy only, not the printer.

## 3. Build and install on iPhone

```bash
cd ios
DEVELOPMENT_TEAM=YOUR_TEAM_ID xcodegen
open LANtern.xcodeproj
```

1. Select scheme **LANtern** and your iPhone.
2. Select your team under **Signing & Capabilities** for the app and widget.
3. Press **Run** (⌘R).
4. If iOS asks, allow Local Network and notifications. With a free Apple ID, trust the developer in **Settings → General → VPN & Device Management**.

For command-line installation:

```bash
xcrun devicectl list devices
xcodebuild -project LANtern.xcodeproj -scheme LANtern \
  -destination 'platform=iOS,name=YOUR IPHONE NAME' \
  -derivedDataPath build -allowProvisioningUpdates build
xcrun devicectl device install app --device DEVICE_IDENTIFIER \
  build/Build/Products/Debug-iphoneos/LANtern.app
```

Free Apple IDs require reinstallation about every seven days. A build with `CODE_SIGNING_ALLOWED=NO` is for Simulator compilation only; it cannot reliably persist Keychain credentials on a device.

## 4. Configure the app

1. **Settings → Printer**: enter IP and access code; serial may remain blank for discovery.
2. **Settings → Slicing proxy**: enter `http://YOUR_SERVER_IP:8787` and the same `LANTERN_TOKEN`.
3. Tap **Save & reconnect**.
4. Verify the printer’s state and temperatures against its touchscreen before using controls.

## Simulator

```bash
cd ios
xcodegen
xcodebuild -project LANtern.xcodeproj -scheme LANtern \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build build
xcrun simctl list devices available
xcrun simctl boot "iPhone 17"
xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/LANtern.app
xcrun simctl launch booted com.cwardcode.lantern
```

The Simulator can demonstrate UI; it is not physical-printer verification.
