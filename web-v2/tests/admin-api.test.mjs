import test from "node:test";
import assert from "node:assert/strict";
import {createAdminApi,productPayload} from "../src/admin-api.mjs";
const user="10000000-0000-4000-8000-000000000001",factor="10000000-0000-4000-8000-000000000002",challenge="10000000-0000-4000-8000-000000000003",row="10000000-0000-4000-8000-000000000004",cat="10000000-0000-4000-8000-000000000005";
const input={name:"Cartera",sku:"TCO-1",slug:"cartera",category_id:cat,price_clp:"29990",sale_price_clp:"",stock:"4",status:"published",description:"Texto",is_featured:true};
const previous={id:row,updated_at:"2026-12-10T12:00:00.123456+00:00"};
function fixture({profileRole="admin",noFactor=false,emptyPatch=false,denyProfile=false}={}){
 let aal2=false;const calls=[];
 const fetcher=async(url,opts)=>{
  const u=new URL(url),p=u.pathname,b=opts.body===undefined?null:JSON.parse(opts.body);calls.push({u,opts,b});
  const ok=(data,status=200)=>({ok:status<400,status,json:async()=>data});
  if(p==="/auth/v1/token")return ok({access_token:"aal1-fixture",expires_in:3600,user:{id:user}});
  if(p==="/auth/v1/user")return ok({id:user,factors:noFactor?[]:[{id:factor,status:"verified",factor_type:"totp"}]});
  if(p==="/auth/v1/factors")return ok({id:factor,totp:{secret:"FAKESECRET"}});
  if(p.endsWith("/challenge"))return ok({id:challenge});
  if(p.endsWith("/verify")){aal2=true;return ok({access_token:"aal2-fixture",expires_in:3600,user:{id:user}});}
  if(p==="/rest/v1/profiles")return ok(aal2&&!denyProfile?[{id:user,is_active:true,role:profileRole}]:[]);
  if(p==="/auth/v1/logout")return ok(null,204);
  if(p.startsWith("/rest/v1/")&&opts.method==="GET")return ok([]);
  if(p.startsWith("/rest/v1/"))return ok(emptyPatch?[]:[{id:row,...b,updated_at:"2026-12-10T12:00:01Z"}]);
  throw Error("Unexpected route");
 };
 return {api:createAdminApi({url:"https://mwfmuzctogvzdttatfbh.supabase.co",key:"sb_publishable_fixture",fetcher}),calls};
}
async function authenticate(api){await api.login("test@example.invalid","fixture-password");return api.verify(factor,"123456");}
test("AAL1 blocked; MFA returns profile role and user JWT only",async()=>{
 const {api,calls}=fixture();const fs=await api.login("test@example.invalid","fixture-password");assert.equal(fs[0].id,factor);
 await assert.rejects(()=>api.save("products",input,previous),/no autorizado/);
 assert.equal(calls.filter(x=>x.u.pathname==="/rest/v1/products").length,0);
 assert.equal(await api.verify(factor,"123456"),"admin");
 await api.save("products",input,previous);
 const write=calls.find(x=>x.u.pathname==="/rest/v1/products");
 assert.equal(write.opts.headers.Authorization,"Bearer aal2-fixture");
 assert.equal(write.u.searchParams.get("id"),"eq."+row);
 assert.equal(write.u.searchParams.get("updated_at"),"eq."+previous.updated_at);
 assert.equal(write.opts.method,"PATCH");assert.equal(write.b.stock,4);assert.equal(write.b.sale_price_clp,null);
 assert.equal(write.opts.redirect,"error");assert.equal(write.opts.credentials,"omit");
});
test("new TOTP enrollment is explicit and verification remains required",async()=>{
 const {api,calls}=fixture({noFactor:true});assert.deepEqual(await api.login("test@example.invalid","fixture-password"),[]);
 const enrolled=await api.enroll();assert.equal(enrolled.id,factor);assert.equal(enrolled.secret,"FAKESECRET");
 await assert.rejects(()=>api.list("products"),/no autorizado/);
 assert.equal(await api.verify(factor,"123456"),"admin");
 assert.equal(calls.filter(x=>x.u.pathname.endsWith("/verify")).length,1);
});
test("profile role denial and editor settings restrictions",async()=>{
 const denied=fixture({denyProfile:true});await assert.rejects(()=>authenticate(denied.api),/no autorizado/);
 const editor=fixture({profileRole:"editor"});assert.equal(await authenticate(editor.api),"editor");
 await assert.rejects(()=>editor.api.save("site_settings",{brand_name:"TIMELESS"},{id:1,updated_at:previous.updated_at}),/Requiere administrador/);
 await assert.rejects(()=>editor.api.save("product_images",{},null),/Tabla no permitida/);
 assert.equal(editor.calls.filter(x=>x.u.pathname==="/rest/v1/site_settings").length,0);
});
test("CAS no-row response is not success; logout invalidates local session",async()=>{
 const {api,calls}=fixture({emptyPatch:true});await authenticate(api);
 await assert.rejects(()=>api.save("products",input,previous),/Sin confirmación/);
 await api.logout();const n=calls.length;await assert.rejects(()=>api.list("products"),/Sesión vencida/);assert.equal(calls.length,n);
});
test("payload and public endpoint validation",()=>{
 assert.equal(productPayload(input).price_clp,29990);
 for(const patch of [{stock:-1},{sale_price_clp:29990},{slug:"../x"},{category_id:"x"},{name:""},{price_clp:""}])assert.throws(()=>productPayload({...input,...patch}));
 assert.throws(()=>createAdminApi({url:"https://example.com",key:"sb_publishable_fixture"}));
 assert.throws(()=>createAdminApi({url:"https://mwfmuzctogvzdttatfbh.supabase.co",key:"sb_secret_fixture"}));
});
