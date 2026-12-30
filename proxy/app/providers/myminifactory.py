import httpx

from .. import config
from .base import ModelFile, ModelProvider, ModelSummary, classify

API = "https://www.myminifactory.com/api/v2"


class MyMiniFactoryProvider(ModelProvider):
    name = "myminifactory"

    @property
    def enabled(self) -> bool:  # type: ignore[override]
        return bool(config.MMF_KEY)

    async def _get(self, path, params=None):
        async with httpx.AsyncClient(timeout=20) as c:
            r = await c.get(f"{API}{path}", params={**(params or {}), "key": config.MMF_KEY})
            r.raise_for_status()
            return r.json()

    async def search(self, query, page=1, sort="relevant", nsfw=False):
        params = {"page": page, "per_page": 20, "sort": {"popular": "popularity", "newest": "date"}.get(sort, "popularity")}
        if query:
            params["q"] = query
        d = await self._get("/search", params)
        out = []
        for o in d.get("items", []):
            imgs = o.get("images") or [{}]
            out.append(ModelSummary(
                provider=self.name,
                id=str(o["id"]),
                title=o.get("name", ""),
                author=(o.get("designer") or {}).get("name"),
                thumbnail=(imgs[0].get("thumbnail") or {}).get("url"),
                url=o.get("url"),
                likes=o.get("likes", 0),
                nsfw=bool(o.get("nsfw", False) or o.get("adult", False)),
            ))
        return out if nsfw else [m for m in out if not m.nsfw]

    async def files(self, model_id):
        d = await self._get(f"/objects/{model_id}/files")
        return [
            ModelFile(id=str(f["id"]), name=f["filename"], size=f.get("size"), kind=classify(f["filename"]))
            for f in d.get("items", [])
        ]

    async def download_url(self, model_id, file_id):
        files = await self.files(model_id)
        if not any(f.id == file_id for f in files):
            raise RuntimeError("MyMiniFactory file not found in this model")
        d = await self._get(f"/files/{file_id}")
        if not d.get("download_url"):
            raise RuntimeError("MyMiniFactory did not provide a download URL; this file may require account access")
        return d["download_url"]
