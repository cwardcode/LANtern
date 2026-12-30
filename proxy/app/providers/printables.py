import httpx

from .base import ModelFile, ModelProvider, ModelSummary, classify

GQL = "https://api.printables.com/graphql/"
MEDIA = "https://media.printables.com/"

# Unofficial API; queries may need adjusting if Printables changes its schema.
SEARCH = """
query Search($q: String!, $limit: Int, $offset: Int, $ordering: SearchChoicesEnum) {
  result: searchPrints2(query: $q, printType: print, limit: $limit, offset: $offset, ordering: $ordering) {
    items { id name slug likesCount nsfw image { filePath } user { publicUsername } }
  }
}"""
ORDERING = {"popular": "popular", "newest": "latest", "relevant": "best_match"}
FILES = """
query Files($id: ID!) {
  print(id: $id) { stls { id name fileSize } gcodes { id name fileSize } slas { id name fileSize } otherFiles { id name fileSize } }
}"""
LINK = """
mutation Link($printId: ID!, $source: DownloadSourceEnum!, $files: [DownloadFileInput]) {
  getDownloadLink(printId: $printId, source: $source, files: $files) {
    ok output { link files { id link } }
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
        vars_ = {"q": query or "", "limit": 20, "offset": (page - 1) * 20,
                 "ordering": ORDERING.get(sort, "best_match") if query or sort != "relevant" else "popular"}
        d = await self._gql(SEARCH, vars_)
        out = [
            ModelSummary(
                provider=self.name,
                id=str(i["id"]),
                title=i["name"],
                author=(i.get("user") or {}).get("publicUsername"),
                thumbnail=MEDIA + i["image"]["filePath"] if i.get("image") else None,
                url=f"https://www.printables.com/model/{i['id']}-{i.get('slug', '')}",
                likes=i.get("likesCount", 0),
                nsfw=i.get("nsfw") is not False,
            )
            for i in d["result"]["items"]
        ]
        return out if nsfw else [m for m in out if not m.nsfw]

    async def files(self, model_id):
        d = await self._gql(FILES, {"id": model_id})
        out = []
        for key, ftype in (("stls", "stl"), ("gcodes", "gcode"), ("slas", "sla"), ("otherFiles", "other")):
            for f in d["print"].get(key) or []:
                out.append(ModelFile(id=f"{ftype}:{f['id']}", name=f["name"], size=f.get("fileSize"), kind=classify(f["name"])))
        return out

    async def download_url(self, model_id, file_id):
        ftype, fid = file_id.split(":", 1)
        d = await self._gql(LINK, {"printId": model_id, "source": "model_detail",
                                   "files": [{"fileType": ftype, "ids": [fid]}]})
        link = d["getDownloadLink"]
        if not link["ok"]:
            raise RuntimeError("Printables refused the download link")
        output = link.get("output") or {}
        files = output.get("files") or []
        for item in files:
            if str(item.get("id")) == fid and item.get("link"):
                return item["link"]
        if len(files) <= 1 and output.get("link"):
            return output["link"]
        raise RuntimeError("Printables did not provide a download link for the selected file")
