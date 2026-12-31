"""Official X1 offline firmware staging and conservative version comparison."""
import re
import tempfile
from pathlib import Path

import httpx

from . import config, printer_ftp

PAGE = "https://wiki.bambulab.com/en/x1/manual/X1-X1C-firmware-release-history"
CDN = "public-cdn.bblmw.com"
LATEST = "01.12.01.00"
MQTT_LAST = "01.08.05.00"
OFFLINE_MIN = "01.08.02.00"
KNOWN = {
    "01.12.01.00": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.12.01.00/2aeb53e43a/offline-ota-p001_v01.12.01.00-20261021111959.zip",
    "01.12.00.00": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.12.00.00/33fb5e89fd/offline-ota-p001_v01.12.00.00-20260804111828.zip",
    "01.11.02.00": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.11.02.00/e63e21a87c/offline-ota-p001_v01.11.02.00-20251210083345.zip",
    "01.10.00.00": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.10.00.00/1e3106476a/offline-ota-p001_v01.10.00.00-20250729201515.zip",
    "01.09.01.00": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.09.01.00/03755a3d8c/offline-ota-p001_v01.09.01.00-20250611151441.zip",
    "01.09.00.01": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.09.00.01/d1d2a87ccb/offline-ota-p001_v01.09.00.01-20250430043209.zip",
    "01.08.50.32": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.08.50.32/0ef67b3c33/offline-ota-p001_v01.08.50.32-20250430005956.zip",
    "01.08.05.00": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.08.05.00/02c0a59ff7/offline-ota-p001_v01.08.05.00-20250312100742.zip",
    "01.08.02.00": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.08.02.00/e750866b34/offline-ota-p001_v01.08.02.00-20240812145251.zip",
}


def version(value: str) -> tuple[int, ...] | None:
    if not re.fullmatch(r"\d{2}\.\d{2}\.\d{2}\.\d{2}", value): return None
    return tuple(map(int, value.split(".")))


def official_url(url: str) -> bool:
    from urllib.parse import urlsplit
    p = urlsplit(url)
    return p.scheme == "https" and p.netloc == CDN and not p.query and not p.fragment and bool(re.fullmatch(
        r"/upgrade/device/offline/BL-P001/\d{2}\.\d{2}\.\d{2}\.\d{2}/[a-f0-9]+/offline-ota-p001_v[\d.-]+\.zip", p.path))


async def releases() -> dict:
    try:
        async with httpx.AsyncClient(timeout=15, follow_redirects=True) as client:
            r = await client.get(PAGE)
            r.raise_for_status()
        found = dict(KNOWN)
        for u in re.findall(r"https://public-cdn\.bblmw\.com/upgrade/device/offline/BL-P001/[^\"'<> ]+\.zip", r.text):
            m = re.search(r"/(BL-P001)/(\d{2}\.\d{2}\.\d{2}\.\d{2})/", u)
            if m and official_url(u): found[m[2]] = u
        return {"versions": sorted(found, key=version, reverse=True), "urls": found, "source": "official", "error": None}
    except (httpx.HTTPError, ValueError) as e:
        return {"versions": list(KNOWN), "urls": dict(KNOWN), "source": "bundled", "error": "Official release history unavailable; showing known official CDN packages."}


def filename(name: str) -> bool:
    return bool(re.fullmatch(r"offline-ota-p001_v\d{2}\.\d{2}\.\d{2}\.\d{2}-\d+\.zip", name))


async def download(url: str, dest: Path) -> None:
    if not official_url(url): raise ValueError("Only Bambu's official X1 offline firmware URL is allowed.")
    async with httpx.AsyncClient(timeout=90, follow_redirects=True) as client:
        async with client.stream("GET", url) as response:
            response.raise_for_status()
            if not official_url(str(response.url)): raise ValueError("Firmware download redirected outside Bambu's official CDN.")
            size = 0
            with dest.open("wb") as out:
                async for chunk in response.aiter_bytes():
                    size += len(chunk)
                    if size > 400 * 1024 * 1024: raise ValueError("Firmware exceeds 400 MB.")
                    out.write(chunk)
    with dest.open("rb") as f:
        if dest.stat().st_size < 4 or f.read(4) != b"PK\x03\x04": raise ValueError("The firmware download is not a ZIP package.")


def package_path(name: str) -> Path:
    if not filename(name): raise ValueError("Use the original Bambu offline firmware filename; do not rename or unzip it.")
    return Path(config.DATA_DIR) / "firmware" / name
