import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import vm from 'node:vm';
const src = readFileSync(new URL('../js/store.js', import.meta.url), 'utf8');
function element(dataset={}) {
  const classes=new Set(), attrs=new Map();
  return {dataset, inert:false, disabled:false, textContent:'', children:[], listeners:{},
    classList:{add:(...a)=>a.forEach(x=>classes.add(x)),remove:(...a)=>a.forEach(x=>classes.delete(x)),contains:x=>classes.has(x),toggle(x,b=!classes.has(x)){if(b)classes.add(x);else classes.delete(x);return b;}},
    setAttribute(k,v){attrs.set(k,String(v));},getAttribute(k){return attrs.get(k)??null;},
    contains(x){return x===this||this.children.some(c=>c.contains(x));},
    append(...a){this.children.push(...a);},appendChild(x){this.children.push(x);return x;},replaceChildren(...a){this.children=a;},
    addEventListener(k,fn){this.listeners[k]=fn;},focus(){},closest(){return null;},querySelectorAll(){return [];}
  };
}
const ids=new Map(['cart-items','cart-count','cart-subtotal','whatsapp-checkout','clear-cart-btn','dev-whatsapp-notice','whatsapp-preview-box','floating-cart-btn','floating-cart-count','scroll-top-btn','cart-close','undo-banner','undo-message','undo-cart-btn'].map(k=>[k,element()]));
const nav=['all','cat-carteras','cat-bolsos','cat-mochilas'].flatMap(category=>[element({category}),element({category})]);
const bg=new Map(['#env-banner','header.site-header','section.hero-section','main.main-catalog','footer.site-footer','div.floating-actions'].map(k=>[k,element()]));
const storage={value:''};const boot=[];
const context=vm.createContext({console,storage,document:{activeElement:null,body:element(),getElementById:k=>ids.get(k)??null,querySelector:k=>bg.get(k)??null,querySelectorAll:k=>k==='.nav-link'?nav:[],createElement:()=>element(),addEventListener:(k,fn)=>boot.push([k,fn])},window:{localStorage:{getItem:()=>storage.value,setItem:(_,v)=>storage.value=v},setTimeout:()=>1,clearTimeout:()=>{}},HTMLElement:class {}});
vm.runInContext(src,context);
assert(boot.some(([k])=>k==='DOMContentLoaded'),'Missing boot handler');
const run=code=>vm.runInContext(code,context);
run("state.products=[{id:'a',active:true,stock:4,price:100,offer_price:null,name:'A',sku:'A'},{id:'b',active:true,stock:0},{id:'c',active:false,stock:5}];state.cart=[]");
const check=(name,code)=>{assert.equal(typeof code==='function'?code():run(code),true,name);console.log('PASS '+name);};
check('H09-01 agregar 12 con stock 4',"Array.from({length:12},()=>addToCart('a')).every(Boolean)&&state.cart[0].qty===12");
check('H09-02 incremento por encima del stock',"updateCartQty('a',1);state.cart[0].qty===13");
check('H09-03 disminuir',"updateCartQty('a',-1);state.cart[0].qty===12");
check('H09-04 agotados e inactivos',"addToCart('b')===false&&addToCart('c')===false");
check('H09-05 subtotal y mensaje',()=>run("buildWhatsAppMessage().includes('12x A')&&buildWhatsAppMessage().includes(formatCLP(1200))")&&ids.get('cart-subtotal').textContent===run('formatCLP(1200)'));
check('H09-06 persistencia',"storage.value=JSON.stringify([{id:'a',qty:150},{id:'b',qty:10},{id:'c',qty:10},{id:'a',qty:1.2}]);loadSanitizedCart().length===1&&loadSanitizedCart()[0].qty===150");
check('H09-07 eliminar al llegar a cero',"updateCartQty('a',-12);state.cart.length===0");
check('H09-08 cantidades invalidas',"storage.value=JSON.stringify([{id:'a',qty:-2},{id:'a',qty:0},{id:'a',qty:9007199254740992}]);loadSanitizedCart().length===0");
check('H09-09 boton + habilitado',()=>{run("state.cart=[{id:'a',qty:12}];renderCart()");const row=ids.get('cart-items').children[0];const plus=row.children[1].children[0].children[2];return plus.disabled===false;});
check('A11y-01 sincronizar navegacion',()=>{run("syncCategoryButtons('cat-bolsos')");return nav.every(b=>b.getAttribute('aria-pressed')===String(b.dataset.category==='cat-bolsos')&&b.classList.contains('active')===(b.dataset.category==='cat-bolsos'));});
check('A11y-02 inert activado y desactivado',()=>{run('syncBackgroundInert(true)');if(![...bg.values()].every(x=>x.inert===true))return false;run('syncBackgroundInert(false)');return [...bg.values()].every(x=>x.inert===false);});
check('Seguridad-01 checkout bloqueado',()=>run('isProductionCheckoutAllowed()===false')&&ids.get('whatsapp-checkout').disabled===true);
