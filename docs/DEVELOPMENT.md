# Development

[Documentation index](../README.md) · [Compatibility](COMPATIBILITY.md)

## Layout

- `ios/App`: SwiftUI screens and app state.
- `ios/Sources/LANternKit`: protocol, models, download state, recovery guidance and proxy client.
- `ios/Tests/LANternKitTests`: Swift package tests.
- `ios/Widgets` and `ios/Shared`: Live Activity and widget.
- `proxy/app`: FastAPI, providers, OrcaSlicer, FTPS, MQTT, APNs and journal.
- `proxy/tests`: Python tests.

## Local validation

```bash
cd proxy
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/pytest

cd ../ios
swift test
xcodegen
xcodebuild -project LANtern.xcodeproj -scheme LANtern \
  -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
bash scripts/smoke.sh
```

The smoke script boots the default iPhone 17 Pro Simulator, installs the built app and captures all five tabs using fictional demo data. Pass another device identifier or screenshot output path as arguments. It does not send printer commands.

The default iPhone project includes the Share extension but not an embedded watch app, so it can build without a watchOS runtime. The optional watch target and complication are in `project-watch.yml`; generate it with `xcodegen --spec project-watch.yml` when a watchOS runtime is installed. The watch sources can also be type-checked with the installed watchOS SDK. iPad uses the adaptive sidebar on iOS 18+.

## Screenshots

Build into `/tmp/lantern-docs-sim` as the screenshot script expects, then run `bash ios/scripts/screenshots.sh` from the repository root. Existing images are Simulator screenshots, not live printer captures. The gallery includes fictional downloads and interrupted-print recovery.

## Docker

```bash
docker compose build
docker compose up -d
curl http://localhost:8787/ready
```

The Dockerfile pins Ubuntu and the OrcaSlicer 2.5.5 asset by digest for supported architectures. It runs non-root and disables access logs to avoid recording credentials in URLs.

## Verification policy

Software tests and Simulator screenshots do not verify printer behavior. Keep physical checks supervised, and obtain explicit approval before movement, heating, printing or firmware operations. Update [Compatibility](COMPATIBILITY.md) when a feature’s verification status changes.
