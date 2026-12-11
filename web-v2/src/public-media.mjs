// V2 read-only gallery transport. Only linked metadata returned by the
// public catalog is accepted; Storage RLS remains the authority.
const PROJECT="https://mwfmuzctogvzdttatfbh.supabase.co";
const UUID="[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
const UUID_RE=new RegExp("^"+UUID+"$");
const PATH_RE=new RegExp("^products/("+UUID+")/("+UUID+")\\.(jpg|jpeg|png|webp)$");
const NIL="00000000-0000-0000-0000-000000000000";
export function linkedPhotos(product){
 if(!product||!UUID_RE.test(product.id)||product.id===NIL||!Array.isArray(product.product_images))return [];
 const paths=new Set(),orders=new Set();
 return product.product_images.filter(p=>{
   const m=typeof p?.storage_path==="string"&&p.storage_path.match(PATH_RE);
   if(!m||m[1]!==product.id||m[2]===NIL||!UUID_RE.test(p.id)||p.id===NIL||!Number.isInteger(p.sort_order)||p.sort_order<0||paths.has(p.storage_path)||orders.has(p.sort_order))return false;
   paths.add(p.storage_path);orders.add(p.sort_order);return true;
 }).map(p=>({id:p.id,storage_path:p.storage_path,alt_text:typeof p.alt_text==="string"?p.alt_text.slice(0,500):"",sort_order:p.sort_order})).sort((a,b)=>a.sort_order-b.sort_order);
}
export function createPublicMediaReader({url,key,fetcher=fetch}){
 if(url!==PROJECT||typeof key!=="string"||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key))throw Error("Configuración pública inválida");
 return async function sign(product,imageId,{signal}={}){
   const photo=linkedPhotos(product).find(p=>p.id===imageId);
   if(!photo)throw Error("Fotografía no vinculada");
   const path="/object/sign/catalog-media/"+photo.storage_path;
   const r=await fetcher(PROJECT+"/storage/v1"+path,{method:"POST",headers:{apikey:key,"Content-Type":"application/json",Accept:"application/json"},body:JSON.stringify({expiresIn:60}),credentials:"omit",redirect:"error",cache:"no-store",signal});
   if(!r.ok)throw Error("Fotografía no disponible");
   const result=await r.json();
   const raw=result?.signedURL;
   // Storage returns relative /object/sign/...; never trust arbitrary URL.
   if(typeof raw!=="string"||!raw.startsWith(path+"?"))throw Error("URL firmada inválida");
   const signed=new URL(PROJECT+"/storage/v1"+raw);
   if(signed.origin!==PROJECT||signed.pathname!=="/storage/v1"+path||signed.hash||signed.username||signed.password||!signed.searchParams.get("token")||[...signed.searchParams.keys()].some(k=>k!=="token")||signed.searchParams.getAll("token").length!==1)throw Error("URL firmada inválida");
   return signed.href;
 };
}
