// Claude review harness for PR 75 against the v42 server (#76), 15 Dec 2026. Synthetic data only, every request answered in-page; logs behaviour, not pass/fail.
//   node docs/guided-shifts/harness/review-harness-v42.mjs <checkout-dir> <screenshot-dir>
import { createRequire } from 'module'; import fs from 'fs';
const require = createRequire(import.meta.url); const { chromium } = require('playwright');
const ROOT = process.argv[2], OUT = process.argv[3]; fs.mkdirSync(OUT,{recursive:true});
const mel = n => { const d=new Date(Date.now()+11*3600e3+n*864e5); return d.toISOString().slice(0,10); };
const ago = h => new Date(Date.now()-h*3600e3).toISOString();
const log = (...a) => console.log(...a);
function world(owner) {
  const W = { writes: [], noteId: 10, owner };
  const tag=(id,name,old,nw,h=2)=>({id,kind:"tag",status:"open",price_mode:"apply_on_confirm",info:{name,old,new:nw,per:"each"},created_at:ago(h)});
  const count=(id,desc,h=2)=>({id,kind:"count",status:"open",info:{description:desc,unit:"Box",qty:2,unit_price:30},candidates:[{stock_item_id:2,name:desc.split(' ')[0]+" (Organic)",count_unit:"each"}],created_at:ago(h)});
  const hold=(id,name)=>({id,kind:"hold",status:"open",info:{name,old:5,new:5.6,origin:"packaged",issue:"price",cogs_now:62,cogs_new:55,cost_pct:12},created_at:ago(30)});
  W.cards=[
    {source_id:"bio",supplier:"Biodynamic",invoice_number:"1037239",invoice_date:mel(0),tasks:[tag(11,"Zucchini (Organic)",8.9,9.5),tag(12,"Kale Tuscan",4.5,4.95),count(13,"Carrots 10KG")]},
    {source_id:"for",supplier:"Forage",invoice_number:"88684",invoice_date:mel(-4),tasks:[tag(21,"Alter Eco Sea Salt 80g",6.5,6.95,96),hold(22,"Pana Chocolate 45g")]},
    {source_id:"old",supplier:"Harvey's",invoice_number:"H-5512",invoice_date:mel(-18),tasks:[count(31,"Sundry Fruit Sundry",430)]}];
  W.notes={open:[
    {id:1,department:"Grocer",kind:"use_soon",item:"Barambah yoghurt 500g",use_by:mel(1),created_by:"Sam",created_at:ago(20)},
    {id:2,department:"Grocer",kind:"use_soon",item:"Pepe Saya butter",use_by:mel(2),created_by:"Sam",created_at:ago(20)},
    {id:3,kind:"heads_up",body:"Courier collecting the Forage return Monday",created_by:"Alex",created_at:ago(5)}],
    staff:["Sam","Alex","Kim"],done_today:[],owner};
  W.inbox={items:[{day:mel(-8),kind:"held",title:"Sally Stanley",detail:"Cafe · Missing quantity on invoice",priority:2,request_id:null},{day:mel(-3),kind:"gap",title:"Alfresco",detail:"Check bill S16599 against Deliveries",priority:3,request_id:null}]};
  W.recent={recent:Array.from({length:65},(_,i)=>({id:"inv"+i,kind:"invoice",date:mel(-Math.floor(i/5)),supplier:["Riverina","Biodynamic","Forage","Harvey's"][i%4],invoice_number:"N"+i}))};
  return W;
}
function handler(W){ return async route => {
  const req=route.request(), u=new URL(req.url());
  if(u.host==='app.test'){ const f=u.pathname==='/'?'index.html':u.pathname.slice(1); return fs.existsSync(ROOT+'/'+f)?route.fulfill({path:ROOT+'/'+f}):route.fulfill({status:404,body:''}); }
  if(!u.pathname.includes('/functions/v1/')) return route.fulfill({status:200,body:''});
  if(W.offline) return route.abort('internetdisconnected');
  const path=u.pathname.replace(/.*\/functions\/v1\/[^/]+/,''); const m=req.method();
  const body=()=>{try{return JSON.parse(req.postData()||'{}')}catch{return{}}};
  const ok=j=>route.fulfill({json:j}); const task=id=>W.cards.flatMap(c=>c.tasks).find(t=>t.id===id);
  if(m==='POST'){ W.writes.push(path+' '+(req.postData()||'').slice(0,120));
    let r;
    if(path==='/notes'){ const b=body(); const n={id:++W.noteId,kind:b.kind,department:b.department||null,body:b.body||"",created_by:b.by,created_at:new Date().toISOString(),use_by:b.use_by||null,item:b.item_text||null}; W.notes.open.push(n); return ok({ok:true,note:n}); }
    const isQ=n=>n.kind==='unfinished'&&/^Ask Josh: /.test(n.body||'');
    if((r=path.match(/^\/notes\/(\d+)\/check$/))){ const n=W.notes.open.find(n=>n.id==r[1]); const b=body(); if(!n||n.kind!=='use_soon') return route.fulfill({status:409,json:{ok:false,code:'closed',error:'closed'}}); W.checks=(W.checks||0)+1;
      if(n.checked_today) return ok({ok:true,already_checked:true,note:n}); n.checked_today={by:b.by,at:new Date().toISOString(),text:b.body||null}; return ok({ok:true,note:n}); }
    if((r=path.match(/^\/notes\/(\d+)\/(done|remove)$/))){ const n=W.notes.open.find(n=>n.id==r[1]); if(n&&isQ(n)&&!W.owner){ W.refused=(W.refused||0)+1; return route.fulfill({status:403,json:{ok:false,code:'owner_only',error:'Only Josh can close a question. Leave it open for him.'}}); } }
    if((r=path.match(/^\/notes\/(\d+)\/done$/))){ const i=W.notes.open.findIndex(n=>n.id==r[1]); const b=body(); if(i<0) return ok({ok:true,already_done:true,note:{}}); const n=W.notes.open.splice(i,1)[0]; n.done_by=b.by;n.done_at=new Date().toISOString(); W.notes.done_today.push(n); return ok({ok:true,note:n}); }
    if((r=path.match(/^\/tasks\/(\d+)\/(tick|count)$/))){ const t=task(+r[1]); if(W.failNext){W.failNext=false;return route.abort('connectionreset');} if(t){t.status='done';t.done_by=body().by||'Sam';t.done_at=new Date().toISOString();t.apply_state='applied';t.answer=body();} W.done=(W.done||0)+1; return ok({ok:true}); }
    return ok({ok:true});
  }
  const ageOf=t=>Math.floor((Date.now()-Date.parse(t.created_at))/864e5);
  const cardsOut=()=>W.cards.map(c=>{const tasks=c.tasks.filter(t=>W.owner||!['hold','noprice'].includes(t.kind)).map(t=>(['tag','count'].includes(t.kind)&&t.status==='open')?{...t,age_days:ageOf(t)}:t); return {...c,tasks,open:tasks.filter(t=>t.status==='open').length};});
  const parts={"/notes":W.notes,"/deliveries":{owner:W.owner,staff:W.notes.staff,cards:cardsOut()},"/retail-lines":{cards:[]},"/shift":{labels_ready:[{id:1,name:"Pepe Saya butter",qty:4,variation_id:"V1"}],labels_printed:[],counts_done:[],tags_done_today:W.done||0}};
  if(path==='/today'){ const p={}; for(const k in parts) p[k]={status:200,body:parts[k]}; p[`/calendar?from=${u.searchParams.get('from')}&to=${u.searchParams.get('to')}`]={status:200,body:{notes:[],use_by:[]}}; return ok({ok:true,parts:p}); }
  if(parts[path]) return ok(parts[path]);
  if(path.startsWith('/calendar')) return ok({notes:[],use_by:[]});
  if(path==='/owner/grocer-inbox') return ok(W.inbox);
  if(path==='/owner/aged-jobs'){ W.agedCalls=(W.agedCalls||0)+1; const jobs=W.cards.flatMap(c=>c.tasks.filter(t=>['tag','count'].includes(t.kind)&&t.status==='open'&&ageOf(t)>=4).map(t=>({id:t.id,kind:t.kind,supplier:c.supplier,invoice_number:c.invoice_number,invoice_date:c.invoice_date,source_id:c.source_id,name:t.info.name||t.info.description,age_days:ageOf(t)}))).sort((a,b)=>b.age_days-a.age_days); return ok({days:4,total:jobs.length,jobs}); }
  if(path.startsWith('/product-history/')){ W.histCalls=(W.histCalls||0)+1; const id=+path.split('/').pop(); return ok({stock_item_id:id,owner:W.owner,open_jobs:1,deliveries:[{supplier:"Biodynamic",invoice_date:mel(-10),invoice_number:"N52",qty:2,unit:"Box",...(W.owner?{unit_price_ex_gst:30}:{})},{supplier:"Biodynamic",invoice_date:mel(-40),invoice_number:"N12",qty:1,unit:"Box",...(W.owner?{unit_price_ex_gst:29}:{})}],shelf_changes:[{at:ago(240),old:4.5,new:4.95,per:"per kg",status:"done"}]}); }
  if(path==='/order-items/search') return ok([{stock_item_id:2,name:"Carrots (Organic)",department:"Grocer",supplier:"Biodynamic"}]);
  if(path==='/recent-deliveries'){ W.histCalls=(W.histCalls||0)+1; return ok(W.recent); }
  if(path.startsWith('/recent-deliveries/')){ W.histCalls=(W.histCalls||0)+1; const id=path.split('/').pop(); const hit=id==='inv52'; return ok({source_id:id,owner:W.owner,supplier:"Biodynamic",invoice_date:mel(-10),invoice_number:"N52",lines:hit?[{status:"booked",stock_item_id:2,qty:2,unit:"Box",...(W.owner?{unit_price_ex_gst:30}:{})}]:[]}); }
  if(path.startsWith('/owner/')||path==='/claims'||path.startsWith('/garden')) { await new Promise(r=>setTimeout(r, 100+Math.random()*900)); return ok({ok:true,items:[],rows:[],claims:[],lines:[],requests:[],count:Math.floor(Math.random()*3)}); }
  return ok({});
};}
async function newPage(ctx,W,w,h,owner){ const p=await ctx.newPage(); p.setViewportSize({width:w,height:h}); p.errs=[]; p.on('pageerror',e=>p.errs.push(String(e))); await p.route('**/*',handler(W)); return p; }
const b=await chromium.launch();
const shot=(p,n,full=false)=>p.screenshot({path:`${OUT}/${n}.png`,fullPage:full});
const txt=(p,s)=>p.locator(s).first().innerText().catch(()=>'(none)');
const staffInit=()=>{localStorage.setItem('pd_key','k'.repeat(48));};
// ---- A/B staff iPad
{ const W=world(false); const ctx=await b.newContext({timezoneId:"Australia/Melbourne",hasTouch:true,deviceScaleFactor:1}); await ctx.addInitScript(staffInit);
  const p=await newPage(ctx,W,820,1180); await p.goto('https://app.test/'); await p.waitForTimeout(1200);
  log('A header:',(await txt(p,'header h1')).replace(/\n/g,' / '));
  log('A bar:',(await txt(p,'#dlv-bar')).replace(/\n/g,' / '),'| summary:',(await txt(p,'#work-summary')).replace(/\n/g,' / '));
  await shot(p,'A-ipad-today');
  log('A holds anywhere on Today?', await p.locator('text=/Pana|Josh is deciding|Leave these tags/').count());
  await p.evaluate(()=>{document.querySelectorAll('details').forEach(d=>d.open=true)}); await p.locator('details.work-fold').getByText('Forage').first().click(); await p.waitForTimeout(400);
  log('B Forage screen: carried badges',await p.locator('#app .pill',{hasText:'Carried over'}).count(),'| holds shown?',await p.locator('text=/Pana|Leave these tags/').count());
  await shot(p,'B-ipad-forage',true);
  await p.locator('#tab-today').click(); await p.waitForTimeout(500); await p.evaluate(()=>{document.querySelectorAll('details').forEach(d=>d.open=true)});
  await p.locator('details.work-fold').getByText('Biodynamic').first().click(); await p.waitForTimeout(400);
  log('B guide initial:',(await txt(p,'.guide-next')).replace(/\n/g,' / '));
  await p.locator('#job-11 button').first().click(); await p.waitForTimeout(300); const nm=p.getByRole('button',{name:'Sam',exact:true}); if(await nm.count()) { await nm.first().click(); } await p.waitForTimeout(700);
  log('B after tick, guide:',(await txt(p,'.guide-next')).replace(/\n/g,' / '));
  // C relaunch keeps count draft
  await p.locator('input[name=c13]').first().check(); await p.waitForTimeout(100); const n13=p.locator('#n13'); if(await n13.count()) await n13.fill('11'); await p.waitForTimeout(200);
  const p2=await newPage(ctx,W,820,1180); await p.close(); await p2.goto('https://app.test/'); await p2.waitForTimeout(1200);
  log('C relaunch: resume?',await p2.locator('text=/Resume ·/').count());
  const rb=p2.locator('text=/Resume ·/'); if(await rb.count()){ await rb.first().click(); await p2.waitForTimeout(500); }
  log('C count kept?',await p2.locator('input[name=c13]:checked').count(),'number:',await p2.locator('#n13').inputValue().catch(()=>'-'));
  // E Ask Josh: staff can't close or remove
  await p2.locator('#tab-today').click(); await p2.waitForTimeout(500);
  await p2.getByRole('button',{name:'Ask Josh',exact:true}).click(); await p2.waitForTimeout(200);
  await p2.fill('#nf-body','Is the Alter Eco Blackout the same as Classic?');
  await p2.getByRole('button',{name:'Sam',exact:true}).first().click(); await p2.waitForTimeout(800);
  const q=W.notes.open.find(n=>/^Ask Josh/.test(n.body)); log('E stored as:',q&&q.kind,'|',q&&q.body);
  const qc=p2.locator(`#note${q.id}`); log('E staff card text:',(await qc.innerText().catch(()=>'')).replace(/\n/g,' / ').slice(0,160),'| buttons:',await qc.locator('button').allInnerTexts());
  log('E summary (unfinished count excludes questions?):',(await txt(p2,'#work-summary')).replace(/\n/g,' / '));
  await shot(p2,'E-ipad-today-question',true);
  // F markdown check from two iPads
  const pA=p2, pB=await newPage(ctx,W,820,1180); await pB.goto('https://app.test/'); await pB.waitForTimeout(1000);
  for(const pp of [pA,pB]){ await pp.locator('#tab-today').click().catch(()=>{}); await pp.waitForTimeout(400); }
  for(const pp of [pA,pB]){ const bt=pp.locator('#note1').getByRole('button',{name:'Record markdown check'}); log('F button on device?',await bt.count()); if(await bt.count()){ await bt.click(); await pp.waitForTimeout(200); await pp.fill('#nf-body','2 left, moved to front'); } }
  await shot(pA,'F-ipad-check-form');
  for(const [pp,who] of [[pA,'Sam'],[pB,'Alex']]){ const bt=pp.getByRole('button',{name:who,exact:true}); if(await bt.count()){ await bt.first().click(); await pp.waitForTimeout(700);} log('F',who,'sees:',(await txt(pp,'#notes .note.ok')).slice(0,100)); }
  log('F check calls:',W.checks,'| notes added:',W.notes.open.filter(n=>n.id>10&&n.kind==='heads_up').length,'| note1 checked_today:',JSON.stringify(W.notes.open.find(n=>n.id===1).checked_today));
  await pA.waitForTimeout(300); await shot(pA,'F-ipad-today-after-check',true);
  log('F note1 card:',(await pA.locator('#note1').innerText().catch(()=>'')).replace(/\n/g,' / ').slice(0,200));
  log('errors staff:',pA.errs,pB.errs); await ctx.close(); }
