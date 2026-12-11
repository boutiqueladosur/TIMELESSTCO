"""Read-only migration media preparation. No target credentials, no uploads.
Download current public photo references, retain originals, validate a separate
normalized candidate through H11, and record a manifest for operator review.
"""
import hashlib
import json
import pathlib
import re
import sys
from io import BytesIO
from PIL import Image, ImageOps
import urllib.request
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from uuid import UUID
from datetime import datetime, timezone

sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]/"server"))
from media_validation import validate_photo, new_object_path, InvalidPhoto, MAX_BYTES, WIDTH, HEIGHT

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

# Migration-only input limit: NOT an increase of H11 upload policy.
SOURCE_MAX=16*1024*1024
SOURCE_PIXELS=16_000_000

def bounded_source(response):
    chunks=bytearray()
    while len(chunks)<=SOURCE_MAX:
        chunk=response.read(min(65536,SOURCE_MAX+1-len(chunks)))
        if not chunk: break
        chunks.extend(chunk)
        if len(chunks)>SOURCE_MAX: raise ValueError("SOURCE_TOO_LARGE")
    if not chunks: raise ValueError("EMPTY_SOURCE")
    return bytes(chunks)

def migration_candidate(raw,mime):
    # Preserve complete subject: no crop, distortion, or AI alterations.
    fmt={"image/jpeg":"JPEG","image/png":"PNG","image/webp":"WEBP"}[mime]
    def guard(im):
        if im.format!=fmt or not 0<im.width*im.height<=SOURCE_PIXELS or max(im.size)>6000:
            raise ValueError("SOURCE_DIMENSIONS_UNSAFE")
        if getattr(im,"n_frames",1)!=1 or getattr(im,"is_animated",False):
            raise ValueError("SOURCE_ANIMATION")
        if im.mode not in ("RGB","RGBA","L","LA","P"):
            raise ValueError("SOURCE_COLOR_MODE")
    with Image.open(BytesIO(raw),formats=[fmt]) as check:
        guard(check)
        check.verify()
    with Image.open(BytesIO(raw),formats=[fmt]) as decoded:
        guard(decoded)
        decoded.load()
        if decoded.getexif().get(274,1)!=1: raise ValueError("SOURCE_ORIENTATION")
        alpha=decoded.mode in ("RGBA","LA") or "transparency" in decoded.info
        mode="RGBA" if alpha else "RGB"
        original_size=decoded.size
        # Fixed canvas with aspect-preserving fit; neutral padding only.
        with decoded.convert(mode) as pixels:
            with ImageOps.contain(pixels,(WIDTH,HEIGHT),Image.Resampling.LANCZOS) as fitted:
                fitted_size=fitted.size
                with Image.new(mode,(WIDTH,HEIGHT),(255,255,255,0) if alpha else (255,255,255)) as canvas:
                    canvas.paste(fitted,((WIDTH-fitted.width)//2,(HEIGHT-fitted.height)//2))
                    stream=BytesIO()
                    canvas.save(stream,format="WEBP",lossless=True,method=4)
                    if stream.tell()>MAX_BYTES:
                        stream=BytesIO()
                        canvas.save(stream,format="WEBP",quality=95,method=4)
                    intermediate=stream.getvalue()
    v=validate_photo(intermediate,"image/webp")
    return v,{"method":"contain-no-crop","source_dimensions":list(original_size),
              "fitted_dimensions":list(fitted_size),"padding":"transparent" if alpha else "white",
              "intermediate_sha256":v.input_sha256,"visual_review_required":True}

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
            raw=bounded_source(r)
        original=out/"originals"/path
        original.parent.mkdir(parents=True,exist_ok=True)
        original.write_bytes(raw)
        item.update({"original_path":str(original.relative_to(out)),"input_sha256":hashlib.sha256(raw).hexdigest(),"input_bytes":len(raw)})
        try:
            v=validate_photo(raw,mime)
            item["adaptation"]=None
        except InvalidPhoto as error:
            if str(error) not in ("INPUT_TOO_LARGE","INVALID_DIMENSIONS","OUTPUT_TOO_LARGE"):
                raise
            v,adaptation=migration_candidate(raw,mime)
            item["adaptation"]=adaptation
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
    adapted=sum(bool(r.get("adaptation")) for r in rows)
    manifest={"schema":1,"status":"PREPARED_NOT_UPLOADED","generated_at":datetime.now(timezone.utc).isoformat(),"source_snapshot_sha256":hashlib.sha256(snapshot.read_bytes()).hexdigest(),"products":len(products),"references":len(rows),"validated":good,"adapted_visual_review":adapted,"review_required":len(rows)-good,"images":rows}
    (out/"manifest.json").write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    (out/"catalog-snapshot.json").write_bytes(snapshot.read_bytes())
    print("MEDIA_PREPARATION:",good,"validated;",adapted,"adapted visual review;",len(rows)-good,"rejected; no uploads")
    for row in rows:
        if row["status"]!="VALIDATED_LOCAL":
            print("REVIEW:",row["sku"],row["sort_order"],row["error"])
if __name__=="__main__": main()
