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
function fixture({uploadError=null,writeError=null,data={id:image,storage_path:expected}}={}){
 const calls=[];
 const query={
 insert(v){calls.push(['insert',v]);return this;},
 update(v){calls.push(['update',v]);return this;},
 delete(){calls.push(['delete']);return this;},
 eq(k,v){calls.push(['eq',k,v]);return this;},
 select(v){calls.push(['select',v]);return this;},
 async single(){return {data,error:writeError};},
 async maybeSingle(){return {data,error:writeError};}
 };
 const client={storage:{from(name){assert.equal(name,'catalog-media');return {
 async upload(...args){calls.push(['upload',...args]);return {error:uploadError};},
 async createSignedUrl(path,ttl){calls.push(['sign',path,ttl]);return {data:{signedUrl:'https://example.invalid/signed'}};}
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
 assert.deepEqual(calls[0],['sign',old,60]);
});
