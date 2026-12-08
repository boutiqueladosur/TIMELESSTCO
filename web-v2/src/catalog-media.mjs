// TIMELESS WEB V2 — product photo service; no secret keys, no DOM writes.
const BUCKET = 'catalog-media';
const MAX_BYTES = 2 * 1024 * 1024;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const TYPES = Object.freeze({'image/jpeg':'jpg','image/png':'png','image/webp':'webp'});
function id(value) { if (typeof value !== 'string' || !UUID.test(value)) throw new Error('UUID inválido'); return value; }
function pathFor(product, path) {
  id(product);
  if (typeof path !== 'string' || !path.startsWith('products/'+product+'/') ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$/.test(path.split('/')[2] || '') ||
      path.split('/').length !== 3) throw new Error('Ruta inválida');
  return path;
}
async function decode(file) {
  const bitmap = await createImageBitmap(file);
  try { return {width:bitmap.width,height:bitmap.height}; }
  finally { bitmap.close(); }
}
export async function validatePhoto(file, inspect = decode) {
  if (!file || !Object.hasOwn(TYPES,file.type) || !Number.isInteger(file.size) || file.size < 12 || file.size > MAX_BYTES) throw new Error('Usa JPG, PNG o WebP de hasta 2 MiB');
  const a = new Uint8Array(await file.slice(0,12).arrayBuffer());
  const jpeg=a[0]===255&&a[1]===216&&a[2]===255;
  const png=[137,80,78,71,13,10,26,10].every((v,i)=>a[i]===v);
  const webp=String.fromCharCode(...a.slice(0,4))==='RIFF'&&String.fromCharCode(...a.slice(8,12))==='WEBP';
  if (!(file.type==='image/jpeg'?jpeg:file.type==='image/png'?png:webp)) throw new Error('Contenido incompatible con el formato');
  const d = await inspect(file);
  if (d.width!==896 || d.height!==1200) throw new Error('La fotografía debe medir 896 × 1200 píxeles');
  return TYPES[file.type];
}
function fail(stage, cause, path) {
  const error = new Error('No se pudo completar: '+stage, {cause});
  error.stage=stage; error.pendingPath=path; return error;
}
export function createMediaService(client, {inspect=decode,randomId=()=>crypto.randomUUID()}={}) {
  if (!client?.storage || !client?.from) throw new Error('Cliente requerido');
  const bucket=client.storage.from(BUCKET);
  async function upload(product,file) {
    id(product);
    const ext=await validatePhoto(file,inspect);
    const path=pathFor(product,'products/'+product+'/'+id(randomId())+'.'+ext);
    try {
      const result=await bucket.upload(path,file,{upsert:false,contentType:file.type,cacheControl:'60'});
      if(result.error) throw result.error;
      return path;
    } catch(error) {throw fail('carga',error,path);}
  }
  async function add({productId,file,alt='',sortOrder=0}) {
    if (!Number.isSafeInteger(sortOrder)||sortOrder<0||typeof alt!=='string'||alt.length>500) throw new Error('Metadatos inválidos');
    const path=await upload(productId,file);
    try {
      const r=await client.from('product_images').insert({product_id:productId,storage_path:path,alt_text:alt,sort_order:sortOrder}).select('id,product_id,storage_path,alt_text,sort_order').single();
      if(r.error||!r.data) throw r.error||new Error('Sin confirmación');
      return r.data;
    }catch(error){throw fail('vinculación',error,path);}
  }
  async function replace({imageId,productId,oldPath,file}) {
    id(imageId);pathFor(productId,oldPath);
    const path=await upload(productId,file);
    try {
      const r=await client.from('product_images').update({storage_path:path}).eq('id',imageId).eq('product_id',productId).eq('storage_path',oldPath).select('id,product_id,storage_path,alt_text,sort_order').maybeSingle();
      if(r.error||!r.data) throw r.error||new Error('La fotografía cambió o no tienes permiso');
      return {image:r.data,previousPath:oldPath};
    }catch(error){throw fail('reemplazo',error,path);}
  }
  async function unlink({imageId,productId,oldPath}) {
    id(imageId);pathFor(productId,oldPath);
    const r=await client.from('product_images').delete().eq('id',imageId).eq('product_id',productId).eq('storage_path',oldPath).select('id').maybeSingle();
    if(r.error||!r.data) throw fail('desvinculación',r.error||new Error('Sin confirmación'),oldPath);
    return {unlinkedPath:oldPath};
  }
  async function signedUrl({productId,path}) {
    pathFor(productId,path);
    const r=await bucket.createSignedUrl(path,60);
    if(r.error||!r.data?.signedUrl) throw fail('lectura',r.error,path);
    return r.data.signedUrl;
  }
  // No automatic physical deletion: ambiguous failures/concurrent links can leave orphans.
  // A separate administrative reconciliation process must handle them safely.
  return Object.freeze({add,replace,unlink,signedUrl});
}
