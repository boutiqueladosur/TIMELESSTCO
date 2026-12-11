// TIMELESS V2 administrative transport. Only project publishable key + user JWT.
// No privileged key, token persistence, automatic refresh, or Storage writes.
const PROJECT="https://mwfmuzctogvzdttatfbh.supabase.co";
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const ROLES=new Set(["admin","super_admin","editor"]);
const fields={
 products:"id,category_id,sku,name,slug,description,price_clp,sale_price_clp,stock,status,is_featured,updated_at",
 categories:"id,name,slug,is_active,sort_order,updated_at",
 site_settings:"id,brand_name,whatsapp_phone,whatsapp_message,instagram_url,facebook_url,updated_at",
 site_content:"id,section_key,title,body,status,updated_at"
};
const slug=x=>/^[a-z0-9]+(-[a-z0-9]+)*$/.test(x)&&x.length<=120;
const clean=(v,max,required=false)=>{if(typeof v!=="string"||v.includes("\0")||v.length>max||required&&!v.trim())throw Error("Campo inválido");return v.trim();};
const integer=(v,max)=>{if(v===""||v===null||v===undefined||!Number.isSafeInteger(Number(v))||Number(v)<0||Number(v)>max)throw Error("Número inválido");return Number(v);};
export function productPayload(v){
 const p={name:clean(v.name,200,true),sku:clean(v.sku,80,true),slug:clean(v.slug,120,true),category_id:v.category_id,
 description:clean(v.description??"",3000),price_clp:integer(v.price_clp,9000000000000000),stock:integer(v.stock,2147483647),
 sale_price_clp:v.sale_price_clp===""||v.sale_price_clp==null?null:integer(v.sale_price_clp,9000000000000000),
 status:v.status,is_featured:v.is_featured===true};
 if(!slug(p.slug)||!UUID.test(p.category_id)||!["draft","published","archived"].includes(p.status)||p.sale_price_clp!==null&&p.sale_price_clp>=p.price_clp)throw Error("Producto inválido");return p;
}
export function createAdminApi({url,key,fetcher=fetch}){
 if(url!==PROJECT||typeof key!=="string"||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key))throw Error("Configuración inválida");
 let token=null,expires=0,userId=null,role=null,factors=[],generation=0;
 function clear(){generation++;token=null;expires=0;userId=null;role=null;factors=[];}
 async function request(path,{method="GET",body,auth=true,prefer}={}){
  if(auth&&(!token||Date.now()>=expires)){clear();throw Error("Sesión vencida");}
  const g=generation,headers={apikey:key,Accept:"application/json"};
  if(auth)headers.Authorization="Bearer "+token;
  if(body!==undefined)headers["Content-Type"]="application/json";
  if(prefer)headers.Prefer=prefer;
  const r=await fetcher(url+path,{method,headers,body:body===undefined?undefined:JSON.stringify(body),redirect:"error",credentials:"omit",cache:"no-store"});
  if(g!==generation)throw Error("Sesión modificada");
  if(!r.ok){if(auth&&r.status===401)clear();throw Error("Solicitud rechazada ("+r.status+"). No reintentar sin comprobar el estado.");}
  return r.status===204?null:await r.json();
 }
 function install(s){
  if(typeof s?.access_token!=="string"||!Number.isFinite(s.expires_in)||s.expires_in<=0||!UUID.test(s.user?.id??""))throw Error("Respuesta de sesión inválida");
  token=s.access_token;expires=Date.now()+Math.max(0,s.expires_in-5)*1000;userId=s.user.id;role=null;
 }
 async function identity(){
  const u=await request("/auth/v1/user");
  if(u.id!==userId){clear();throw Error("Identidad no válida");}return u;
 }
 async function login(email,password){
  clear();
  try{install(await request("/auth/v1/token?grant_type=password",{method:"POST",body:{email,password},auth:false}));
   const u=await identity();factors=(u.factors??[]).filter(f=>f.factor_type==="totp"&&f.status==="verified"&&UUID.test(f.id));
   return factors.map(f=>({id:f.id,label:f.friendly_name||"Aplicación autenticadora"}));
  }catch(e){clear();throw e;}
 }
 async function enroll(){
  if(factors.length)throw Error("Ya existe un factor verificado");
  await identity();
  const f=await request("/auth/v1/factors",{method:"POST",body:{factor_type:"totp",friendly_name:"TIMELESS V2"}});
  if(!UUID.test(f?.id??"")||typeof f.totp?.secret!=="string")throw Error("Alta MFA inválida");
  factors=[{id:f.id}];return {id:f.id,secret:f.totp.secret};
 }
 async function verify(factorId,code){
  if(!factors.some(f=>f.id===factorId)||!/^\d{6}$/.test(code))throw Error("Código o factor inválido");
  const challenge=await request("/auth/v1/factors/"+factorId+"/challenge",{method:"POST",body:{}});
  if(!UUID.test(challenge?.id??""))throw Error("Desafío inválido");
  install(await request("/auth/v1/factors/"+factorId+"/verify",{method:"POST",body:{challenge_id:challenge.id,code}}));
  return authorize();
 }
 async function authorize(){
  role=null;await identity();
  const q=new URLSearchParams({select:"id,role,is_active",id:"eq."+userId,limit:"1"});
  const p=await request("/rest/v1/profiles?"+q);
  // RLS on profiles is authoritative: verified AAL2, current session and active role.
  if(!Array.isArray(p)||p.length!==1||p[0].id!==userId||p[0].is_active!==true||!ROLES.has(p[0].role))throw Error("Perfil administrativo o MFA no autorizado");
  role=p[0].role;return role;
 }
 async function list(table){
  if(!fields[table])throw Error("Tabla no permitida");
  await authorize();
  const rows=await request("/rest/v1/"+table+"?"+new URLSearchParams({select:fields[table],order:"id",limit:"501"}));
  if(!Array.isArray(rows)||rows.length>500)throw Error("Catálogo excede el límite de esta versión");
  return rows;
 }
 async function save(table,input,old=null){
  await authorize();
  let body;
  if(table==="products")body=productPayload(input);
  else if(table==="categories"){
   body={name:clean(input.name,120,true),slug:clean(input.slug,120,true),is_active:input.is_active===true,sort_order:integer(input.sort_order,2147483647)};
   if(!slug(body.slug))throw Error("Slug inválido");
  }else if(table==="site_settings"){
   if(!["admin","super_admin"].includes(role))throw Error("Requiere administrador");
   body={brand_name:clean(input.brand_name,120,true),whatsapp_phone:clean(input.whatsapp_phone??"",16)||null,whatsapp_message:clean(input.whatsapp_message??"",500),instagram_url:clean(input.instagram_url??"",500)||null,facebook_url:clean(input.facebook_url??"",500)||null};
   if(body.whatsapp_phone&&!/^\+[1-9]\d{6,14}$/.test(body.whatsapp_phone))throw Error("WhatsApp inválido");
   for(const [k,host] of [["instagram_url","instagram.com"],["facebook_url","facebook.com"]])if(body[k]){
    const u=new URL(body[k]);if(u.protocol!=="https:"||![host,"www."+host].includes(u.hostname)||u.username||u.password||u.port)throw Error("Red social inválida");
   }
   if(!old||old.id!==1)throw Error("Configuración inexistente");
  }else if(table==="site_content"){
   body={section_key:"hero",title:clean(input.title,200,true),body:clean(input.body??"",3000),status:input.status};
   if(!["draft","published","archived"].includes(body.status)||old&&old.section_key!=="hero")throw Error("Contenido inválido");
  }else throw Error("Tabla no permitida");
  let query=new URLSearchParams({select:fields[table]});
  if(old){
   if((table==="site_settings"?old.id!==1:!UUID.test(old.id))||typeof old.updated_at!=="string"||!Number.isFinite(Date.parse(old.updated_at)))throw Error("Versión de registro inválida");
   query.set("id","eq."+old.id);query.set("updated_at","eq."+old.updated_at);
  }
  const rows=await request("/rest/v1/"+table+"?"+query,{method:old?"PATCH":"POST",body,prefer:"return=representation"});
  if(!Array.isArray(rows)||rows.length!==1||old&&rows[0].id!==old.id)throw Error("Sin confirmación: registro cambió o permiso denegado. Recarga antes de reintentar.");
  return rows[0];
 }
 async function logout(){try{if(token&&Date.now()<expires)await request("/auth/v1/logout?scope=local",{method:"POST"});}finally{clear();}}
 return Object.freeze({login,enroll,verify,authorize,list,save,logout,clear});
}
