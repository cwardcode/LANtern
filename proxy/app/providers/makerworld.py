import httpx

from .base import ModelProvider, ModelSummary, ProviderUnsupported

# Unofficial: the search service behind the website. It needs no sign-in; downloading does.
SEARCH = "https://api.bambulab.com/v1/search-service/select/design2"
WEBSITE_ONLY = "Download the model on the MakerWorld website."


class MakerWorldProvider(ModelProvider):
    name = "makerworld"

    async def search(self, query, page=1, sort="relevant", nsfw=False):
        params = {"keyword": query or "", "limit": 20, "offset": (page - 1) * 20}
        if sort == "newest":
            params["orderBy"] = "newUploads"
        elif sort == "popular" and query:  # browsing without a query already returns trending models
            params["orderBy"] = "likeCount"
        async with httpx.AsyncClient(timeout=20) as c:
            r = await c.get(SEARCH, params=params, headers={"User-Agent": "LANtern/1.0"})
            r.raise_for_status()
            hits = r.json().get("hits") or []
        out = [
            ModelSummary(
                provider=self.name,
                id=str(h["id"]),
                title=h.get("titleTranslated") or h["title"],
                author=(h.get("designCreator") or {}).get("name"),
                thumbnail=h.get("cover") or None,
                url=f"https://makerworld.com/en/models/{h['id']}-{h.get('slug', '')}",
                likes=h.get("likeCount", 0),
                nsfw=h.get("nsfw") is not False,
            )
            for h in hits
        ]
        return out if nsfw else [m for m in out if not m.nsfw]

    async def files(self, model_id):
        raise ProviderUnsupported(WEBSITE_ONLY)

    async def download_url(self, model_id, file_id):
        raise ProviderUnsupported(WEBSITE_ONLY)
