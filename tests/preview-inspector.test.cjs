const test=require('node:test');
const assert=require('node:assert/strict');
const {mount}=require('../preview-inspector.js');
const bridge=require('../preview-bridge.js').create({
 adminOrigin:'https://admin.example',previewOrigin:'https://preview.example'
});
function fixture(){
 class Element {
  constructor(){this.style={};this.attrs=new Map();this.children=[];this.hidden=false;this.isConnected=true;this.parentElement=null;this.rects=[1];this.rect={left:20,top:20,right:150,bottom:50};}
  set tabIndex(v){this.attrs.set('tabindex',String(v));}
  get tabIndex(){return Number(this.attrs.get('tabindex')??-1);}
  setAttribute(k,v){this.attrs.set(k,String(v));}
  getAttribute(k){return this.attrs.get(k)??null;}
  removeAttribute(k){this.attrs.delete(k);}
  append(...v){this.children.push(...v);for(const n of v)n.parentElement=this;}
  attachShadow(){this.shadow=new Element();return this.shadow;}
  remove(){this.isConnected=false;}
  contains(el){for(let n=el;n;n=n.parentElement)if(n===this)return true;return false;}
  getClientRects(){return this.rects;}
  getBoundingClientRect(){return this.rect;}
  scrollIntoView(v){this.scrolls??=[];this.scrolls.push(v);}
  closest(){return null;}
 }
 const events=new Map(),docEvents=new Map(),sent=[],queue=[],nodes=new Map();
 const doc={documentElement:new Element(),createElement:()=>new Element(),
  querySelector:s=>nodes.get(s)||null,
  addEventListener:(k,f)=>docEvents.set(k,f),removeEventListener:k=>docEvents.delete(k)};
 const win={document:doc,Element,Node:Element,location:{origin:'https://preview.example'},
  parent:{postMessage:(...args)=>sent.push(args)},innerWidth:800,innerHeight:600,
  getComputedStyle:()=>({visibility:'visible'}),matchMedia:()=>({matches:true}),
  requestAnimationFrame:f=>{queue.push(f);return queue.length;},cancelAnimationFrame:()=>{},
  addEventListener:(k,f)=>events.set(k,f),removeEventListener:k=>events.delete(k)};
 const field=new Element();field.setAttribute('tabindex','4');nodes.set('#title',field);
 const dispose=mount(win,bridge,[['title','Título','#title']]);
 const message=(data,origin='https://admin.example',source=win.parent)=>events.get('message')({data,origin,source});
 const flush=()=>{while(queue.length)queue.shift()();};
 const click=target=>{let prevented=false;docEvents.get('click')({target:target||field,preventDefault(){prevented=true;},stopPropagation(){}});return prevented;};
 const shadow=doc.documentElement.children[0].shadow;
 return {field,nodes,message,click,sent,dispose,docEvents,events,flush,shadow};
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
test('resalta elementos seleccionados y limita el cuadro al viewport',()=>{
 const f=fixture();f.message({type:'tco:inspect-mode',enabled:true});
 f.docEvents.get('pointerover')({target:f.field,pointerType:'mouse'});f.flush();
 assert.equal(f.shadow.children[3].hidden,false);
 const child=new f.field.constructor();f.field.append(child);
 f.docEvents.get('pointerout')({target:f.field,relatedTarget:child});f.flush();
 assert.equal(f.shadow.children[3].hidden,false);
 f.docEvents.get('pointerout')({target:f.field,relatedTarget:new f.field.constructor()});f.flush();
 assert.equal(f.shadow.children[3].hidden,true);
 f.message({type:'tco:inspect-focus',field:'title'});f.flush();
 assert.equal(f.shadow.children[1].hidden,false);
 assert.equal(f.shadow.children[2].textContent,'Título');
 f.field.rect={left:-20,top:5,right:900,bottom:50};
 f.message({type:'tco:visual-state',value:{}});f.flush();
 assert.equal(f.shadow.children[1].style.left,'0px');
 assert.equal(f.shadow.children[1].style.width,'800px');
 assert.equal(f.click(),true);
 assert.equal(f.sent.at(-1)[0].type,'tco:visual-select');
 f.dispose();
});
test('un elemento no visible informa al panel y los campos insertados recuperan tabindex',()=>{
 const f=fixture();f.message({type:'tco:inspect-mode',enabled:true});
 const original=f.field;
 f.message({type:'tco:inspect-focus',field:'title'});assert.equal(original.scrolls.length,1);
 original.isConnected=false;
 const replacement=new original.constructor();replacement.rects=[];
 f.nodes.set('#title',replacement);
 f.message({type:'tco:visual-state',value:{}}); // Refreshes the cached DOM reference.
 assert.equal(original.getAttribute('tabindex'),'4');
 assert.equal(replacement.getAttribute('tabindex'),'0');
 f.message({type:'tco:inspect-focus',field:'title'});
 assert.deepEqual(f.sent.at(-1),[{type:'tco:inspect-unavailable',field:'title'},'https://admin.example']);
 f.message({type:'tco:inspect-mode',enabled:false});
 assert.equal(original.getAttribute('tabindex'),'4');
 assert.equal(replacement.getAttribute('tabindex'),null);
 f.dispose();
});
