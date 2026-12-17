// Owner Item sales screen check (PR 97). Synthetic data only: node scripts/mock-staff-server.mjs 8781 &, then node docs/item-sales/item-sales-mobile.mjs
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright');
const BASE='http://127.0.0.1:8781', KEY='d'.repeat(48), OW='e'.repeat(48), OUT=process.argv[2]||'/tmp/item-sales-shots';
const res=[]; const ok=(n,p,i='')=>{res.push(!!p);console.log((p?'PASS ':'FAIL ')+n+(i?' · '+i:''));};
const FIG=(u,n,d,from='2026-12-11')=>({from,to:'2026-12-17',units:u,orders:u,gross_cents:n+d,discount_cents:d,net_cents:n,gst_cents:Math.round(n/11)});
const SALES={ok:true,stock_item_id:7,name:'Test rolled oats 500g',linked:true,money:true,today:'2026-12-17',data_to:'2026-12-17T07:30:00Z',variations:2,refunds_included:false,
 last_7:FIG(12,8400,300),last_28:FIG(41,28700,900,'2026-11-20'),weeks:[3,5,8,6,9,11,10,4].map((u,i)=>FIG(u,u*700,0,new Date(Date.UTC(2026,9,26+7*i)).toISOString().slice(0,10))),
 by_size:[{size:'500g',...FIG(30,21000,900)},{size:'1kg',...FIG(11,7700,0)}]};
const b=await chromium.launch();
async function pg(w,h,{owner=true,sales=SALES}={}){
  const c=await b.newContext({viewport:{width:w,height:h},deviceScaleFactor:1,isMobile:w<600,hasTouch:w<900});
  const p=await c.newPage(); p.calls=[];
  p.on('request',r=>{ if(/item-sales|order-items\/search/.test(r.url())) p.calls.push(r.url()); });
  await p.route('**/delivery-app/order-items/search*',r=>r.fulfill({json:[{stock_item_id:7,name:'Test rolled oats 500g',department:'Grocer'},{stock_item_id:8,name:'Test oat milk',department:'Grocer'}]}));
  await p.route('**/delivery-app/owner/item-sales/*',r=>r.fulfill(typeof sales==='function'?sales(r):{json:sales}));
  if(owner) await p.route(/delivery-app\/(notes|deliveries|calendar|recent|today)(\?|$)/,async r=>{ const resp=await r.fetch(); let j; try{ j=await resp.json(); }catch{ return r.fulfill({response:resp}); } if(j&&typeof j==='object'&&'owner' in j) j.owner=true; r.fulfill({response:resp,json:j}); });
  await p.goto(`${BASE}/#key=${KEY}${owner?'&owner='+OW:''}`); await p.waitForTimeout(400);
  await p.goto(`${BASE}/index.html`); await p.waitForTimeout(1200);
  return p;
}
const ovf=p=>p.evaluate(()=>[...document.querySelectorAll('#app *')].filter(e=>e.offsetParent&&e.getBoundingClientRect().right>innerWidth+1).map(e=>e.tagName+'.'+e.className).slice(0,5));
for (const [w,h] of [[320,640],[375,740],[820,1180]]) {
  const p=await pg(w,h);
  const josh=p.locator('#tab-josh'); ok(`${w}: Josh tab visible on owner device`, await josh.isVisible());
  await josh.click(); await p.waitForTimeout(800);
  const btn=p.locator('button',{hasText:'Item sales'}); ok(`${w}: Item sales button under More`, await btn.isVisible());
  await btn.click(); await p.fill('#is-q','oats'); await p.waitForTimeout(700);
  ok(`${w}: search lists products`, await p.locator('#is-res button').count()===2);
  await p.locator('#is-res button').first().click(); await p.waitForTimeout(600);
  const t=await p.locator('#app').innerText();
  ok(`${w}: figures shown`, /7 days\s+12\s+\$84\.00\s+\$3\.00/.test(t) && /28 days\s+41\s+\$287\.00/.test(t) && /GST/.test(t) && /before refunds/.test(t), t.slice(0,200).replace(/\n/g,' | '));
  ok(`${w}: 8 week bars + 2 sizes`, (t.match(/so far/g)||[]).length===1 && /500g/.test(t) && /1kg/.test(t));
  const o=await ovf(p); ok(`${w}: nothing wider than the screen`, o.length===0, o.join(','));
  await p.screenshot({path:`${OUT}/${w}-item-sales.png`,fullPage:true});
  await p.locator('button',{hasText:'Search again'}).click(); await p.waitForTimeout(700);
  ok(`${w}: Search again keeps the search`, await p.inputValue('#is-q')==='oats' && await p.locator('#is-res button').count()===2);
  await p.context().close();
}
{ const p=await pg(375,740,{owner:false});
  ok('staff device: no Josh tab / no Item sales, no sales calls', !(await p.locator('#tab-josh').isVisible()) && !(await p.locator('button',{hasText:'Item sales'}).count()));
  await p.evaluate(()=>{ try{ itemSalesShow(7,'x'); }catch(e){} }); await p.waitForTimeout(500);
  ok('staff device: calling the screen directly does nothing', p.calls.filter(u=>/item-sales/.test(u)).length===0);
  await p.context().close(); }
{ const p=await pg(375,740,{sales:{ok:true,stock_item_id:9,name:'Loose thing',linked:false,money:true}});
  await p.locator('#tab-josh').click(); await p.waitForTimeout(600); await p.locator('button',{hasText:'Item sales'}).click(); await p.fill('#is-q','oats'); await p.waitForTimeout(700); await p.locator('#is-res button').first().click(); await p.waitForTimeout(500);
  ok('unlinked: says not linked, not zero', /Not linked to Square/.test(await p.locator('#app').innerText()));
  await p.context().close(); }
{ const p=await pg(375,740,{sales:()=>({status:503,json:{error:"Item sales aren't set up yet."}})});
  await p.locator('#tab-josh').click(); await p.waitForTimeout(600); await p.locator('button',{hasText:'Item sales'}).click(); await p.fill('#is-q','oats'); await p.waitForTimeout(700); await p.locator('#is-res button').first().click(); await p.waitForTimeout(500);
  const t=await p.locator('#app').innerText(); ok('server not ready: message + Try again', /set up yet/.test(t) && /Try again/.test(t));
  await p.context().close(); }
{ const p=await pg(375,740,{sales:{...SALES,name:'<img src=x onerror=alert(1)>',by_size:[{size:'<b>x</b>',units:1}]}});
  let dlg=0; p.on('dialog',d=>{dlg++;d.dismiss();});
  await p.locator('#tab-josh').click(); await p.waitForTimeout(600); await p.locator('button',{hasText:'Item sales'}).click(); await p.fill('#is-q','oa"ts\''); await p.waitForTimeout(700); await p.locator('#is-res button').first().click(); await p.waitForTimeout(500);
  ok('names are escaped (no injected HTML), quotes in the search are safe', dlg===0 && (await p.locator('#app img').count())===0 && /<img/.test(await p.locator('#app').innerText()));
  await p.locator('button',{hasText:'Search again'}).click(); await p.waitForTimeout(500);
  ok('search with quotes restored', await p.inputValue('#is-q')==='oa"ts\'');
  await p.context().close(); }
await b.close(); console.log(`${res.filter(Boolean).length}/${res.length} passed`);
