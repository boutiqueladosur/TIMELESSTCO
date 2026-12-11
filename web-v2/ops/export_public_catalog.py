"""Read-only snapshot of the original publicly visible catalog.
No Auth credentials, no private rows, no writes. Not a full database backup.
"""
import json
import pathlib
import sys
import urllib.parse
import urllib.request

ORIGIN="https://nfphzvcwxyfkbucwwlcx.supabase.co"
PUBLIC_KEY="sb_publishable_DzvTmxOxVWY4LaKNqx2-xA_4RVK2TtS"
def get(table,params):
    url=ORIGIN+"/rest/v1/"+table+"?"+urllib.parse.urlencode(params)
    req=urllib.request.Request(url,headers={"apikey":PUBLIC_KEY,"Accept":"application/json"})
    with urllib.request.urlopen(req,timeout=20) as r:
        if r.url.split("/rest/v1/")[0]!=ORIGIN: raise RuntimeError("Unexpected origin")
        result=json.load(r)
    if not isinstance(result,list): raise ValueError("Expected rows")
    return result

def main():
    p=get("products",{"select":"id,sku,name,description,price_clp,sale_price_clp,is_featured,is_active,stock,material,color,dimensions,category_id,categories(name),product_images(image_url,sort_order,is_primary,alt_text)","is_active":"eq.true","order":"id","limit":"501"})
    if not p or len(p)>500: raise ValueError("Empty or incomplete catalog")
    if len({x["sku"] for x in p})!=len(p): raise ValueError("Duplicate SKU")
    for x in p:
        if not isinstance(x["stock"],int) or x["stock"]<0: raise ValueError("Invalid stock")
        for im in x["product_images"]:
            u=urllib.parse.urlsplit(im["image_url"])
            if u.scheme!="https" or u.netloc!=urllib.parse.urlsplit(ORIGIN).netloc or not u.path.startswith("/storage/v1/object/public/product-images/"):raise ValueError("Unexpected image source")
    settings=get("store_settings",{"select":"whatsapp_number","id":"eq.1"})
    out=pathlib.Path(sys.argv[1]);out.write_text(json.dumps({"source":"public storefront API; active products only","products":p,"settings":settings},ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print("PUBLIC_SNAPSHOT:",len(p),"products,",sum(len(x["product_images"]) for x in p),"image references")
if __name__=="__main__":main()
