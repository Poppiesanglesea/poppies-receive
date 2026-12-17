// Josh tab "Needs your attention" + Today/Deliveries layout check (v51). Synthetic data only:
//   node scripts/mock-staff-server.mjs 8781 &, then node docs/attention/attention-mobile.mjs [outdir]
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright');
const BASE='http://127.0.0.1:8781', KEY='d'.repeat(48), OW='e'.repeat(48), OUT=process.argv[2]||'/tmp/attention-shots';
const res=[]; const ok=(n,p,i='')=>{res.push(!!p);console.log((p?'PASS ':'FAIL ')+n+(i?' · '+i:''));};
const OK={state:'ok',count:0,items:[]};
const ATT={ok:true,as_of:'2026-12-17T08:40:00Z',
 claims:{state:'attention',count:1,items:[{supplier:'Test Supplier Co',what:'Short 2 boxes of test apples',kind:'short',age_days:3}]},
 pricing:{state:'attention',count:2,items:[{supplier:'Test Jam Co',what:'Test strawberry jam 250g',kind:'hold',age_days:1}],engine_pending_over_3_days:12},
 overdue:{state:'attention',count:6,items:[{supplier:'Test Veg Co',what:'Test celery whole with a very long product name that should wrap',kind:'tag',age_days:10,id:5,source_id:'s1'}]},
 automations:{state:'unavailable',count:null,items:[]},
 unusual:{state:'attention',count:1,items:[{what:'Square sales yesterday',detail:'200 dollars vs about 1000 on the same weekday'}],sales_checked:true}};
const b=await chromium.launch();
async function pg(w,h,{owner=true,att=ATT}={}){
  const c=await b.newContext({viewport:{width:w,height:h},deviceScaleFactor:1,isMobile:w<600,hasTouch:w<900});
  const p=await c.newPage(); p.att=0;
  await p.route('**/delivery-app/owner/attention',r=>{p.att++; return r.fulfill(typeof att==='number'?{status:att,json:{error:'x'}}:{json:att});});
  if(owner) await p.route(/delivery-app\/(notes|deliveries|calendar|recent|today)(\?|$)/,async r=>{ const resp=await r.fetch(); let j; try{ j=await resp.json(); }catch{ return r.fulfill({response:resp}); } if(j&&typeof j==='object'&&'owner' in j) j.owner=true; r.fulfill({response:resp,json:j}); });
  await p.goto(`${BASE}/#key=${KEY}${owner?'&owner='+OW:''}`); await p.waitForTimeout(400);
  await p.goto(`${BASE}/index.html`); await p.waitForTimeout(1200);
  return p;
}
// The Coming up strip (.cstrip) scrolls sideways on purpose; everything else must fit and the page must not scroll sideways.
const ovf=p=>p.evaluate(()=>[...document.querySelectorAll('#app *')].filter(e=>e.offsetParent&&!e.closest('.cstrip')&&e.getBoundingClientRect().right>innerWidth+1).map(e=>e.tagName+'.'+e.className).slice(0,5).concat(document.scrollingElement.scrollWidth>innerWidth+1?['page scrolls sideways']:[]));
for (const [w,h] of [[320,640],[375,740],[820,1180]]) {
  const p=await pg(w,h);
  const today=await p.locator('#app').innerText();
  ok(`${w}: Today has no attention panel`, !/Needs your attention/.test(today) && p.att===0);
  ok(`${w}: Today fits`, (await ovf(p)).length===0, (await ovf(p)).join(','));
  await p.screenshot({path:`${OUT}/${w}-today.png`,fullPage:true});
  await p.locator('#tab-deliveries').click(); await p.waitForTimeout(900);
  ok(`${w}: Deliveries fits`, (await ovf(p)).length===0, (await ovf(p)).join(','));
  await p.screenshot({path:`${OUT}/${w}-deliveries.png`,fullPage:true});
  await p.locator('#tab-josh').click(); await p.waitForTimeout(1200);
  const t=await p.locator('#owner-attention').innerText();
  ok(`${w}: panel at top of Josh tab`, /Needs your attention/.test(t) && /Supplier claims open · 1/.test(t) && /Price decisions · 2 · 12 in pricing engine/.test(t) && /Staff jobs open 4\+ days · 6/.test(t), t.slice(0,160).replace(/\n/g,' | '));
  ok(`${w}: unchecked area is not all clear`, /Couldn’t check: automations needing a look/.test(t) && !/All clear/.test(t));
  await p.locator('#owner-attention details[data-att="overdue"] summary').click();
  await p.locator('#owner-attention details[data-att="claims"] summary').click();
  ok(`${w}: panel fits open`, (await ovf(p)).length===0, (await ovf(p)).join(','));
  await p.screenshot({path:`${OUT}/${w}-josh-attention.png`,fullPage:true});
  await p.locator('#owner-attention details[data-att="claims"] button',{hasText:'Open'}).click(); await p.waitForTimeout(800);
  ok(`${w}: claims Open goes to Supplier claims`, /Supplier claims/i.test(await p.locator('#app').innerText()));
  await p.context().close();
}
{ const p=await pg(375,740,{att:{...ATT,claims:OK,pricing:{...OK,engine_pending_over_3_days:0},overdue:OK,automations:OK,unusual:{...OK,sales_checked:true}}});
  await p.locator('#tab-josh').click(); await p.waitForTimeout(1200);
  ok('all clear when every area checked', /All clear: nothing needs you right now/.test(await p.locator('#owner-attention').innerText()));
  await p.context().close(); }
{ const p=await pg(375,740,{att:503});
  await p.locator('#tab-josh').click(); await p.waitForTimeout(1200);
  ok('server down: not an all clear', /This is not an all clear/.test(await p.locator('#owner-attention').innerText()));
  await p.context().close(); }
{ const p=await pg(375,740,{owner:false});
  ok('staff device: no Josh tab, no attention call', !(await p.locator('#tab-josh').isVisible()) && p.att===0);
  await p.context().close(); }
console.log(`${res.filter(Boolean).length}/${res.length} passed`); await b.close(); process.exit(res.every(Boolean)?0:1);
