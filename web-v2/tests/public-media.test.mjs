import test from "node:test";
import assert from "node:assert/strict";
import {linkedPhotos,createPublicMediaReader} from "../src/public-media.mjs";
const id="10000000-0000-4000-8000-000000000001",image="10000000-0000-4000-8000-000000000002",other="10000000-0000-4000-8000-000000000003",origin="https://mwfmuzctogvzdttatfbh.supabase.co";
const path="products/"+id+"/"+image+".webp",photo={id:image,storage_path:path,alt_text:"Cartera",sort_order:0},product={id,product_images:[photo]};
const config={url:origin,key:"sb_publishable_fixture"};
test("rejects unlinked, foreign and unsafe paths",()=>{
 assert.equal(linkedPhotos(product).length,1);
 assert.equal(linkedPhotos({...product,product_images:[{...photo,storage_path:path.replace(id,other)},{...photo,storage_path:path+"/../foo"}]}).length,0);
 assert.equal(linkedPhotos({...product,product_images:[photo,photo]}).length,1);
});
test("signs only linked photo for 60 seconds and uses public key",async()=>{
 let calls=0;
 const sign=createPublicMediaReader({...config,fetcher:async(u,o)=>{calls++;assert.equal(u,origin+"/storage/v1/object/sign/catalog-media/"+path);assert.equal(o.method,"POST");assert.equal(o.headers.Authorization,undefined);assert.equal(o.redirect,"error");assert.equal(JSON.parse(o.body).expiresIn,60);return {ok:true,json:async()=>({signedURL:"/object/sign/catalog-media/"+path+"?token=fixture"})};}});
 await assert.rejects(()=>sign(product,other),/no vinculada/);
 assert.equal(calls,0);
 assert.equal(await sign(product,image),origin+"/storage/v1/object/sign/catalog-media/"+path+"?token=fixture");
});
test("denies foreign, different or malformed signed URL",async()=>{
 for(const signedURL of ["https://evil.invalid/a","/object/sign/catalog-media/"+path+"?token=x&token=y","/object/sign/catalog-media/"+path+"?token=x&download=true","/object/sign/catalog-media/"+path+"?token=x#fragment","/object/sign/catalog-media/"+path.replace(image,other)+"?token=x"]){
  const sign=createPublicMediaReader({...config,fetcher:async()=>({ok:true,json:async()=>({signedURL})})});
  await assert.rejects(()=>sign(product,image),/inválida/);
 }
});
test("failed RLS request does not fallback to public storage",async()=>{
 const sign=createPublicMediaReader({...config,fetcher:async()=>({ok:false})});
 await assert.rejects(()=>sign(product,image),/no disponible/);
 assert.throws(()=>createPublicMediaReader({...config,key:"sb_secret_fixture"}));
});
