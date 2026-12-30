import httpx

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

    async def search(self, query, page=1):
        async with httpx.AsyncClient(timeout=20) as c:
            r = await c.get(f"{API}/search/{query}", params={"page": page, "per_page": 20, "type": "things"}, headers=self._headers())
            r.raise_for_status()
        return [
            ModelSummary(
                provider=self.name,
                id=str(t["id"]),
                title=t.get("name", ""),
                author=(t.get("creator") or {}).get("name"),
                thumbnail=t.get("thumbnail"),
                url=t.get("public_url"),
                likes=t.get("like_count", 0),
            )
            for t in r.json().get("hits", [])
        ]

    async def files(self, model_id):
        async with httpx.AsyncClient(timeout=20) as c:
            r = await c.get(f"{API}/things/{model_id}/files", headers=self._headers())
            r.raise_for_status()
        return [
            ModelFile(id=str(f["id"]), name=f["name"], size=f.get("size"), kind=classify(f["name"]))
            for f in r.json()
        ]

    async def download_url(self, model_id, file_id):
        return f"{API}/things/{model_id}/files/{file_id}/download"