// ---- I staff iPhone 390 and 320: tag table fits
for(const w of [390,320]){ const W=world(false); const ctx=await b.newContext({timezoneId:"Australia/Melbourne",hasTouch:true,isMobile:true,deviceScaleFactor:1}); await ctx.addInitScript(staffInit);
  const p=await newPage(ctx,W,w,844); await p.goto('https://app.test/'); await p.waitForTimeout(1200);
  await shot(p,`I-${w}-today`);
  await p.evaluate(()=>{document.querySelectorAll('details').forEach(d=>d.open=true)}); await p.locator('details.work-fold').getByText('Biodynamic').first().click(); await p.waitForTimeout(400);
  const sw=await p.evaluate(()=>document.documentElement.scrollWidth);
  const clipped=await p.evaluate(()=>[...document.querySelectorAll('#app button')].filter(b=>{const r=b.getBoundingClientRect();return b.offsetParent&&(r.right>innerWidth+1||r.left<-1)}).map(b=>b.innerText.slice(0,30)));
  log(`I ${w}px delivery: scrollWidth`,sw,'| buttons off screen:',clipped);
  await shot(p,`I-${w}-delivery`,true); log(`errors ${w}:`,p.errs); await ctx.close(); }
// ---- G owner iPhone
{ const W=world(true); const ctx=await b.newContext({timezoneId:"Australia/Melbourne",hasTouch:true,isMobile:true,deviceScaleFactor:1}); await ctx.addInitScript(()=>{localStorage.setItem('pd_key','k'.repeat(48));localStorage.setItem('pd_owner','o'.repeat(48))});
  W.notes.open.push({id:9,kind:"unfinished",department:"Grocer",body:"Ask Josh: Pana Chocolate — shelf says $5.95, register $6.50?",created_by:"Sam",created_at:ago(3)});
  const p=await newPage(ctx,W,390,844); await p.goto('https://app.test/'); await p.waitForTimeout(1200); await shot(p,'G-iphone-today');
  await p.locator('#tab-josh').click();
  const orders=[]; for(let i=0;i<8;i++){ orders.push(await p.evaluate(()=>[...document.querySelectorAll('#own button')].filter(b=>b.offsetParent).map(b=>b.id).join(','))); await p.waitForTimeout(250); }
  log('G Josh button order over 2 s:',[...new Set(orders)]);
  await p.waitForTimeout(600);
  log('G aged:',(await txt(p,'#owner-aged')).replace(/\n/g,' / '),'| calls',W.agedCalls);
  log('G handover:',(await txt(p,'#owner-handover')).replace(/\n/g,' / ').slice(0,200));
  await p.evaluate(()=>{document.querySelectorAll('#owner-aged details').forEach(d=>d.open=true)});
  await shot(p,'G-iphone-josh'); await shot(p,'G-iphone-josh-full',true);
  log('G josh scrollWidth',await p.evaluate(()=>document.documentElement.scrollWidth));
  const ab=p.locator('#owner-aged button').first(); if(await ab.count()){ await ab.click(); await p.waitForTimeout(700); log('G aged tap opens:',(await txt(p,'#app h2')),'| focused job visible:',await p.evaluate(()=>{const e=document.activeElement;return e?.id||e?.className||'';})); await shot(p,'G-iphone-aged-open'); }
  await p.locator('#tab-josh').click(); await p.waitForTimeout(800);
  const pb=p.locator('#price-btn'); if(await pb.count()){ await pb.click(); await p.waitForTimeout(700); await shot(p,'G-iphone-price-decisions',true); log('G price screen shows hold?',await p.locator('text=/Pana/').count()); }
  // H product history: one call
  await p.locator('#tab-find').click(); await p.waitForTimeout(300); await p.locator('#fc-history').click(); await p.fill('#history-q','9300633000123'); await p.locator('#app').getByRole('button',{name:'Find',exact:true}).click(); await p.waitForTimeout(300);
  W.histCalls=0; await p.locator('#history-list .big').first().click(); await p.waitForTimeout(700);
  log('H requests:',W.histCalls,'| rows:',await p.locator('#history-rows .card').count(),'|',(await txt(p,'#history-rows')).replace(/\n/g,' / ').slice(0,200));
  await shot(p,'H-iphone-history',true);
  log('errors owner:',p.errs); await ctx.close(); }
// ---- J staff offline
{ const W=world(false); const ctx=await b.newContext({timezoneId:"Australia/Melbourne",deviceScaleFactor:1}); await ctx.addInitScript(staffInit);
  const p=await newPage(ctx,W,820,1180); await p.goto('https://app.test/'); await p.waitForTimeout(1000); W.offline=true;
  await p.locator('#tab-deliveries').click(); await p.waitForTimeout(1200); await p.locator('#tab-today').click(); await p.waitForTimeout(1500);
  log('J offline Today:',(await txt(p,'#app')).replace(/\n/g,' / ').slice(0,300)); await shot(p,'J-ipad-offline',true); log('errors offline:',p.errs); await ctx.close(); }
await b.close();
