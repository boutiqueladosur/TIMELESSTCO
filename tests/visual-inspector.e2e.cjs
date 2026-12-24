// Run with Node, Playwright and Chromium installed. No Supabase credentials required.
const {chromium} = require('playwright');
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const root = path.resolve(__dirname,'..');
const mime = {'.html':'text/html','.js':'text/javascript','.css':'text/css','.json':'application/json'};
const fixture = `<!doctype html><meta charset="utf-8"><div id="page"></div>
<script src="/site-visual.js"></script><script src="/preview-settings.js"></script>
<script src="/preview-bridge.js"></script><script src="/visual-editor.js"></script>
<script>mountVisualEditor(document.querySelector('#page'),{load:async()=>({value:TimelessVisual.defaults(),revision:'1'}),save:async v=>({value:v,revision:'2'}),draftKey:'test',separateHeroTitle:true,canPublish:true,openCover:async()=>{document.body.dataset.coverOpened='yes';}});</script>`;
function serve(req,res){
 const pathname = new URL(req.url,'http://localhost').pathname;
 if(pathname==='/fixture'){res.setHeader('Content-Type','text/html');return res.end(fixture);}
 if(pathname==='/preview-settings.js'){
  res.setHeader('Content-Type','text/javascript');
  return res.end('globalThis.TIMELESS_PREVIEW_SETTINGS = '+JSON.stringify({
   adminOrigin:'http://127.0.0.1:18761',previewOrigin:'http://127.0.0.1:18762'})+';');
 }
 const file=path.resolve(root,'.'+pathname);
 if(!file.startsWith(root+path.sep)){res.writeHead(403);return res.end();}
 fs.readFile(file,(err,data)=>{if(err){res.writeHead(404);return res.end();}res.setHeader('Content-Type',mime[path.extname(file)]||'application/octet-stream');res.end(data);});
}
(async()=>{
 const servers=[18761,18762].map(port=>http.createServer(serve).listen(port,'127.0.0.1'));
 let browser;
 try{
  await Promise.all(servers.map(s=>new Promise((resolve,reject)=>{s.once('listening',resolve);s.once('error',reject);})));
  browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH||undefined,args:['--no-sandbox']});
  const page=await browser.newPage({viewport:{width:1400,height:950}});
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',route=>route.request().url().startsWith('http://127.0.0.1:1876')?route.continue():route.abort());
  await page.goto('http://127.0.0.1:18761/fixture');
  const frame=page.frameLocator('#ve-frame');
  await frame.locator('#hero-heading').waitFor();
  // Keyboard activation avoids the sticky navigation covering the h1's pointer target.
  await frame.locator('#hero-heading').focus();
  await frame.locator('#hero-heading').press('Enter');
  await page.getByText('Título de portada seleccionado.',{exact:false}).waitFor();
  await page.locator('[data-open-cover]').click();
  assert.equal(await page.locator('body').getAttribute('data-cover-opened'),'yes');
  await page.locator('#ve-search').fill('banner superior');
  await page.locator('#ve-results button').click();
  await page.locator('#ve-hint').getByText('Este texto no está visible',{exact:false}).waitFor();
  await page.locator('#ve-search').fill('descripcion de portada');
  await page.locator('#ve-results button').click();
  await frame.locator('.hero-copy p').waitFor();
  await page.locator('[data-text="heroBody"]').fill('Texto de prueba');
  await frame.getByText('Texto de prueba',{exact:true}).waitFor();
  await page.locator('#ve-compare').click();
  await frame.getByText('Texto de prueba',{exact:true}).waitFor({state:'hidden'});
  await page.locator('#ve-compare').click();
  await frame.getByText('Texto de prueba',{exact:true}).waitFor();
  await page.locator('#ve-inspect').click();
  assert.equal(await page.locator('#ve-inspect').getAttribute('aria-pressed'),'false');
  assert.deepEqual(errors,[]);
  console.log('OK: selección, búsqueda, edición, comparación y modo de identificación');
 }finally{if(browser)await browser.close();servers.forEach(s=>s.close());}
})().catch(e=>{console.error(e);process.exitCode=1;});
