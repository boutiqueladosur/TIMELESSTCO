import {demo,money,price,catalog,changeBag,bagRows,editProduct,readPublicCatalog} from "../src/commercial-model.mjs";
import {publicConfig} from "./public-config.mjs";
import {linkedPhotos,createPublicMediaReader} from "../src/public-media.mjs";
const liveConfig=new URLSearchParams(location.search).get("demo")==="1"?null:publicConfig;
let data=demo(),bag=new Map(),editing=null;
const readPhoto=liveConfig?createPublicMediaReader(liveConfig):null;
let renderController=new AbortController();
const $=id=>document.getElementById(id);
const el=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=String(text);if(cls)n.className=cls;return n;};
const btn=(text,fn,disabled=false)=>{const n=el("button",text);n.type="button";n.disabled=disabled;n.addEventListener("click",fn);return n;};
const msg=text=>{$("message").textContent=text;};
const form=$("product-form");
function options(select,items,all=false){select.replaceChildren();if(all)select.append(new Option("Todas",""));for(const c of items)select.append(new Option(c.name,c.id));}
function setEdit(p){editing=p?.id??null;form.reset();options(form.elements.category_id,data.categories);$("form-title").textContent=p?"Editar producto":"Nuevo producto";for(const k of ["name","sku","category_id","price_clp","sale_price_clp","stock","status","description"])if(p)form.elements[k].value=p[k]??"";}
function change(id,delta){try{bag=changeBag(bag,data,id,delta);msg("Bolsa actualizada");renderBag();}catch(e){msg(e.message);}}
function renderBag(){const rows=bagRows(bag,data);bag=new Map(rows.map(({p,qty})=>[p.id,qty]));$("bag-open").textContent="Mi bolsa ("+rows.reduce((s,r)=>s+r.qty,0)+")";$("bag-rows").replaceChildren();for(const {p,qty} of rows){const n=el("div",undefined,"bag-row");n.append(el("span",p.name+" · "+money(price(p))),btn("−",()=>change(p.id,-1)),el("span",qty),btn("+",()=>change(p.id,1),qty>=p.stock),btn("Quitar",()=>change(p.id,-qty)));$("bag-rows").append(n);}if(!rows.length)$("bag-rows").append(el("p","Tu bolsa está vacía."));$("total").textContent="Total referencial: "+money(rows.reduce((s,r)=>s+price(r.p)*r.qty,0));}
function gallery(p,signal){
 const frame=el("div",undefined,"photo"),placeholder=el("span","Vista de producto");
 frame.append(placeholder);
 const photos=linkedPhotos(p);
 if(!readPhoto||!photos.length)return frame;
 const img=el("img");img.width=896;img.height=1200;img.decoding="async";img.referrerPolicy="no-referrer";img.hidden=true;
 frame.append(img);
 let selected=0,revision=0;
 const count=el("span","1 / "+photos.length,"gallery-count");
 const prev=btn("‹",()=>load((selected+photos.length-1)%photos.length));prev.setAttribute("aria-label","Fotografía anterior");
 const next=btn("›",()=>load((selected+1)%photos.length));next.setAttribute("aria-label","Fotografía siguiente");
 const controls=el("div",undefined,"gallery-controls");if(photos.length>1)controls.append(prev,count,next);
 frame.append(controls);
 async function load(index){
  selected=index;const stamp=++revision;
  try{
   const url=await readPhoto(p,photos[index].id,{signal});
   if(signal.aborted||stamp!==revision)return;
   const pending=new Image();pending.referrerPolicy="no-referrer";pending.src=url;
   await pending.decode();
   if(signal.aborted||stamp!==revision)return;
   img.src=url;img.alt=photos[index].alt_text||p.name;
   img.hidden=false;placeholder.hidden=true;count.textContent=(index+1)+" / "+photos.length;
  }catch{
   if(signal.aborted||stamp!==revision)return;
   selected=img.hidden?0:Number(count.textContent.split(" / ")[0])-1;
   if(img.hidden)placeholder.textContent="Fotografía no disponible";
  }
 }
 void load(0);return frame;
}
function renderStore(){renderController.abort();renderController=new AbortController();const rows=catalog(data,{search:$("search").value,category:$("category").value,sort:$("sort").value});$("grid").replaceChildren();$("hero-title").textContent=data.hero.title;$("hero-body").textContent=data.hero.body;for(const p of rows){const n=el("article",undefined,"card");n.append(gallery(p,renderController.signal),el("span",p.stock>0?"Disponible":"Agotado","muted"),el("h3",p.name),el("p",p.description||""),el("strong",money(price(p))),btn("Agregar a bolsa",()=>change(p.id,1),!p.stock));$("grid").append(n);}if(!rows.length)$("grid").append(el("p","No se encontraron productos."));renderBag();}
function renderAdmin(){$("stats").replaceChildren();for(const [label,value] of [["Productos",data.products.length],["Publicados",catalog(data).length],["Sin stock",data.products.filter(p=>p.stock===0).length]]){const n=el("div",undefined,"stat");n.append(el("span",label),el("strong",value));$("stats").append(n);}$("rows").replaceChildren();for(const p of data.products){const n=el("div",undefined,"product-row"),d=el("div");d.append(el("strong",p.name),el("small",p.sku+" · "+p.status+" · "+money(price(p))+" · Stock "+p.stock));n.append(d,btn("Editar",()=>setEdit(p)));$("rows").append(n);}}
function show(admin){$("store").hidden=admin;$("admin").hidden=!admin;if(admin)renderAdmin();else renderStore();}
$("store-tab").addEventListener("click",()=>show(false));$("admin-tab").addEventListener("click",()=>{if(liveConfig!==null)location.href="admin.html";else show(true);});$("bag-open").addEventListener("click",()=>{$("bag-dialog").showModal();});$("bag-close").addEventListener("click",()=>$("bag-dialog").close());
$("new").addEventListener("click",()=>setEdit(null));form.addEventListener("submit",e=>{e.preventDefault();try{data=editProduct(data,Object.fromEntries(new FormData(form)),editing);setEdit(null);renderAdmin();renderStore();msg("Cambio local guardado; sin conexión a producción.");}catch(err){msg(err.message);}});
options($("category"),data.categories,true);for(const id of ["search","category","sort"])$(id).addEventListener(id==="search"?"input":"change",renderStore);setEdit(null);show(false);

if(liveConfig!==null){
  // A configured preview is strictly read-only. Never fall back to fictitious
  // products on a failed real read; never reuse the demo editor for real rows.
  $("admin-tab").textContent="Administración";
  $("mode").textContent="V2 · Solo lectura · Cargando catálogo";
  data={categories:[],products:[],settings:{},hero:{title:"Colección TIMELESS",body:"Cargando catálogo..."}};
  options($("category"),[],true);renderStore();
  try{
    data=await readPublicCatalog(liveConfig);
    $("mode").textContent="V2 · Catálogo de lectura · Sin compras ni reservas";
  }catch{
    data.hero.body="No fue posible cargar el catálogo.";
    $("mode").textContent="V2 · Catálogo no disponible";
  }
  options($("category"),data.categories,true);renderStore();
}
