import test from 'node:test';
import assert from 'node:assert/strict';
import {validatePhoto,createMediaService} from '../src/catalog-media.mjs';
const product='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const image='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const next='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const old='products/'+product+'/'+image+'.jpg';
const expected='products/'+product+'/'+next+'.jpg';
const photo=new Blob([Uint8Array.of(255,216,255,0,0,0,0,0,0,0,0,0)],{type:'image/jpeg'});
const inspect=async()=>({width:896,height:1200});
function fixture({uploadError=null,writeError=null,data={id:image,storage_path:expected},readData={id:image},readError=null,throwWrite=false,signError=null}={}){
 const calls=[];
 let operation='read';
 const query={
 insert(v){operation='write';calls.push(['insert',v]);return this;},
 update(v){operation='write';calls.push(['update',v]);return this;},
 delete(){operation='write';calls.push(['delete']);return this;},
 eq(k,v){calls.push(['eq',k,v]);return this;},
 select(v){calls.push(['select',v]);return this;},
 async single(){if(throwWrite)throw new Error('network');return {data,error:writeError};},
 async maybeSingle(){if(operation==='read')return {data:readData,error:readError};if(throwWrite)throw new Error('network');return {data,error:writeError};}
 };
 const client={storage:{from(name){assert.equal(name,'catalog-media');return {
 async upload(...args){calls.push(['upload',...args]);return {error:uploadError};},
 async createSignedUrl(path,ttl){calls.push(['sign',path,ttl]);return {data:signError?null:{signedUrl:'https://example.invalid/signed'},error:signError};}
 };}},from(table){assert.equal(table,'product_images');return query;}};
 return {calls,service:createMediaService(client,{inspect,randomId:()=>next})};
}
test('validates exact dimensions and matching file signature',async()=>{
 assert.equal(await validatePhoto(photo,inspect),'jpg');
 await assert.rejects(validatePhoto(photo,async()=>({width:900,height:1200})),/896/);
 await assert.rejects(validatePhoto(new Blob([new Uint8Array(12)],{type:'image/jpeg'}),inspect),/Contenido/);
 await assert.rejects(validatePhoto(new Blob([new Uint8Array(2097153)],{type:'image/jpeg'}),inspect),/2 MiB/);
});
test('uploads without overwrite and links after upload',async()=>{
 const {service,calls}=fixture();
 await service.add({productId:product,file:photo});
 assert.equal(calls[0][0],'upload');
 assert.equal(calls[0][1],expected);
 assert.equal(calls[0][3].upsert,false);
 assert.equal(calls[1][0],'insert');
 assert.equal(calls[1][1].storage_path,expected);
});
test('failed upload does not link',async()=>{
 const {service,calls}=fixture({uploadError:new Error('denied')});
 await assert.rejects(service.add({productId:product,file:photo}),e=>e.stage==='carga'&&e.pendingPath===expected);
 assert.equal(calls.length,1);
});
test('replacement compares previous path and preserves prior file',async()=>{
 const {service,calls}=fixture();
 assert.equal((await service.replace({imageId:image,productId:product,oldPath:old,file:photo})).previousPath,old);
 assert.ok(calls.some(x=>x[0]==='eq'&&x[1]==='storage_path'&&x[2]===old));
 assert.ok(!calls.some(x=>x[0]==='delete'));
});
test('stale replacement returns candidate path without deleting',async()=>{
 const {service,calls}=fixture({data:null});
 await assert.rejects(service.replace({imageId:image,productId:product,oldPath:old,file:photo}),e=>e.stage==='reemplazo'&&e.pendingPath===expected);
 assert.ok(!calls.some(x=>x[0]==='delete'));
});
test('unlink compares product and prior path',async()=>{
 const {service,calls}=fixture();
 assert.equal((await service.unlink({imageId:image,productId:product,oldPath:old})).unlinkedPath,old);
 assert.ok(calls.some(x=>x[0]==='eq'&&x[1]==='product_id'&&x[2]===product));
 assert.ok(calls.some(x=>x[0]==='eq'&&x[1]==='storage_path'&&x[2]===old));
});
test('signs only valid product paths for 60 seconds',async()=>{
 const {service,calls}=fixture();
 await assert.rejects(service.signedUrl({productId:product,path:'other/file.jpg'}),/Ruta/);
 assert.equal(calls.length,0);
 await service.signedUrl({productId:product,path:old});
 assert.ok(calls.some(x=>x[0]==='eq'&&x[1]==='storage_path'&&x[2]===old));
 assert.deepEqual(calls.at(-1),['sign',old,60]);
});

