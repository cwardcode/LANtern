"""Plain-language lookup for Bambu HMS error codes."""
import json

import httpx

from . import config

SOURCE = "https://e.bambulab.com/query.php?lang=en"


def ecode(attr: int, code: int) -> str:
    return f"{attr:08X}{code:08X}"


def wiki_url(attr: int, code: int) -> str:
    e = ecode(attr, code)
    return "https://wiki.bambulab.com/en/x1/troubleshooting/hmscode/" + "_".join(e[i:i + 4] for i in range(0, 16, 4))


def _cache():
    return config.DATA_DIR / "hms_en.json"


async def _table() -> dict[str, str]:
    path = _cache()
    if path.exists():
        return json.loads(path.read_text())
    async with httpx.AsyncClient(timeout=20) as c:
        r = await c.get(SOURCE)
        r.raise_for_status()
        entries = r.json()["data"]["device_hms"]["en"]
    table = {e["ecode"].upper(): e["intro"] for e in entries}
    path.write_text(json.dumps(table))
    return table


async def lookup(attr: int, code: int) -> dict:
    try:
        text = (await _table()).get(ecode(attr, code))
    except Exception:
        text = None
    return {"ecode": ecode(attr, code), "message": text or "No description available offline.",
            "wiki": wiki_url(attr, code),
            "steps": ["Read the printer touchscreen and exact HMS code.", "Check the linked Bambu guide before taking action.",
                      "If the printer is hot or moving, wait for a safe state before inspection.",
                      "Record what you checked; LANtern does not diagnose the hardware cause."]}
