import test from "node:test";
import assert from "node:assert/strict";
import {demo,catalog,price,changeBag,bagRows,editProduct,readPublicCatalog} from "../src/commercial-model.mjs";
test("published active categories only; search and sort",()=>{
 const d=demo();d.categories[0].is_active=false;d.products[2].status="draft";
 assert.deepEqual(catalog(d).map(p=>p.id),["demo-2"]);
 assert.equal(catalog(d,{search:"DEMO-002"})[0].id,"demo-2");
 assert.equal(catalog(d,{category:"carteras"}).length,0);
 assert.deepEqual(catalog(demo(),{sort:"price-asc"}).map(price),[29990,32990,34990]);
});
test("stock cap, unavailable products, no inventory mutation",()=>{
 const d=demo(),b=changeBag(new Map(),d,"demo-1",5);
 assert.throws(()=>changeBag(b,d,"demo-1",1));
 assert.throws(()=>changeBag(b,d,"demo-3",1));
 assert.equal(d.products[0].stock,5);
 assert.equal(changeBag(b,d,"demo-1",-5).size,0);
});
test("bag reconciles stock and archived entries",()=>{
 const d=demo(),b=new Map([["demo-1",5],["demo-2",2]]);
 d.products[0].stock=1;d.products[1].status="archived";
 assert.deepEqual(bagRows(b,d).map(r=>[r.p.id,r.qty]),[["demo-1",1]]);
});
test("demo editing does not mutate original; invalid offer, sku and stock rejected",()=>{
 const d=demo(),p=d.products[0];
 const next=editProduct(d,{...p,name:"Nuevo nombre",status:"archived"},p.id);
 assert.equal(d.products[0].status,"published");
 assert.equal(catalog(next).some(x=>x.id===p.id),false);
 for(const patch of [{stock:-1},{sale_price_clp:p.price_clp},{sku:d.products[1].sku},{price_clp:""},{category_id:"missing"}]){
  assert.throws(()=>editProduct(d,{...p,...patch},p.id));
 }
});
test("public reader fixed project and GET only; no secrets or redirect",async()=>{
 const calls=[];const config={url:"https://mwfmuzctogvzdttatfbh.supabase.co",key:"sb_publishable_fixture",fetcher:async(url,opts)=>{calls.push([new URL(url),opts]);return {ok:true,json:async()=>[]};}};
 const result=await readPublicCatalog(config);
 assert.equal(calls.length,4);assert.equal(result.products.length,0);
 for(const [u,o] of calls){assert.equal(u.origin,config.url);assert.equal(o.method,"GET");assert.equal(o.redirect,"error");assert.equal(o.credentials,"omit");assert.equal(o.headers.Authorization,undefined);}
 await assert.rejects(()=>readPublicCatalog({...config,key:"sb_secret_fixture"}));
 await assert.rejects(()=>readPublicCatalog({...config,url:"https://example.com"}));
 await assert.rejects(()=>readPublicCatalog({...config,fetcher:async()=>({ok:false})}));
});
