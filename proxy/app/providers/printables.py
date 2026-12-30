import httpx

from .base import ModelFile, ModelProvider, ModelSummary, classify

GQL = "https://api.printables.com/graphql/"
MEDIA = "https://media.printables.com/"

# Unofficial API; queries may need adjusting if Printables changes its schema.
SEARCH = """
query Search($q: String, $limit: Int!, $offset: Int!, $ordering: String, $nsfw: Boolean) {
  result: searchPrints2(query: $q, limit: $limit, offset: $offset, ordering: $ordering, nsfw: $nsfw) {
    items { id name slug likesCount nsfw image { filePath } user { publicUsername } }
  }
}"""
ORDERING = {"popular": "-likes_count_today", "newest": "-first_publish", "relevant": "best_match"}
FILES = """
query Files($id: ID!) {
  print(id: $id) { stls { id name fileSize } gcodes { id name fileSize } slas { id name fileSize } }
}"""
LINK = """
mutation Link($id: ID!, $printId: ID!, $fileType: DownloadFileTypeEnum!) {
  getDownloadLink(id: $id, printId: $printId, fileType: $fileType, source: model_detail) {
    ok output { link }
  }
}"""


class PrintablesProvider(ModelProvider):
    name = "printables"

    async def _gql(self, query, variables):
        async with httpx.AsyncClient(timeout=20) as c:
            r = await c.post(GQL, json={"query": query, "variables": variables})
            r.raise_for_status()
            data = r.json()
        if data.get("errors"):
            raise RuntimeError(data["errors"][0].get("message", "Printables error"))
        return data["data"]

    async def search(self, query, page=1, sort="relevant", nsfw=False):
        # Unofficial API: the `nsfw` argument is unverified, so retry without it if rejected.
        vars_ = {"q": query or "", "limit": 20, "offset": (page - 1) * 20,
                 "ordering": ORDERING.get(sort, "best_match") if query or sort != "relevant" else "-likes_count_today",
                 "nsfw": nsfw}
        try:
            d = await self._gql(SEARCH, vars_)
        except RuntimeError:
            vars_.pop("nsfw")
            d = await self._gql(SEARCH.replace(", $nsfw: Boolean", "").replace(", nsfw: $nsfw", ""), vars_)
        out = [
            ModelSummary(
                provider=self.name,
                id=str(i["id"]),
                title=i["name"],
                author=(i.get("user") or {}).get("publicUsername"),
                thumbnail=MEDIA + i["image"]["filePath"] if i.get("image") else None,
                url=f"https://www.printables.com/model/{i['id']}-{i.get('slug', '')}",
                likes=i.get("likesCount", 0),
                nsfw=bool(i.get("nsfw", False)),
            )
            for i in d["result"]["items"]
        ]
        return out if nsfw else [m for m in out if not m.nsfw]

    async def files(self, model_id):
        d = await self._gql(FILES, {"id": model_id})
        out = []
        for key, ftype in (("stls", "stl"), ("gcodes", "gcode"), ("slas", "sla")):
            for f in d["print"].get(key) or []:
                out.append(ModelFile(id=f"{ftype}:{f['id']}", name=f["name"], size=f.get("fileSize"), kind=classify(f["name"])))
        return out

    async def download_url(self, model_id, file_id):
        ftype, fid = file_id.split(":", 1)
        d = await self._gql(LINK, {"id": fid, "printId": model_id, "fileType": ftype})
        link = d["getDownloadLink"]
        if not link["ok"]:
            raise RuntimeError("Printables refused the download link")
        return link["output"]["link"]
