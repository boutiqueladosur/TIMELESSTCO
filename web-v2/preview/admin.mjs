import {createAdminApi} from "../src/admin-api.mjs";
import {publicConfig} from "./public-config.mjs";
const $=id=>document.getElementById(id),msg=t=>{$("status").textContent=t;};
let api,tab="products",records=[],categories=[],old=null,role=null,busy=false;
const titles={products:"Productos",categories:"Categorías",site_settings:"Marca y contacto",site_content:"Banner de texto"};
const specs={
 products:[["name","Nombre","text"],["sku","SKU","text"],["slug","Identificador URL","text"],["category_id","Categoría","category"],["description","Descripción","textarea"],["price_clp","Precio CLP","number"],["sale_price_clp","Oferta CLP","number"],["stock","Stock","number"],["status","Estado","status"],["is_featured","Destacado","checkbox"]],
 categories:[["name","Nombre","text"],["slug","Identificador URL","text"],["sort_order","Orden","number"],["is_active","Activa","checkbox"]],
 site_settings:[["brand_name","Marca","text"],["whatsapp_phone","WhatsApp (+56...)","text"],["whatsapp_message","Mensaje de contacto","textarea"],["instagram_url","Instagram","url"],["facebook_url","Facebook","url"]],
 site_content:[["title","Título","text"],["body","Texto","textarea"],["status","Estado","status"]]
};
function resetSession(){role=null;records=[];categories=[];old=null;$("workspace").hidden=true;$("auth-box").hidden=false;$("login").hidden=false;$("login").reset();$("mfa").hidden=true;$("mfa").reset();$("secret").value="";$("secret-label").hidden=true;$("logout").hidden=true;$("fields").replaceChildren();$("rows").replaceChildren();}
async function run(fn){if(busy)return;busy=true;const buttons=[...document.querySelectorAll("button")];const prior=buttons.map(b=>b.disabled);buttons.forEach(b=>b.disabled=true);try{await fn();}catch(e){msg(e.message||"No se pudo completar");}finally{busy=false;buttons.forEach((b,i)=>b.disabled=prior[i]);}}
function optionList(items){const s=$("mfa").elements.factor;s.replaceChildren();for(const f of items)s.append(new Option(f.label,f.id));}
function createField(key,label,type,value){
 const wrap=document.createElement("label");wrap.textContent=label;
 let input;
 if(type==="category"||type==="status"){input=document.createElement("select");const opts=type==="category"?categories.map(c=>[c.id,c.name]):[["draft","Borrador"],["published","Publicado"],["archived","Desactivado"]];for(const [v,l] of opts)input.append(new Option(l,v));if(value!=null)input.value=value;}
 else if(type==="textarea"){input=document.createElement("textarea");input.value=value??"";}
 else{input=document.createElement("input");input.type=type;if(type==="checkbox")input.checked=value===true;else input.value=value??"";if(type==="number"){input.min="0";input.step="1";}}
 input.name=key;wrap.append(input);return wrap;
}
function edit(row){
 old=row??null;$("editor-title").textContent=row?"Editar registro":"Nuevo registro";$("fields").replaceChildren();
 for(const [key,label,type] of specs[tab])$("fields").append(createField(key,label,type,row?.[key]??(key==="stock"||key==="sort_order"?0:undefined)));
 $("editor").hidden=tab==="site_settings"&&!row;
}
function render(){
 $("table-title").textContent=titles[tab];$("new").hidden=tab==="site_settings"||tab==="site_content"&&records.length>0;$("rows").replaceChildren();
 for(const r of records){const div=document.createElement("div");div.className="product-row";const name=document.createElement("strong");name.textContent=r.name??r.brand_name??r.title??r.id;const button=document.createElement("button");button.textContent="Editar";button.addEventListener("click",()=>{if(!busy)edit(r)});div.append(name,button);$("rows").append(div);}
 if(!records.length)$("rows").textContent="Sin registros.";
 edit(tab==="site_settings"||tab==="site_content"?records[0]??null:null);
}
async function load(next=tab){
 const r=await api.authorize();role=r;$("role").textContent="Rol: "+r;
 const [cs,rs]=await Promise.all([api.list("categories"),next==="categories"?Promise.resolve(null):api.list(next)]);
 tab=next;categories=cs;records=(rs??cs).filter(r=>next!=="site_content"||r.section_key==="hero");render();
}
async function enter(){await load();$("auth-box").hidden=true;$("workspace").hidden=false;$("logout").hidden=false;$("mfa").reset();$("secret").value="";$("secret-label").hidden=true;msg("Sesión administrativa verificada.");}
try{if(publicConfig===null)throw Error("Configura la clave pública V2 antes de acceder.");api=createAdminApi(publicConfig);}catch(e){msg(e.message);$("login").hidden=true;}
$("login").addEventListener("submit",e=>{e.preventDefault();if(!api||busy)return;run(async()=>{const f=new FormData(e.target);const factors=await api.login(f.get("email"),f.get("password"));e.target.reset();$("login").hidden=true;$("mfa").hidden=false;$("logout").hidden=false;optionList(factors);$("enroll").hidden=factors.length>0;$("mfa-note").textContent=factors.length?"Introduce el código de tu autenticador.":"Configura un factor TOTP para continuar.";msg("Contraseña verificada. Falta MFA.");});});
$("enroll").addEventListener("click",()=>run(async()=>{const f=await api.enroll();$("secret").value=f.secret;$("secret-label").hidden=false;optionList([{id:f.id,label:"Nuevo autenticador"}]);$("enroll").hidden=true;msg("Agrega la clave en tu aplicación autenticadora y escribe el código.");}));
$("mfa").addEventListener("submit",e=>{e.preventDefault();run(async()=>{const f=new FormData(e.target);await api.verify(f.get("factor"),f.get("code"));await enter();});});
$("logout").addEventListener("click",()=>run(async()=>{try{await api.logout();}finally{resetSession();msg("Sesión local cerrada.");}}));
for(const b of document.querySelectorAll("[data-tab]"))b.addEventListener("click",()=>run(()=>load(b.dataset.tab)));
$("reload").addEventListener("click",()=>run(()=>load()));$("new").addEventListener("click",()=>{if(!busy)edit(null);});
$("editor").addEventListener("submit",e=>{e.preventDefault();run(async()=>{const input=Object.fromEntries(new FormData(e.target));for(const c of e.target.querySelectorAll('input[type="checkbox"]'))input[c.name]=c.checked;await api.save(tab,input,old);await load();msg("Registro confirmado por Supabase.");});});
// No browser storage for tokens. Remove credentials when leaving the document.
window.addEventListener("pagehide",()=>{api?.clear();resetSession();});
