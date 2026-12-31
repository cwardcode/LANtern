"""Official X1 offline firmware staging and conservative version comparison."""
import re
import tempfile
from pathlib import Path

import httpx

from . import config, printer_ftp

PAGE = "https://bambulab.com/en/support/firmware-download/x1"
CDN = "public-cdn.bblmw.com"
LATEST = "01.12.01.00"
MQTT_LAST = "01.08.05.00"
OFFLINE_MIN = "01.08.02.00"
KNOWN = {"01.12.01.00": "https://public-cdn.bblmw.com/upgrade/device/offline/BL-P001/01.12.01.00/2aeb53e43a/offline-ota-p001_v01.12.01.00-20261021111959.zip"}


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
        found = {}
        for u in re.findall(r"https://public-cdn\.bblmw\.com/upgrade/device/offline/BL-P001/[^\"'<> ]+\.zip", r.text):
            m = re.search(r"/(BL-P001)/(\d{2}\.\d{2}\.\d{2}\.\d{2})/", u)
            if m and official_url(u): found[m[2]] = u
        if not found: raise ValueError("No official firmware packages found.")
        return {"versions": sorted(found, key=version, reverse=True), "urls": found, "source": "official", "error": None}
    except (httpx.HTTPError, ValueError) as e:
        return {"versions": list(KNOWN), "urls": dict(KNOWN), "source": "bundled", "error": str(e)}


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
