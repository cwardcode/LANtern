import httpx
from urllib.parse import quote

from .. import config
from .base import ModelFile, ModelProvider, ModelSummary, classify

API = "https://api.thingiverse.com"


class ThingiverseProvider(ModelProvider):
    name = "thingiverse"

    @property
    def enabled(self) -> bool:  # type: ignore[override]
        return bool(config.THINGIVERSE_TOKEN)

    def _headers(self):
        return {"Authorization": f"Bearer {config.THINGIVERSE_TOKEN}"}

    async def search(self, query, page=1, sort="relevant", nsfw=False):
        params = {"page": page, "per_page": 20}
        if query:
            url = f"{API}/search/{quote(query, safe='')}"
            params["type"] = "things"
            params["sort"] = {"popular": "popular", "newest": "newest"}.get(sort, "relevant")
        else:
            url = f"{API}/{'newest' if sort == 'newest' else 'popular'}"
        async with httpx.AsyncClient(timeout=20) as c:
            r = await c.get(url, params=params, headers=self._headers())
            r.raise_for_status()
        data = r.json()
        hits = data.get("hits", []) if isinstance(data, dict) else data
        out = [
            ModelSummary(
                provider=self.name,
                id=str(t["id"]),
                title=t.get("name", ""),
                author=(t.get("creator") or {}).get("name"),
                thumbnail=t.get("thumbnail"),
                url=t.get("public_url"),
                likes=t.get("like_count", 0),
                nsfw=bool(t.get("is_nsfw", False)),
            )
            for t in hits
        ]
        return out if nsfw else [m for m in out if not m.nsfw]

    async def files(self, model_id):
        async with httpx.AsyncClient(timeout=20) as c:
            r = await c.get(f"{API}/things/{model_id}/files", headers=self._headers())
            r.raise_for_status()
        return [
            ModelFile(id=str(f["id"]), name=f["name"], size=f.get("size"), kind=classify(f["name"]))
            for f in r.json()
        ]

    async def download_url(self, model_id, file_id):
        async with httpx.AsyncClient(timeout=20) as c:
            r = await c.get(f"{API}/things/{model_id}/files", headers=self._headers())
            r.raise_for_status()
        for item in r.json():
            if str(item["id"]) == file_id:
                url = item.get("direct_url") or item.get("download_url")
                if url:
                    return url
                raise RuntimeError("Thingiverse did not provide a download URL for this file")
        raise RuntimeError("Thingiverse file not found")
