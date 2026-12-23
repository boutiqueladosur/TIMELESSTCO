/* Editor shared by authenticated admin and explicitly non-publishing demo. */
(function visualEditor(root){
'use strict';
const V=root.TimelessVisual;
const html=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
root.mountVisualEditor=async function(page,{load,save,draftKey,notify=()=>{},demo=false,canPublish=false,separateHeroTitle=false}={}){
 let base=await load(), published=V.normalize(base?.value), state=V.normalize(published), busy=false;
 let draft=null;try{draft=JSON.parse(sessionStorage.getItem(draftKey)||'null');}catch{}
 const draftMatches=draft&&draft.revision===(base?.revision??null);
 if(draftMatches)state=V.normalize(draft.value);
 const editableFields=V.fields.filter(([k])=>!separateHeroTitle||k!=='heroTitle');
 const preserveHeroTitle=()=>{if(separateHeroTitle)state.text.heroTitle=published.text.heroTitle;};
 preserveHeroTitle();
 page.innerHTML=`<section class="ve"><div class="ve-top"><div><h2>Editor visual de la tienda</h2><p>Modifica la página real en la vista previa. Nada se publica hasta confirmar.</p></div><span id="ve-state" role="status"></span></div>
 ${demo?'<p class="ve-warning">Modo demostración sin conexión. No permite publicar.</p>':''}
 ${draft&&!draftMatches?'<p class="ve-warning">Hay un borrador de otra revisión. No se recuperó para evitar sobrescribir cambios publicados.</p>':''}
 <div class="ve-grid"><div class="ve-controls">
 <details open><summary>Textos</summary>${separateHeroTitle?'<p>El título principal se modifica en la sección Portada.</p>':''}<div id="ve-text"></div></details>
 <details open><summary>Secciones y orden</summary><div id="ve-sections"></div><div id="ve-order"></div></details>
 <details><summary>Colores y tipografía</summary><div id="ve-style"></div></details>
 <div class="ve-actions"><button type="button" id="ve-draft">Guardar borrador local</button><button type="button" id="ve-reset">Descartar edición</button><button type="button" id="ve-default">Restaurar diseño original</button><button type="button" class="primary" id="ve-publish" ${canPublish?'':'disabled'}>Publicar cambios</button></div>
 </div><div class="ve-preview"><div class="ve-toolbar"><strong>Vista previa de la tienda</strong><div role="group" aria-label="Dispositivo"><button data-size="100%" aria-pressed="true">PC</button><button data-size="768px" aria-pressed="false">Tablet</button><button data-size="390px" aria-pressed="false">Móvil</button></div><button id="ve-compare" aria-pressed="false">Ver publicado</button></div><div class="ve-frame-wrap"><iframe title="Vista previa de TIMELESS TCO" id="ve-frame" sandbox="allow-scripts allow-same-origin" referrerpolicy="no-referrer"></iframe></div></div></div></section>`;
 const q=s=>page.querySelector(s);const frame=q('#ve-frame');let compare=false;
 const bridge=root.TimelessPreviewBridge;const previewEnabled=Boolean(bridge?.isAdmin(location.origin));
 if(!previewEnabled){frame.hidden=true;const notice=document.createElement('p');notice.textContent='Configura el origen independiente de la vista previa para habilitarla.';frame.before(notice);}
 const send=()=>{if(previewEnabled&&frame.isConnected)frame.contentWindow?.postMessage({type:'tco:visual-state',value:compare?published:state},bridge.preview);};
 const status=()=>{q('#ve-state').textContent=JSON.stringify(state)===JSON.stringify(published)?'Sin cambios pendientes':'Cambios sin publicar';};
 const change=()=>{compare=false;q('#ve-compare').setAttribute('aria-pressed','false');send();status();};
 function draw(){
  preserveHeroTitle();
  q('#ve-text').innerHTML=editableFields.map(([k,label,,max])=>`<label>${html(label)}<textarea data-text="${k}" maxlength="${max}" rows="${max>200?3:2}">${html(state.text[k])}</textarea></label>`).join('');
  q('#ve-sections').innerHTML=V.sections.map(([k,label])=>`<label class="ve-check"><input type="checkbox" data-show="${k}" ${state.visible[k]?'checked':''} ${k==='catalog'?'disabled':''}> ${html(label)} ${k==='catalog'?'(esencial)':''}</label>`).join('')+'<p>El encabezado, contacto y pie permanecen disponibles.</p>';
  q('#ve-order').innerHTML=state.order.map((k,i)=>`<div class="ve-order-row" draggable="true" data-order="${k}"><span>${html(V.sections.find(x=>x[0]===k)[1])}</span><button type="button" data-move="${k}" data-step="-1" ${i===0?'disabled':''} aria-label="Subir sección">↑</button><button type="button" data-move="${k}" data-step="1" ${i===state.order.length-1?'disabled':''} aria-label="Bajar sección">↓</button></div>`).join('');
  q('#ve-style').innerHTML=V.colors.map(([k,label])=>`<label>${html(label)}<input type="color" data-color="${k}" value="${state.colors[k]}"></label>`).join('')+`<label>Tipografía<select id="ve-font">${[['editorial','Editorial'],['classic','Clásica'],['modern','Moderna']].map(([k,l])=>`<option value="${k}" ${state.font===k?'selected':''}>${l}</option>`).join('')}</select></label><label>Escala tipográfica <input id="ve-scale" type="range" min="85" max="120" step="1" value="${state.scale}"></label>`;
  change();
 }
 q('.ve-controls').addEventListener('input',e=>{const t=e.target;if(t.dataset.text&&editableFields.some(([k])=>k===t.dataset.text))state.text[t.dataset.text]=t.value;else if(t.dataset.show)state.visible[t.dataset.show]=t.checked;else if(t.dataset.color)state.colors[t.dataset.color]=t.value;else if(t.id==='ve-font')state.font=t.value;else if(t.id==='ve-scale')state.scale=Number(t.value);else return;change();});
 q('#ve-order').addEventListener('click',e=>{const b=e.target.closest('[data-move]');if(!b)return;const i=state.order.indexOf(b.dataset.move),j=i+Number(b.dataset.step);if(j<0||j>=state.order.length)return;[state.order[i],state.order[j]]=[state.order[j],state.order[i]];draw();});
 let dragging=null;
 q('#ve-order').addEventListener('dragstart',e=>{dragging=e.target.closest('[data-order]')?.dataset.order;if(dragging)e.dataTransfer.setData('text/plain',dragging);});
 q('#ve-order').addEventListener('dragover',e=>{if(dragging)e.preventDefault();});
 q('#ve-order').addEventListener('drop',e=>{e.preventDefault();const k=e.target.closest('[data-order]')?.dataset.order;if(!dragging||!k||dragging===k)return;const i=state.order.indexOf(dragging),j=state.order.indexOf(k);state.order.splice(i,1);state.order.splice(j,0,dragging);dragging=null;draw();});
 q('#ve-order').addEventListener('dragend',()=>dragging=null);
 q('.ve-toolbar').addEventListener('click',e=>{const b=e.target.closest('[data-size]');if(!b)return;frame.style.width=b.dataset.size;q('.ve-toolbar').querySelectorAll('[data-size]').forEach(x=>x.setAttribute('aria-pressed',String(x===b)));});
 q('#ve-compare').onclick=()=>{compare=!compare;q('#ve-compare').setAttribute('aria-pressed',String(compare));send();};
 frame.addEventListener('load',send);
 const selectField=e=>{
  if(!frame.isConnected){window.removeEventListener('message',selectField);return;}
  if(!bridge?.fromPreview(e,frame.contentWindow,location.origin))return;
  if(e.data?.type==='tco:visual-ready'){send();return;}
  if(e.data?.type!=='tco:visual-select'||!editableFields.some(x=>x[0]===e.data.field))return;
  const field=q('[data-text='+e.data.field+']');
  if(field){field.closest('details').open=true;field.focus();field.scrollIntoView({block:'nearest'});}
 };
 window.addEventListener('message',selectField);
 if(previewEnabled)frame.src=bridge.preview+'/index.html?visual-preview=1';
 q('#ve-draft').onclick=()=>{try{sessionStorage.setItem(draftKey,JSON.stringify({revision:base?.revision??null,value:state}));notify('Borrador guardado en esta sesión del navegador');}catch{notify('No se pudo guardar el borrador local',true);}};
 q('#ve-reset').onclick=()=>{if(busy||!confirm('¿Descartar las modificaciones locales?'))return;state=V.normalize(published);try{sessionStorage.removeItem(draftKey);}catch{}draw();};
 q('#ve-default').onclick=()=>{if(!busy&&confirm('¿Restaurar el diseño original en la vista previa?')){state=V.defaults();draw();}};
 q('#ve-publish').onclick=async()=>{
  if(!canPublish||busy||!confirm('¿Publicar estos cambios en la tienda pública?'))return;
  busy=true;const controls=[...q('.ve-controls').querySelectorAll('input,textarea,select,button')];const disabled=controls.map(x=>x.disabled);controls.forEach(x=>x.disabled=true);
  try{preserveHeroTitle();const snapshot=V.normalize(state);base=await save(snapshot,base);published=V.normalize(base.value);state=V.normalize(published);try{sessionStorage.removeItem(draftKey);}catch{}notify('Cambios publicados');}
  catch(e){notify(e.message||String(e),true);}
  finally{busy=false;controls.forEach((x,i)=>x.disabled=disabled[i]);if(page.isConnected&&q('#ve-frame')===frame)draw();}
 };
 draw();
};
})(globalThis);