test('rejects non-function client APIs and invalid bucket before IO',()=>{
 for(const client of [null,{}, {storage:{from:1},from(){}},{storage:{from(){}},from:1},{storage:{from(){return {}; }},from(){}}]){
  assert.throws(()=>createMediaService(client),/Cliente/);
 }
});
test('rejects mismatched declared MIME and nil UUID',async()=>{
 const pngNamedJpeg=new Blob([Uint8Array.of(137,80,78,71,13,10,26,10,0,0,0,0)],{type:'image/jpeg'});
 await assert.rejects(validatePhoto(pngNamedJpeg,inspect),/Contenido/);
 const {service,calls}=fixture();
 await assert.rejects(service.add({productId:'00000000-0000-0000-0000-000000000000',file:photo}),/UUID/);
 assert.equal(calls.length,0);
});
test('validates metadata before upload and trims alt text',async()=>{
 const {service,calls}=fixture();
 for(const sortOrder of [-1,1.5,2147483648,NaN]) await assert.rejects(service.add({productId:product,file:photo,sortOrder}),/Metadatos/);
 for(const alt of ['a'.repeat(501),'a'+String.fromCharCode(0),42]) await assert.rejects(service.add({productId:product,file:photo,alt}),/Metadatos/);
 assert.equal(calls.length,0);
 await service.add({productId:product,file:photo,alt:'  Cartera negra  '});
 assert.equal(calls.find(x=>x[0]==='insert')[1].alt_text,'Cartera negra');
});
test('insert failure exposes candidate, not deletion instruction',async()=>{
 const {service,calls}=fixture({writeError:new Error('insert denied')});
 await assert.rejects(service.add({productId:product,file:photo}),e=>e.stage==='vinculación'&&e.pendingPath===expected&&e.reconciliation.action==='verify-before-cleanup'&&e.reconciliation.productId===product);
 assert.ok(!calls.some(x=>x[0]==='delete'));
});
test('update failure or network loss preserves both paths',async()=>{
 for(const opts of [{writeError:new Error('update denied')},{throwWrite:true}]){
  const {service,calls}=fixture(opts);
  await assert.rejects(service.replace({imageId:image,productId:product,oldPath:old,file:photo}),e=>e.stage==='reemplazo'&&e.pendingPath===expected&&e.reconciliation.imageId===image);
  assert.ok(!calls.some(x=>x[0]==='delete'));
 }
});
test('unlink failure or network loss is not proof of orphan',async()=>{
 for(const opts of [{writeError:new Error('delete denied')},{throwWrite:true},{data:null}]){
  const {service}=fixture(opts);
  await assert.rejects(service.unlink({imageId:image,productId:product,oldPath:old}),e=>e.stage==='desvinculación'&&e.pendingPath===old&&e.reconciliation.action==='verify-before-cleanup');
 }
});
test('signed read rejects inaccessible or unlinked records before signing',async()=>{
 for(const opts of [{readData:null},{readError:new Error('denied')}]) {
  const {service,calls}=fixture(opts);
  await assert.rejects(service.signedUrl({productId:product,path:old}),e=>e.stage==='lectura'&&!e.pendingPath);
  assert.ok(!calls.some(x=>x[0]==='sign'));
 }
});
test('signed URL failure is not a cleanup candidate',async()=>{
 const {service}=fixture({signError:new Error('denied')});
 await assert.rejects(service.signedUrl({productId:product,path:old}),e=>e.stage==='lectura'&&!e.reconciliation);
});
