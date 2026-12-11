"""Read-only migration media preparation. No target credentials, no uploads.
Download current public photo references, retain originals, validate a separate
normalized candidate through H11, and record a manifest for operator review.
"""
import hashlib
import json
import pathlib
import re
import sys
import urllib.request
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from uuid import UUID
from datetime import datetime, timezone

sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]/"server"))
from media_validation import validate_photo, new_object_path, read_bounded, InvalidPhoto

SOURCE="https://nfphzvcwxyfkbucwwlcx.supabase.co"
PREFIX="/storage/v1/object/public/product-images/"
MIME={"jpg":"image/jpeg","jpeg":"image/jpeg","png":"image/png","webp":"image/webp"}
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):
        raise ValueError("REDIRECT_DENIED")

def safe_uuid(s):
    if not isinstance(s,str) or str(UUID(s))!=s or UUID(s).int==0:
        raise ValueError("INVALID_UUID")
    return s

def source_path(product_id,url):
    u=urllib.parse.urlsplit(url)
    if u.scheme!="https" or u.netloc!=urllib.parse.urlsplit(SOURCE).netloc or u.query or u.fragment or not u.path.startswith(PREFIX):
        raise ValueError("SOURCE_NOT_ALLOWED")
    parts=u.path[len(PREFIX):].split("/")
    if len(parts)!=2 or parts[0]!=safe_uuid(product_id):
        raise ValueError("PRODUCT_PATH_MISMATCH")
    name=parts[1].split(".")
    if len(name)!=2 or name[1] not in MIME:
        raise ValueError("INVALID_EXTENSION")
    safe_uuid(name[0])
    return "/".join(parts),MIME[name[1]]

def prepare(product,im,out):
    product_id=product["id"]
    order=im["sort_order"]
    alt=im.get("alt_text") or ""
    item={"product_id":product_id,"sku":product["sku"],"sort_order":order,"alt_text":alt,"source_url":im["image_url"]}
    try:
        path,mime=source_path(product_id,im["image_url"])
        if not isinstance(order,int) or order<0 or order>2147483647 or not isinstance(alt,str) or len(alt)>500 or "\0" in alt:
            raise ValueError("INVALID_METADATA")
        opener=urllib.request.build_opener(NoRedirect())
        with opener.open(urllib.request.Request(im["image_url"],headers={"Accept":mime}),timeout=20) as r:
            if r.url!=im["image_url"] or r.headers.get_content_type()!=mime:
                raise ValueError("RESPONSE_FORMAT_MISMATCH")
            raw=read_bounded(r)
        original=out/"originals"/path
        original.parent.mkdir(parents=True,exist_ok=True)
        original.write_bytes(raw)
        item.update({"original_path":str(original.relative_to(out)),"input_sha256":hashlib.sha256(raw).hexdigest(),"input_bytes":len(raw)})
        v=validate_photo(raw,mime)
        target=new_object_path(product_id,v)
        normalized=out/"validated"/target
        normalized.parent.mkdir(parents=True,exist_ok=True)
        normalized.write_bytes(v.body)
        item.update({"status":"VALIDATED_LOCAL","target_path":target,"file":str(normalized.relative_to(out)),"sha256":v.sha256,"mime":v.mime,"width":v.width,"height":v.height,"size_bytes":v.size_bytes,"validator_version":v.validator_version})
    except (OSError,ValueError,InvalidPhoto) as exc:
        item.update({"status":"REVIEW_REQUIRED","error":str(exc)[:180]})
    return item

def main():
    snapshot=pathlib.Path(sys.argv[1])
    out=pathlib.Path(sys.argv[2])
    out.mkdir(parents=True,exist_ok=False)
    products=json.loads(snapshot.read_text(encoding="utf-8"))["products"]
    if len(products)!=14 or len({safe_uuid(p["id"]) for p in products})!=14:
        raise ValueError("EXPECTED_14_PRODUCTS")
    jobs=[]
    for p in products:
        photos=p["product_images"]
        if len(photos)!=4 or len({i["sort_order"] for i in photos})!=4 or len({i["image_url"] for i in photos})!=4:
            raise ValueError("EXPECTED_4_UNIQUE_PHOTOS_PER_PRODUCT")
        jobs.extend((p,im) for im in photos)
    if len({im["image_url"] for _,im in jobs})!=56:
        raise ValueError("DUPLICATE_SOURCE_PATH")
    with ThreadPoolExecutor(max_workers=4) as pool:
        rows=list(pool.map(lambda j:prepare(*j,out),jobs))
    rows.sort(key=lambda x:(x["sku"],x["sort_order"]))
    good=sum(r["status"]=="VALIDATED_LOCAL" for r in rows)
    manifest={"schema":1,"status":"PREPARED_NOT_UPLOADED","generated_at":datetime.now(timezone.utc).isoformat(),"source_snapshot_sha256":hashlib.sha256(snapshot.read_bytes()).hexdigest(),"products":len(products),"references":len(rows),"validated":good,"review_required":len(rows)-good,"images":rows}
    (out/"manifest.json").write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    (out/"catalog-snapshot.json").write_bytes(snapshot.read_bytes())
    print("MEDIA_PREPARATION:",good,"validated;",len(rows)-good,"review required; no uploads")
    for row in rows:
        if row["status"]!="VALIDATED_LOCAL":
            print("REVIEW:",row["sku"],row["sort_order"],row["error"])
if __name__=="__main__": main()
