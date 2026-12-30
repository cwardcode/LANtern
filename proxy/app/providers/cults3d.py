import httpx

from .. import config
from .base import ModelProvider, ModelSummary, ProviderUnsupported

GQL = "https://cults3d.com/graphql"

SORT = {"popular": "BY_DOWNLOADS", "newest": "BY_PUBLICATION", "relevant": "BY_RELEVANCE"}
SEARCH = """
query Search($q: String!, $limit: Int!, $offset: Int, $sort: CreationSortEnum, $safe: Boolean) {
  batch: creationsSearchBatch(query: $q, limit: $limit, offset: $offset, sort: $sort, onlySafe: $safe) {
    results { identifier name(locale: EN) url(locale: EN) illustrationImageUrl likesCount safe creator { nick } }
  }
}"""
BROWSE = """
query Browse($limit: Int!, $offset: Int, $sort: CreationSortEnum, $safe: Boolean) {
  batch: creationsBatch(limit: $limit, offset: $offset, sort: $sort, safe: $safe) {
    results { identifier name(locale: EN) url(locale: EN) illustrationImageUrl likesCount safe creator { nick } }
  }
}"""


class Cults3DProvider(ModelProvider):
    name = "cults3d"

    @property
    def enabled(self) -> bool:  # type: ignore[override]
        return bool(config.CULTS_USER and config.CULTS_KEY)

    async def _gql(self, query, variables):
        async with httpx.AsyncClient(timeout=20, auth=(config.CULTS_USER, config.CULTS_KEY)) as c:
            r = await c.post(GQL, json={"query": query, "variables": variables})
            r.raise_for_status()
            data = r.json()
        if data.get("errors"):
            raise RuntimeError(data["errors"][0].get("message", "Cults3D error"))
        return data["data"]

    async def search(self, query, page=1, sort="relevant", nsfw=False):
        variables = {"limit": 20, "offset": (page - 1) * 20,
                     "sort": SORT.get(sort, "BY_DOWNLOADS") if query else
                             ("BY_PUBLICATION" if sort == "newest" else "BY_DOWNLOADS"),
                     "safe": not nsfw}
        if query:
            variables["q"] = query
        d = await self._gql(SEARCH if query else BROWSE, variables)
        return [
            ModelSummary(
                provider=self.name,
                id=i["identifier"],
                title=i["name"],
                author=(i.get("creator") or {}).get("nick"),
                thumbnail=i.get("illustrationImageUrl"),
                url=i.get("url"),
                likes=i.get("likesCount") or 0,
                nsfw=i.get("safe") is not True,
            )
            for i in d["batch"]["results"] if nsfw or i.get("safe") is True
        ]

    async def files(self, model_id):
        raise ProviderUnsupported("Cults3D file downloads are not available through this integration. "
                                  "Download the model on Cults3D and use Files → Import.")

    async def download_url(self, model_id, file_id):
        raise ProviderUnsupported("Download the model on Cults3D and use Files → Import.")
