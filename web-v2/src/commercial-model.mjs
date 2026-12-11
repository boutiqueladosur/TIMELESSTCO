// Commercial V2 model. No credentials, persistence, or inventory reservation.
export const demo = () => ({
  categories:[{id:"carteras",name:"Carteras",is_active:true},{id:"bolsos",name:"Bolsos",is_active:true},{id:"mochilas",name:"Mochilas",is_active:true}],
  products:[
    {id:"demo-1",category_id:"carteras",sku:"DEMO-001",name:"Cartera clásica",price_clp:29990,sale_price_clp:null,stock:5,status:"published",description:"Modelo de demostración.",is_featured:true},
    {id:"demo-2",category_id:"bolsos",sku:"DEMO-002",name:"Bolso editorial",price_clp:39990,sale_price_clp:34990,stock:3,status:"published",description:"Modelo de demostración.",is_featured:false},
    {id:"demo-3",category_id:"mochilas",sku:"DEMO-003",name:"Mochila urbana",price_clp:32990,sale_price_clp:null,stock:0,status:"published",description:"Modelo de demostración.",is_featured:false}
  ],
  settings:{brand_name:"TIMELESS TCO",whatsapp_phone:null},
  hero:{title:"Detalles que reflejan tu esencia",body:"Siluetas atemporales para acompañar cada momento."}
});
export const money = n => new Intl.NumberFormat("es-CL",{style:"currency",currency:"CLP"}).format(n);
export const price = p => p.sale_price_clp ?? p.price_clp;
export function catalog(data,{search="",category="",sort="featured"}={}){
  const active = new Set(data.categories.filter(c=>c.is_active===true).map(c=>c.id));
  const q=search.trim().toLocaleLowerCase("es");
  const rows=data.products.filter(p=>p.status==="published"&&active.has(p.category_id)&&(!category||p.category_id===category)&&[p.name,p.sku].some(v=>String(v??"").toLocaleLowerCase("es").includes(q)));
  return rows.sort((a,b)=>sort==="price-asc"?price(a)-price(b):sort==="price-desc"?price(b)-price(a):sort==="name"?a.name.localeCompare(b.name,"es"):Number(!!b.is_featured)-Number(!!a.is_featured));
}
export function changeBag(bag,data,id,delta){
  if(!Number.isInteger(delta))throw Error("Cantidad inválida");
  const p=catalog(data).find(x=>x.id===id);
  const next=new Map(bag);
  const qty=(next.get(id)||0)+delta;
  if(qty<=0){next.delete(id);return next;}
  if(!p||!Number.isSafeInteger(p.stock)||qty>p.stock)throw Error("Stock disponible insuficiente");
  next.set(id,qty);return next;
}
export function bagRows(bag,data){
  return catalog(data).filter(p=>bag.has(p.id)&&p.stock>0).map(p=>({p,qty:Math.min(bag.get(p.id),p.stock)}));
}
export function editProduct(data,input,id){
  const name=String(input.name??"").trim(),sku=String(input.sku??"").trim();
  const price_clp=Number(input.price_clp),stock=Number(input.stock);
  const sale_price_clp=input.sale_price_clp===""||input.sale_price_clp==null?null:Number(input.sale_price_clp);
  if(!name||name.length>200||!sku||sku.length>80||input.price_clp===""||input.stock===""||!Number.isSafeInteger(price_clp)||price_clp<0||price_clp>9000000000000000||!Number.isInteger(stock)||stock<0||stock>2147483647||!["draft","published","archived"].includes(input.status)||!data.categories.some(c=>c.id===input.category_id)||sale_price_clp!==null&&(!Number.isSafeInteger(sale_price_clp)||sale_price_clp<0||sale_price_clp>=price_clp)||data.products.some(p=>p.id!==id&&p.sku===sku))throw Error("Revisa nombre, SKU, categoría, precio, oferta, stock y estado.");
  const old=data.products.find(p=>p.id===id);
  if(id&&!old)throw Error("Producto no encontrado");
  const item={...old,id:id||crypto.randomUUID(),name,sku,category_id:input.category_id,price_clp,sale_price_clp,stock,status:input.status,description:String(input.description??"").slice(0,3000)};
  return {...data,products:old?data.products.map(p=>p.id===id?item:p):[...data.products,item]};
}
// Read-only Data API adapter. No user JWT or service-role key accepted.
export async function readPublicCatalog({url,key,fetcher=fetch}){
  if(url!=="https://mwfmuzctogvzdttatfbh.supabase.co"||typeof key!=="string"||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key))throw Error("Configuración pública inválida");
  async function get(table,query){
    const r=await fetcher(url+"/rest/v1/"+table+"?"+new URLSearchParams(query),{method:"GET",headers:{apikey:key,Accept:"application/json"},credentials:"omit",redirect:"error",cache:"no-store"});
    if(!r.ok)throw Error("Catálogo no disponible");
    const rows=await r.json();if(!Array.isArray(rows))throw Error("Respuesta inválida");return rows;
  }
  const [categories,products,settings,hero]=await Promise.all([
    get("categories",{select:"id,name,is_active",is_active:"eq.true",order:"sort_order,id",limit:"500"}),
    get("products",{select:"id,category_id,sku,name,description,price_clp,sale_price_clp,stock,status,is_featured,product_images(id,storage_path,alt_text,sort_order)",status:"eq.published",order:"id",limit:"500"}),
    get("site_settings",{select:"brand_name,whatsapp_phone",id:"eq.1",limit:"1"}),
    get("site_content",{select:"title,body",section_key:"eq.hero",status:"eq.published",limit:"1"})
  ]);
  return {categories,products,settings:settings[0]??{brand_name:"TIMELESS TCO"},hero:hero[0]??{title:"Colección TIMELESS",body:""}};
}
