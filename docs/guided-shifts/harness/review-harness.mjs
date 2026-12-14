// Claude review harness for PR 75 (14 Dec 2026). Synthetic data only, every request answered in-page; logs behaviour, not pass/fail.
//   node docs/guided-shifts/harness/review-harness.mjs <checkout-dir> <screenshot-dir>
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
    if((r=path.match(/^\/notes\/(\d+)\/done$/))){ const i=W.notes.open.findIndex(n=>n.id==r[1]); const b=body(); if(i<0) return ok({ok:true,already_done:true,note:{}}); const n=W.notes.open.splice(i,1)[0]; n.done_by=b.by;n.done_at=new Date().toISOString(); W.notes.done_today.push(n); return ok({ok:true,note:n}); }
    if((r=path.match(/^\/tasks\/(\d+)\/(tick|count)$/))){ const t=task(+r[1]); if(W.failNext){W.failNext=false;return route.abort('connectionreset');} if(t){t.status='done';t.done_by=body().by||'Sam';t.done_at=new Date().toISOString();t.apply_state='applied';t.answer=body();} W.done=(W.done||0)+1; return ok({ok:true}); }
    return ok({ok:true});
  }
  const parts={"/notes":W.notes,"/deliveries":{owner:W.owner,staff:W.notes.staff,cards:W.cards},"/retail-lines":{cards:[]},"/shift":{labels_ready:[{id:1,name:"Pepe Saya butter",qty:4,variation_id:"V1"}],labels_printed:[],counts_done:[],tags_done_today:W.done||0}};
  if(path==='/today'){ const p={}; for(const k in parts) p[k]={status:200,body:parts[k]}; p[`/calendar?from=${u.searchParams.get('from')}&to=${u.searchParams.get('to')}`]={status:200,body:{notes:[],use_by:[]}}; return ok({ok:true,parts:p}); }
  if(parts[path]) return ok(parts[path]);
  if(path.startsWith('/calendar')) return ok({notes:[],use_by:[]});
  if(path==='/owner/grocer-inbox') return ok(W.inbox);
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
// ---- A/B staff iPad
{ const W=world(false); const ctx=await b.newContext({timezoneId:"Australia/Melbourne",hasTouch:true}); await ctx.addInitScript(()=>{localStorage.setItem('pd_key','k'.repeat(48))});
  const p=await newPage(ctx,W,820,1180); await p.goto('https://app.test/'); await p.waitForSelector('progress'); await p.waitForTimeout(500);
  log('A bar:',await txt(p,'#dlv-bar'),'| summary:',(await txt(p,'#work-summary')).replace(/\n/g,' / '));
  await shot(p,'A-ipad-today'); await shot(p,'A-ipad-today-full',true);
  // B guided: open Biodynamic, tick first tag via guide
  await p.evaluate(()=>document.querySelectorAll('#dlv details').forEach(d=>d.open=true)); await p.locator('#dlv .big',{hasText:'Biodynamic'}).click(); await p.waitForTimeout(300);
  log('B guide initial:',(await txt(p,'.guide-next')).replace(/\n/g,' / '));
  await p.locator('.guide-next').click(); await p.waitForTimeout(300);
  await p.locator('#job-11 button').first().click(); await p.waitForTimeout(300);
  const nm=p.getByRole('button',{name:'Sam',exact:true}); if(await nm.count()) { await nm.first().click(); } await p.waitForTimeout(600);
  log('B after tick, msg:',(await txt(p,'.note.ok')).slice(0,80),'| guide:',(await txt(p,'.guide-next')).replace(/\n/g,' / '),'| focused:',await p.evaluate(()=>document.activeElement?.className));
  await shot(p,'B-ipad-after-first-tag');
  // C interrupt: fill count then "relaunch"
  await p.locator('input[name=c13]').first().check(); const n13=p.locator('#n13'); if(await n13.count()) await n13.fill('11');
  const p2=await newPage(ctx,W,820,1180); await p2.goto('https://app.test/'); await p2.waitForSelector('progress').catch(()=>{}); await p2.waitForTimeout(600);
  log('C relaunch: resume button?',await p2.locator('text=/Resume ·/').count(),'| summary:',(await txt(p2,'#work-summary')).replace(/\n/g,' / '));
  await p2.evaluate(()=>document.querySelectorAll('#dlv details').forEach(d=>d.open=true)); await p2.locator('#dlv .big',{hasText:'Biodynamic'}).click(); await p2.waitForTimeout(300);
  log('C relaunch: count radio kept?',await p2.locator('input[name=c13]:checked').count(),'number:',await p2.locator('#n13').inputValue().catch(()=>'-'));
  await p2.close();
  // D lost connection on count save, then retry
  W.failNext=true; const before=W.writes.length;
  const save=p.getByRole('button',{name:/Save count/i}).first(); if(await save.count()){ await save.click(); await p.waitForTimeout(500); const pick=p.getByRole('button',{name:'Sam',exact:true}); if(await pick.count()) await pick.first().click(); await p.waitForTimeout(800);
    log('D after drop:',(await p.locator('.note.err, .note.ok, h2').allInnerTexts()).join(' | ').slice(0,250));
    await shot(p,'D-ipad-count-dropped'); }
  { const sv=p.getByRole('button',{name:/Save count/i}).first(); if(await sv.count()){ await sv.click(); await p.waitForTimeout(400); const pk=p.getByRole('button',{name:'Sam',exact:true}); if(await pk.count()) await pk.first().click(); await p.waitForTimeout(800); } }
  log('D writes:',W.writes.slice(before)); log('D after retry ok, kept drafts:',await p.evaluate(()=>{try{return JSON.stringify(JSON.parse(localStorage.getItem('pd_wip')).counts)}catch{return 'n/a'}}));
  // E Ask Josh by staff, then another staff ticks it Done
  await p.locator('#tab-today').click(); await p.waitForTimeout(500);
  await p.getByRole('button',{name:'Ask Josh',exact:true}).click(); await p.waitForTimeout(200);
  log('E ask form photo control?',await p.locator('input[type=file]').count(),'| dept chips shown');
  await shot(p,'E-ipad-ask-form');
  await p.fill('#nf-body','Is the Alter Eco Blackout the same as Classic?');
  await p.getByRole('button',{name:'Sam',exact:true}).first().click(); await p.waitForTimeout(700);
  log('E summary after ask:',(await txt(p,'#work-summary')).replace(/\n/g,' / '));
  const q=W.notes.open.find(n=>/^Ask Josh/.test(n.body)); log('E stored as:',q&&q.kind,'|',q&&q.body);
  await p.locator(`#note${q.id} button`,{hasText:'Done'}).click(); await p.waitForTimeout(200); await p.getByRole('button',{name:'Kim',exact:true}).first().click(); await p.waitForTimeout(700);
  log('E staff closed Josh question?', !W.notes.open.some(n=>n.id===q.id), 'done_by', W.notes.done_today.find(n=>n.id===q.id)?.done_by);
  // F markdown check on two devices
  const pA=p, pB=await newPage(ctx,W,820,1180); await pB.goto('https://app.test/'); await pB.waitForTimeout(900);
  await pA.locator('#tab-today').click(); await pA.waitForTimeout(600);
  for(const [pp,who] of [[pA,'Sam'],[pB,'Alex']]){ await pp.locator('#note1').getByRole('button',{name:'Record markdown check'}).click(); await pp.waitForTimeout(200); await pp.fill('#nf-body','2 left, moved to front'); }
  for(const [pp,who] of [[pA,'Sam'],[pB,'Alex']]){ await pp.getByRole('button',{name:who,exact:true}).first().click(); await pp.waitForTimeout(500); }
  const reviews=W.notes.open.filter(n=>/^Date check #1/.test(n.body)); log('F review notes for one item from two iPads:',reviews.length, reviews.map(n=>n.created_by));
  await pA.waitForTimeout(400); await shot(pA,'F-ipad-today-after-reviews',true);
  log('F open notes on Today now:',W.notes.open.length);
  log('errors staff:',p.errs, pB.errs); await ctx.close(); }
// ---- G owner iPhone
{ const W=world(true); const ctx=await b.newContext({timezoneId:"Australia/Melbourne",hasTouch:true,isMobile:true,deviceScaleFactor:1}); await ctx.addInitScript(()=>{localStorage.setItem('pd_key','k'.repeat(48));localStorage.setItem('pd_owner','o'.repeat(48))});
  W.notes.open.push({id:9,kind:"unfinished",department:"Grocer",body:"Ask Josh: Pana Chocolate — shelf says $5.95, register $6.50?",created_by:"Sam",created_at:ago(3)});
  const p=await newPage(ctx,W,390,844); await p.goto('https://app.test/'); await p.waitForTimeout(1200); await shot(p,'G-iphone-today');
  await p.locator('#tab-josh').click();
  const orders=[]; for(let i=0;i<8;i++){ orders.push(await p.evaluate(()=>[...document.querySelectorAll('#own button')].filter(b=>b.offsetParent).map(b=>b.id+':'+(b.style.order||'')).join(','))); await p.waitForTimeout(250); }
  log('G Josh button order over 2 s:',[...new Set(orders)]);
  await shot(p,'G-iphone-josh'); await shot(p,'G-iphone-josh-full',true);
  const sw=await p.evaluate(()=>document.documentElement.scrollWidth); log('G josh scrollWidth',sw);
  const pb=p.locator('#price-btn'); if(await pb.count()){ await pb.click(); await p.waitForTimeout(700); await shot(p,'G-iphone-price-decisions',true); log('G margin card:',(await txt(p,'.note')).replace(/\n/g,' / ').slice(0,160)); }
  // H product history
  await p.locator('#tab-find').click(); await p.waitForTimeout(300); await p.locator('#fc-history').click(); await p.fill('#history-q','9300633000123'); await p.locator('#app').getByRole('button',{name:'Find',exact:true}).click(); await p.waitForTimeout(300);
  W.histCalls=0; await p.locator('#history-list .big').first().click(); await p.waitForTimeout(600);
  let taps=0; while(await p.getByRole('button',{name:'Check older invoices'}).count() && !(await p.locator('#history-rows .card').count())){ await p.getByRole('button',{name:'Check older invoices'}).click(); taps++; await p.waitForTimeout(150); if(taps>30) break; }
  log('H taps of "Check older invoices" to reach a line booked 10 days ago:',taps,'| requests:',W.histCalls,'| footer:',(await txt(p,'#history-more')).replace(/\n/g,' '));
  await shot(p,'H-iphone-history',true);
  log('errors owner:',p.errs); await ctx.close(); }
await b.close();
