/* Shared presentation contract. No HTML/CSS from database is executed. */
(function siteVisual(root){
'use strict';
const KEY='visual-editor-v1';
const fields=[
 ['banner','Banner superior','#notice',180,'Novedades TIMELESS TCO'],
 ['heroTitle','Título de portada','#hero-heading',180,'Elegancia que perdura.'],
 ['heroBody','Descripción de portada','.hero-copy p',800,'Carteras y accesorios de líneas puras. Una expresión de estilo que trasciende las temporadas.'],
 ['heroButton','Botón de portada','.hero-actions a',80,'Descubrir la colección'],
 ['heroFeature','Botón pieza insignia','.hero-actions button',80,'Explorar pieza insignia'],
 ['linesTitle','Título de colecciones','#lines-heading',180,'Tres líneas, un mismo trazo'],
 ['linesBody','Descripción de colecciones','#colecciones .head p',800,'Siluetas limpias y tonos neutros en diálogo. Elige una línea para verla en el catálogo.'],
 ['catalogTitle','Título de catálogo','#catalog-heading',180,'Nuestra colección'],
 ['catalogBody','Descripción de catálogo','#catalogo .head p',800,'Precios en pesos chilenos. Consulta medidas, material y cuidados en cada ficha.'],
 ['aboutTitle','Título Nosotros','#ethos-heading',180,'Menos ruido visual, más permanencia.'],
 ['about1Title','Beneficio 1: título','#nosotros dl div:nth-child(1) dt',120,'Proporción'],
 ['about1Body','Beneficio 1: descripción','#nosotros dl div:nth-child(1) dd',800,'Estructuras equilibradas y proporciones verticales pensadas para destacar el perfil de cada pieza.'],
 ['about2Title','Beneficio 2: título','#nosotros dl div:nth-child(2) dt',120,'Neutralidad'],
 ['about2Body','Beneficio 2: descripción','#nosotros dl div:nth-child(2) dd',800,'Tonos marfil, negro carbón y beige cálido que combinan con naturalidad en el vestuario cotidiano.'],
 ['about3Title','Beneficio 3: título','#nosotros dl div:nth-child(3) dt',120,'Cercanía'],
 ['about3Body','Beneficio 3: descripción','#nosotros dl div:nth-child(3) dd',800,'Consulta directa por WhatsApp con información clara de medidas, materiales y cuidado de cada modelo.'],
 ['footerBody','Descripción del pie','.foot>div:first-child p',800,'Carteras y accesorios de diseño atemporal. Una propuesta serena, limpia y enfocada en el valor duradero de cada detalle.'],
 ['contactBody','Texto de contacto','.foot>div:nth-child(3) p',800,'¿Dudas sobre un modelo, tono o medida? Escríbenos.'],
 ['contactButton','Botón de contacto','.foot>div:nth-child(3) a',80,'Consultar por WhatsApp']
];
const sections=[['banner','Banner superior','#notice'],['hero','Portada','.hero'],['lines','Colecciones','#colecciones'],['catalog','Catálogo','#catalogo'],['about','Nosotros','#nosotros']];
const orderKeys=['hero','lines','catalog','about'];
const colors=[['porcelain','Fondo','#f6f3ee'],['stone','Fondo secundario','#e6e0d7'],['ink','Texto','#191310'],['bordeaux','Color principal','#3d1519']];
const fonts={editorial:'"Bodoni Moda",Didot,Georgia,serif',classic:'Georgia,serif',modern:'"Jost",system-ui,sans-serif'};
function defaults(){return {version:1,text:Object.fromEntries(fields.map(([k,,, ,v])=>[k,v])),visible:{banner:false,hero:true,lines:true,catalog:true,about:true},order:[...orderKeys],colors:Object.fromEntries(colors.map(([k,,v])=>[k,v])),font:'editorial',scale:100};}
function normalize(raw){
 const d=defaults(); if(!raw||typeof raw!=='object'||raw.version!==1)return d;
 for(const [k,,,limit] of fields){const v=raw.text?.[k];if(typeof v==='string')d.text[k]=v.slice(0,limit);}
 for(const [k] of sections)if(k!=='catalog'&&typeof raw.visible?.[k]==='boolean')d.visible[k]=raw.visible[k];
 if(Array.isArray(raw.order)&&raw.order.length===orderKeys.length&&new Set(raw.order).size===orderKeys.length&&raw.order.every(k=>orderKeys.includes(k)))d.order=[...raw.order];
 for(const [k] of colors){const v=raw.colors?.[k];if(typeof v==='string'&&/^#[0-9a-f]{6}$/i.test(v))d.colors[k]=v;}
 if(Object.hasOwn(fonts,raw.font))d.font=raw.font;
 if(Number.isInteger(raw.scale)&&raw.scale>=85&&raw.scale<=120)d.scale=raw.scale;
 return d;
}
function parse(body){if(typeof body!=='string'||body.length>30000)throw Error('Configuración visual inválida');const raw=JSON.parse(body);if(raw?.version!==1)throw Error('Versión visual no compatible');return normalize(raw);}
function apply(doc,raw,{hasLines=true,demo=false}={}){
 const s=normalize(raw);
 for(const [k,,sel] of fields){const el=doc.querySelector(sel);if(el)el.textContent=s.text[k];}
 for(const [k,,sel] of sections){const el=doc.querySelector(sel);if(el)el.hidden=!s.visible[k]||(k==='lines'&&!hasLines);}
 const main=doc.querySelector('main');for(const k of s.order){const el=doc.querySelector(sections.find(x=>x[0]===k)[2]);if(el&&main)main.append(el);}
 for(const [k,,sel] of sections){if(k==='lines'||k==='about'){const id=sel;doc.querySelectorAll(`a[href="${id}"]`).forEach(a=>a.hidden=!s.visible[k]||(k==='lines'&&!hasLines));}}
 for(const [k] of colors)doc.documentElement.style.setProperty('--'+k,s.colors[k]);
 doc.documentElement.style.setProperty('--display',fonts[s.font]);
 doc.documentElement.style.fontSize=s.scale+'%';
 if(demo){const n=doc.querySelector('#notice');n.hidden=false;n.textContent='DEMOSTRACIÓN · Catálogo ilustrativo'+(s.visible.banner?' · '+s.text.banner:'');}
 return s;
}
root.TimelessVisual={KEY,fields,sections,colors,fonts,defaults,normalize,parse,apply};
})(globalThis);
