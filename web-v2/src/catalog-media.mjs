// TIMELESS WEB V2 — product photo service; no secret keys, no DOM writes.
const BUCKET = 'catalog-media';
const MAX_BYTES = 2 * 1024 * 1024;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const NIL = '00000000-0000-0000-0000-000000000000';
const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
export const PHOTO_DIMENSIONS = Object.freeze({width:896,height:1200});
const TYPES = Object.freeze({'image/jpeg':'jpg','image/png':'png','image/webp':'webp'});
function id(value) { if (typeof value !== 'string' || !UUID.test(value) || value===NIL) throw new Error('UUID inválido'); return value; }
function pathFor(product, path) {
  id(product);
  if (typeof path !== 'string' || !path.startsWith('products/'+product+'/') ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$/.test(path.split('/')[2] || '') ||
      path.split('/').length !== 3 || path.split('/')[2].split('.')[0]===NIL) throw new Error('Ruta inválida');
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
  if (d?.width!==PHOTO_DIMENSIONS.width || d?.height!==PHOTO_DIMENSIONS.height) throw new Error('La fotografía debe medir 896 × 1200 píxeles');
  return TYPES[file.type];
}
function fail(stage, cause, path, productId, imageId) {
  const error = new Error('No se pudo completar: '+stage, {cause});
  error.stage=stage;
  if(path) {
    error.pendingPath=path;
    // A candidate is NOT proof of an orphan: a response may have been lost.
    error.reconciliation=Object.freeze({bucket:BUCKET,path,productId,imageId,stage,action:'verify-before-cleanup'});
  }
  return error;
}
export function createMediaService(client, {inspect=decode,randomId=()=>crypto.randomUUID()}={}) {
  if (typeof client?.storage?.from!=='function' || typeof client?.from!=='function') throw new Error('Cliente requerido');
  const bucket=client.storage.from(BUCKET);
  if (typeof bucket?.upload!=='function' || typeof bucket?.createSignedUrl!=='function') throw new Error('Cliente Storage inválido');
  if (typeof inspect!=='function' || typeof randomId!=='function') throw new Error('Dependencias inválidas');
  async function upload(product,file) {
    id(product);
    const ext=await validatePhoto(file,inspect);
    const generated=randomId();
    if(typeof generated!=='string'||!UUID_V4.test(generated)) throw new Error('UUID v4 requerido para la nueva fotografía');
    const path=pathFor(product,'products/'+product+'/'+generated+'.'+ext);
    try {
      const result=await bucket.upload(path,file,{upsert:false,contentType:file.type,cacheControl:'60'});
      if(result.error) throw result.error;
      return path;
    } catch(error) {throw fail('carga',error,path,product);}
  }
  async function add({productId,file,alt='',sortOrder=0}) {
    if (!Number.isInteger(sortOrder)||sortOrder<0||sortOrder>2147483647||typeof alt!=='string') throw new Error('Metadatos inválidos');
    alt=alt.trim();
    if ([...alt].length>500 || alt.includes('\u0000')) throw new Error('Metadatos inválidos');
    const path=await upload(productId,file);
    try {
      const r=await client.from('product_images').insert({product_id:productId,storage_path:path,alt_text:alt,sort_order:sortOrder}).select('id,product_id,storage_path,alt_text,sort_order').single();
      if(r.error||r.data?.storage_path!==path) throw r.error||new Error('Sin confirmación');
      return r.data;
    }catch(error){throw fail('vinculación',error,path,productId);}
  }
  async function replace({imageId,productId,oldPath,file}) {
    id(imageId);pathFor(productId,oldPath);
    const path=await upload(productId,file);
    try {
      const r=await client.from('product_images').update({storage_path:path}).eq('id',imageId).eq('product_id',productId).eq('storage_path',oldPath).select('id,product_id,storage_path,alt_text,sort_order').maybeSingle();
      if(r.error||r.data?.id!==imageId||r.data?.storage_path!==path) throw r.error||new Error('La fotografía cambió o no tienes permiso');
      return {image:r.data,previousPath:oldPath};
    }catch(error){throw fail('reemplazo',error,path,productId,imageId);}
  }
  async function unlink({imageId,productId,oldPath}) {
    id(imageId);pathFor(productId,oldPath);
    try {
      const r=await client.from('product_images').delete().eq('id',imageId).eq('product_id',productId).eq('storage_path',oldPath).select('id').maybeSingle();
      if(r.error||r.data?.id!==imageId) throw r.error||new Error('Sin confirmación');
      return {unlinkedPath:oldPath};
    }catch(error){throw fail('desvinculación',error,oldPath,productId,imageId);}
  }
  async function signedUrl({productId,path}) {
    pathFor(productId,path);
    try {
      const linked=await client.from('product_images').select('id').eq('product_id',productId).eq('storage_path',path).maybeSingle();
      if(linked.error||!linked.data?.id) throw linked.error||new Error('Fotografía no vinculada o no accesible');
      const r=await bucket.createSignedUrl(path,60);
      if(r.error||typeof r.data?.signedUrl!=='string'||!r.data.signedUrl) throw r.error||new Error('Sin enlace');
      return r.data.signedUrl;
    }catch(error){throw fail('lectura',error);}
  }
  // No automatic physical deletion: ambiguous failures/concurrent links can leave orphans.
  // A separate administrative reconciliation process must handle them safely.
  return Object.freeze({add,replace,unlink,signedUrl});
}
