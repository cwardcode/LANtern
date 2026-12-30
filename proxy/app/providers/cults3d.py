import httpx

from .. import config
from .base import ModelFile, ModelProvider, ModelSummary, classify

GQL = "https://cults3d.com/graphql"

# Unofficial field/enum names taken from Cults' public GraphQL docs; unverified against the live API.
SORT = {"popular": "BY_DOWNLOADS", "newest": "BY_PUBLICATION", "relevant": "BY_DOWNLOADS"}
SEARCH = """
query Search($q: String, $limit: Int!, $offset: Int!, $sort: CreationSortingEnum) {
  creationsBatch(query: $q, limit: $limit, offset: $offset, sort: $sort) {
    results { identifier name(locale: EN) url illustrationImageUrl likesCount creator { nick } }
  }
}"""
FILES = """
query Files($id: ID!) {
  creation(id: $id) { blueprints { identifier fileUrl imageUrl } }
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
        d = await self._gql(SEARCH, {"q": query or None, "limit": 20, "offset": (page - 1) * 20,
                                     "sort": SORT.get(sort, "BY_DOWNLOADS")})
        # The public schema exposes no adult flag, so nsfw results cannot be separated here.
        return [
            ModelSummary(
                provider=self.name,
                id=i["identifier"],
                title=i["name"],
                author=(i.get("creator") or {}).get("nick"),
                thumbnail=i.get("illustrationImageUrl"),
                url=i.get("url"),
                likes=i.get("likesCount") or 0,
            )
            for i in d["creationsBatch"]["results"]
        ]

    async def files(self, model_id):
        d = await self._gql(FILES, {"id": model_id})
        out = []
        for b in (d["creation"] or {}).get("blueprints") or []:
            if b.get("fileUrl"):  # paid models expose no file URL
                name = b["fileUrl"].split("?")[0].rsplit("/", 1)[-1] or f"{b['identifier']}.stl"
                out.append(ModelFile(id=str(b["identifier"]), name=name, kind=classify(name)))
        return out

    async def download_url(self, model_id, file_id):
        d = await self._gql(FILES, {"id": model_id})
        for b in (d["creation"] or {}).get("blueprints") or []:
            if str(b["identifier"]) == file_id and b.get("fileUrl"):
                return b["fileUrl"]
        raise RuntimeError("File not available (Cults3D paid models can't be downloaded)")
