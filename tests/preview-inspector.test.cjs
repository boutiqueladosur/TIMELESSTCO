const test=require('node:test');
const assert=require('node:assert/strict');
const {mount}=require('../preview-inspector.js');
const bridge=require('../preview-bridge.js').create({
 adminOrigin:'https://admin.example',previewOrigin:'https://preview.example'
});
function fixture(){
 class Element {
  constructor(){this.style={};this.attrs=new Map();this.children=[];this.hidden=false;this.tabIndex=-1;this.scrolls=[];}
  setAttribute(k,v){this.attrs.set(k,v);}
  getAttribute(k){return this.attrs.get(k)??null;}
  removeAttribute(k){this.attrs.delete(k);if(k==='tabindex')this.tabIndex=-1;}
  append(...v){this.children.push(...v);}
  attachShadow(){return new Element();}
  remove(){}
  contains(el){return this===el;}
  getClientRects(){return [1];}
  getBoundingClientRect(){return {left:20,top:20,right:150,bottom:50};}
  scrollIntoView(v){this.scrolls.push(v);}
  closest(){return null;}
 }
 const events=new Map(),docEvents=new Map(),sent=[],queue=[],field=new Element();
 const doc={documentElement:new Element(),createElement:()=>new Element(),
  querySelector:s=>s==='#title'?field:null,
  addEventListener:(k,f)=>docEvents.set(k,f),removeEventListener:k=>docEvents.delete(k)};
 const win={document:doc,Element,location:{origin:'https://preview.example'},
  parent:{postMessage:(...args)=>sent.push(args)},innerWidth:800,innerHeight:600,
  getComputedStyle:()=>({visibility:'visible'}),matchMedia:()=>({matches:true}),
  requestAnimationFrame:f=>{queue.push(f);return queue.length;},cancelAnimationFrame:()=>{},
  addEventListener:(k,f)=>events.set(k,f),removeEventListener:k=>events.delete(k)};
 const dispose=mount(win,bridge,[['title','Título','#title']]);
 const message=(data,origin='https://admin.example',source=win.parent)=>events.get('message')({data,origin,source});
 const click=()=>{let prevented=false;docEvents.get('click')({target:field,preventDefault(){prevented=true;},stopPropagation(){}});return prevented;};
 return {field,message,click,sent,dispose,docEvents,events};
}
test('solo el panel autorizado activa selección y recibe mensajes',()=>{
 const f=fixture();
 f.message({type:'tco:inspect-mode',enabled:true},'https://evil.example');
 assert.equal(f.click(),false);
 f.message({type:'tco:inspect-mode',enabled:true},'https://admin.example',{});
 assert.equal(f.click(),false);
 f.message({type:'tco:inspect-mode',enabled:true});
 assert.equal(f.click(),true);
 assert.deepEqual(f.sent,[[{type:'tco:visual-select',field:'title'},'https://admin.example']]);
 f.dispose();assert.equal(f.events.size,0);assert.equal(f.docEvents.size,0);
});
test('solo se desplazan campos conocidos y se restauran atributos',()=>{
 const f=fixture();f.message({type:'tco:inspect-mode',enabled:true});
 f.message({type:'tco:inspect-focus',field:'unknown'});assert.equal(f.field.scrolls.length,0);
 f.message({type:'tco:inspect-focus',field:'title'});assert.equal(f.field.scrolls.length,1);
 f.message({type:'tco:inspect-mode',enabled:false});assert.equal(f.field.getAttribute('tabindex'),null);
 assert.equal(f.click(),false);f.dispose();
});
