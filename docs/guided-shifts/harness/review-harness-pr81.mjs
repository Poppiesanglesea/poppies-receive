// Claude review harness for PR 81 (codex/staff-flow). Synthetic data only; every request answered in-page. Logs behaviour.
//   node harness.mjs <checkout-dir> <screenshot-dir>
import { createRequire } from 'module'; import fs from 'fs';
const require = createRequire(import.meta.url); const { chromium } = require('playwright');
const ROOT = process.argv[2], OUT = process.argv[3]; fs.mkdirSync(OUT,{recursive:true});
const mel = n => new Date(Date.now()+11*3600e3+n*864e5).toISOString().slice(0,10);
const ago = h => new Date(Date.now()-h*3600e3).toISOString();
const log = (...a) => console.log(...a);
const sleep = ms => new Promise(r=>setTimeout(r,ms));
function world(owner){
  const W={owner,posts:[],gets:[],delay:{},fail:{},noteId:10};
  const tag=(id,name,old,nw,d=0)=>({id,kind:"tag",status:"open",price_mode:"apply_on_confirm",info:{name,old,new:nw,per:"each"},created_at:ago(2+24*d),age_days:d});
  const count=(id,desc,d=0)=>({id,kind:"count",status:"open",info:{description:desc,unit:"Box",qty:2,unit_price:30},candidates:[{stock_item_id:2,name:"Carrots (Organic)",count_unit:"each"}],created_at:ago(2+24*d),age_days:d});
  W.cards=[
    {source_id:"bio",supplier:"Biodynamic",invoice_number:"1037239",invoice_date:mel(0),tasks:[tag(11,"Zucchini (Organic)",8.9,9.5),count(13,"Carrots 10KG")]},
    {source_id:"for",supplier:"Forage",invoice_number:"88684",invoice_date:mel(-3),tasks:[tag(21,"Alter Eco Dark Chocolate Sea Salt Organic Fair Trade 80g Bar (Blackout 85%)",6.5,6.95,3)]},
    {source_id:"prac",practice:true,supplier:"Practice Supplier",invoice_number:"P1",invoice_date:mel(0),tasks:[tag(41,"Practice tag",1,2,9)]}];
  W.notes={open:[
    {id:1,department:"Grocer",kind:"use_soon",item:"Barambah Yoghurt 500g",stock_item_id:7,use_by:mel(0),created_by:"Sam",created_at:ago(20),urgent:true},
    {id:2,department:"Grocer",kind:"use_soon",item:"Pepe Saya Butter",stock_item_id:8,use_by:mel(2),created_by:"Sam",created_at:ago(20)},
    {id:3,kind:"heads_up",body:"Courier collecting the Forage return Monday",created_by:"Alex",created_at:ago(5)}],
    staff:["Sam","Alex","Kim"],done_today:[],owner};
  W.items=[{stock_item_id:2,name:"Carrots (Organic)",department:"Grocer",supplier:"Biodynamic"},
           {stock_item_id:7,name:"Barambah Yoghurt 500g",department:"Grocer",supplier:"Barambah"},
           {stock_item_id:9,name:"Sourdough loaf",department:"Cafe",supplier:"Dench"}];
  W.targets={2:{variation:"V2",unit:"each",balance:12},7:{variation:"V7",unit:"each",balance:6}};
  W.prices=[{i:"Carrots",v:"Organic",s:"Veg",d:"Produce",p:4.5,u:"kg"},{i:"Carrot cake",s:"Bakery",d:"Grocer",p:6.5}];
  W.waste=[]; W.reqs=[];
  W.recent={recent:[{id:"inv1",kind:"invoice",date:mel(-1),supplier:"Biodynamic",invoice_number:"1037111"},{id:"inv2",kind:"invoice",date:mel(-6),supplier:"Biodynamic Wholesale",invoice_number:"1036900"},{id:"ph1",kind:"photo",date:mel(-2),supplier:"Forage"}],months:[]};
  return W;
}
function handler(W){ return async route=>{
  const req=route.request(),u=new URL(req.url());
  if(u.host==='app.test'){const f=u.pathname==='/'?'index.html':u.pathname.slice(1);return fs.existsSync(ROOT+'/'+f)?route.fulfill({path:ROOT+'/'+f}):route.fulfill({status:404,body:''});}
  if(!u.pathname.includes('/functions/v1/')) return route.fulfill({status:200,body:''});
  const path=u.pathname.replace(/.*\/functions\/v1\/[^/]+/,''),m=req.method(),full=path+u.search;
  const ok=j=>route.fulfill({json:j});
  const key=m+' '+path;
  if(W.offline) return route.abort('internetdisconnected');
  if(W.delay[key]) await sleep(W.delay[key]);
  if(W.fail[key]){W.fail[key]--;return route.abort('connectionreset');}
  if(m==='POST'){ const b=(()=>{try{return JSON.parse(req.postData()||'{}')}catch{return{}}})(); W.posts.push({path,b});
    if(path==='/wastage'){ if(b.decision) return ok({saved:true});
      const prev=W.waste.find(e=>e.op===b.op); if(prev) return ok({saved:true});
      if(!b.separate&&W.waste.some(e=>e.item.toLowerCase()===b.item.toLowerCase()&&e.qty==b.qty&&e.unit===b.unit)) return route.fulfill({status:409,json:{duplicate:true}});
      if(W.lostReply){W.lostReply=false;W.waste.push({...b,logged:new Date().toISOString()});return route.abort('connectionreset');}
      W.waste.push({...b,logged:new Date().toISOString()}); return ok({saved:true}); }
    if(path==='/order-requests'){ if(W.lostReply){W.lostReply=false;W.reqs.push(b);return route.abort('connectionreset');} if(W.reqs.some(r=>r.op_id===b.op_id)) return ok({ok:true,request:{id:1},already:true}); W.reqs.push(b); return ok({ok:true,request:{id:W.reqs.length}}); }
    if(path==='/notes'){ const n={id:++W.noteId,kind:b.kind,department:b.department||null,body:b.body||"",created_by:b.by,created_at:new Date().toISOString(),use_by:b.use_by||null,item:b.item_text||null,stock_item_id:b.stock_item_id||null}; W.notes.open.push(n); return ok({ok:true,note:n}); }
    if(path==='/receipts') return ok({id:"r1"});
    return ok({ok:true}); }
  W.gets.push(full);
  const cardsOut=()=>W.cards.map(c=>({...c,open:c.tasks.filter(t=>t.status==='open').length}));
  const parts={"/notes":W.notes,"/deliveries":{owner:W.owner,staff:W.notes.staff,cards:cardsOut()},"/retail-lines":{cards:[]},"/shift":{labels_ready:[],labels_printed:[],counts_done:[],tags_done_today:0}};
  if(path==='/today'){const p={};for(const k in parts)p[k]={status:200,body:parts[k]};p[`/calendar?from=${u.searchParams.get('from')}&to=${u.searchParams.get('to')}`]={status:200,body:{notes:[],use_by:[]}};return ok({ok:true,parts:p});}
  if(parts[path]) return ok(parts[path]);
  if(path.startsWith('/calendar')) return ok({notes:[],use_by:[]});
  if(path==='/wastage'){ const it=u.searchParams.get('item'); if(it) return ok({target:W.targets[it]||null}); return ok({staff:W.notes.staff,owner:W.owner,entries:W.waste.map(e=>({logged:e.logged,item:e.item,department:e.department,qty:e.qty,unit:e.unit,reason:e.reason,square_status:e.square_status,op:W.owner?e.op:null}))}); }
  if(path==='/order-items/search'){ const q=(u.searchParams.get('q')||'').toLowerCase(); return ok(W.items.filter(x=>x.name.toLowerCase().includes(q)||q==='9300633000123'&&x.stock_item_id===2)); }
  if(path==='/order-items/storeroom') return ok({stock_item_id:+u.searchParams.get('id'),units:2});
  if(path==='/order-requests') return ok({staff:W.notes.staff,requests:[],owner:W.owner});
  if(path==='/enquiries') return ok({enquiries:[],staff:W.notes.staff});
  if(path==='/prices/all') return ok({ok:true,rows:W.prices,checked_at:ago(0.2)});
  if(path.startsWith('/product-history/')){const id=+path.split('/').pop();return ok({stock_item_id:id,owner:W.owner,deliveries:[{supplier:"Biodynamic",invoice_date:mel(-10),invoice_number:"N52",qty:2,unit:"Box",...(W.owner?{unit_price_ex_gst:30}:{})}],shelf_changes:[]});}
  if(path.startsWith('/suppliers')) return ok({usual:["Biodynamic","Harvey's","Forage"],others:["Dench","Riverina"]});
  if(path==='/recent') return ok({owner:W.owner,items:[]});
  if(path==='/recent-deliveries') return ok(W.recent);
  return ok({});
};}
const b=await chromium.launch();
async function setup(owner,w,h,mobile){
  const W=world(owner);
  const ctx=await b.newContext({timezoneId:"Australia/Melbourne",hasTouch:true,isMobile:!!mobile,deviceScaleFactor:1,viewport:{width:w,height:h}});
  await ctx.addInitScript(o=>{localStorage.setItem('pd_key','k'.repeat(48)); if(o) localStorage.setItem('pd_owner','o'.repeat(48));},owner);
  const p=await ctx.newPage(); p.errs=[]; p.dialogs=[]; p.answer=true;
  p.on('pageerror',e=>p.errs.push(String(e).slice(0,200)));
  p.on('dialog',async d=>{p.dialogs.push(d.type()+': '+d.message()); const a=typeof p.answer==='function'?p.answer(d):p.answer; a?await d.accept():await d.dismiss();});
  await ctx.route('**/*',handler(W));
  await p.goto('https://app.test/'); await p.waitForTimeout(1200);
  return {W,ctx,p};
}
const shot=(p,n,full=false)=>p.screenshot({path:`${OUT}/${n}.png`,fullPage:full});
const txt=async(p,s)=>(await p.locator(s).first().innerText().catch(()=>'(none)')).replace(/\n+/g,' / ');
const offscreen=p=>p.evaluate(()=>({sw:document.documentElement.scrollWidth,iw:innerWidth,off:[...document.querySelectorAll('#app button,#app input,#app select')].filter(b=>{const r=b.getBoundingClientRect();return b.offsetParent&&(r.right>innerWidth+1||r.left<-1)}).map(b=>(b.innerText||b.id).slice(0,30)),small:[...document.querySelectorAll('#app button')].filter(b=>b.offsetParent&&b.getBoundingClientRect().height<40).map(b=>b.innerText.slice(0,24))}));

// ---- 1. Today on narrow phones and iPad
for(const [w,h,m] of [[320,640,1],[375,812,1],[820,1180,0],[1180,820,0]]){
  const {p,ctx}=await setup(false,w,h,m);
  log(`T1 ${w}: next=`,await txt(p,'#shift-next'),'| summary=',await txt(p,'#work-summary'),'| bar=',await txt(p,'#dlv-bar'));
  log(`T1 ${w} layout:`,JSON.stringify(await offscreen(p)));
  await shot(p,`T1-today-${w}`,true); log(`T1 ${w} errors`,p.errs); await ctx.close();
}
// ---- 2. Wastage: unsaved entry, tab change, Back, slow save, lost reply, retry keeps op
{ const {p,W,ctx}=await setup(false,375,812,1);
  await p.locator('#tab-stock').click(); await p.waitForTimeout(500); await shot(p,'T2-stock-375',true);
  log('T2 stock layout',JSON.stringify(await offscreen(p)));
  await p.getByRole('button',{name:'Log wastage'}).first().click(); await p.waitForTimeout(500);
  await p.fill('#waste-item','carr'); await p.waitForTimeout(600);
  await p.locator('#waste-results button').first().click(); await p.waitForTimeout(500);
  log('T2 picked: results=',await txt(p,'#waste-results'),'| qty="'+await p.inputValue('#waste-qty')+'" | square=',await p.inputValue('#waste-square'));
  await shot(p,'T2-waste-form-375',true); log('T2 waste layout',JSON.stringify(await offscreen(p)));
  p.answer=false; p.dialogs=[]; await p.locator('#tab-today').click(); await p.waitForTimeout(400);
  log('T2 tab change, cancel: dialogs=',p.dialogs,'| still on wastage?',await p.locator('#waste-form').count(),'| item kept=',await p.inputValue('#waste-item'));
  p.dialogs=[]; await p.locator('#app .shift-head button',{hasText:'Back'}).click(); await p.waitForTimeout(300);
  log('T2 Back, cancel: dialogs=',p.dialogs,'| still on wastage?',await p.locator('#waste-form').count());
  // fill and slow save
  await p.locator('[aria-label="Add one"]').click(); await p.locator('[aria-label="Add one"]').click();
  await p.selectOption('#waste-why','Expired'); await p.selectOption('#waste-who','Sam'); await p.selectOption('#waste-square','Check needed');
  W.delay['POST /wastage']=2500; W.lostReply=true; p.answer=true; p.dialogs=[];
  await p.locator('#waste-save').click(); await p.waitForTimeout(400);
  await p.locator('#tab-today').click(); await p.waitForTimeout(300);
  log('T2 tab during save: dialogs=',p.dialogs,'| status=',await txt(p,'#waste-status'),'| on wastage?',await p.locator('#waste-form').count());
  await p.waitForTimeout(2600);
  log('T2 after lost reply: status=',await txt(p,'#waste-status'),'| button=',await txt(p,'#waste-save'),'| fields disabled=',await p.evaluate(()=>document.getElementById('waste-fields').disabled));
  W.delay['POST /wastage']=0; await p.locator('#waste-save').click(); await p.waitForTimeout(800);
  const wp=W.posts.filter(x=>x.path==='/wastage');
  log('T2 posts=',wp.length,'| same op=',wp.length>1&&wp[0].b.op===wp[1].b.op,'| rows saved=',W.waste.length,'| screen msg=',await txt(p,'#app .note.ok'));
  // straight after save: leave freely?
  p.dialogs=[]; await p.locator('#tab-today').click(); await p.waitForTimeout(500); log('T2 leave after save: dialogs=',p.dialogs,'| on today?',await p.locator('#notes-head').count());
  // duplicate from a second iPad
  const ctx2=await b.newContext({timezoneId:"Australia/Melbourne",viewport:{width:820,height:1180}}); await ctx2.addInitScript(()=>localStorage.setItem('pd_key','k'.repeat(48))); await ctx2.route('**/*',handler(W));
  const q=await ctx2.newPage(); q.dialogs=[]; q.on('dialog',async d=>{q.dialogs.push(d.message()); await d.dismiss();}); await q.goto('https://app.test/'); await q.waitForTimeout(900);
  await q.locator('#tab-stock').click(); await q.waitForTimeout(400); await q.getByRole('button',{name:'Log wastage'}).first().click(); await q.waitForTimeout(400);
  await q.fill('#waste-item','carr'); await q.waitForTimeout(600); await q.locator('#waste-results button').first().click(); await q.waitForTimeout(400);
  await q.fill('#waste-qty','2'); await q.selectOption('#waste-why','Expired'); await q.selectOption('#waste-who','Alex'); await q.selectOption('#waste-square','Check needed');
  await q.locator('#waste-save').click(); await q.waitForTimeout(700);
  log('T2 iPad 2 same loss: dialogs=',q.dialogs,'| status=',await txt(q,'#waste-status'),'| rows=',W.waste.length);
  await q.screenshot({path:`${OUT}/T2-ipad-waste-dup.png`,fullPage:true});
  log('T2 errors',p.errs); await ctx.close(); await ctx2.close(); }
// ---- 3. Low stock: unsaved, tab change, lost reply retry
{ const {p,W,ctx}=await setup(false,375,812,1);
  await p.locator('#tab-stock').click(); await p.waitForTimeout(400);
  await p.fill('#lowq','carr'); await p.waitForTimeout(800); await p.locator('#lowres button').first().click(); await p.waitForTimeout(2600);
  log('T3 low entry:',(await txt(p,'#app')).slice(0,300));
  await p.fill('#low-qty','2 left'); p.answer=false; p.dialogs=[]; await p.locator('#tab-today').click(); await p.waitForTimeout(300);
  log('T3 tab, cancel: dialogs=',p.dialogs,'| kept=',await p.inputValue('#low-qty').catch(()=>'(gone)'));
  const still=p.getByRole('button',{name:'Still low or unsure'}); if(await still.count()) await still.click();
  W.lostReply=true; p.answer=true; await p.getByRole('button',{name:'Sam',exact:true}).first().click(); await p.waitForTimeout(800);
  log('T3 lost reply msg=',await txt(p,'#low-msg'));
  p.dialogs=[]; p.answer=false; await p.locator('#tab-today').click(); await p.waitForTimeout(300); log('T3 leave after unconfirmed: dialogs=',p.dialogs);
  await p.getByRole('button',{name:'Sam',exact:true}).first().click(); await p.waitForTimeout(800);
  const rp=W.posts.filter(x=>x.path==='/order-requests'); log('T3 posts=',rp.length,'same op=',rp.length>1&&rp[0].b.op_id===rp[1].b.op_id,'| stored=',W.reqs.length,'|',await txt(p,'#app .note.ok'));
  log('T3 errors',p.errs); await ctx.close(); }
// ---- 4. Find: prices + products, product page, late lookups, wastage from product
{ const {p,W,ctx}=await setup(false,375,812,1);
  await p.locator('#tab-find').click(); await p.waitForTimeout(400);
  log('T4 Find default chip:',await txt(p,'#app h2'));
  await shot(p,'T4-find-default-375');
  const all=p.getByRole('button',{name:'Search all products'}); log('T4 search-all button?',await all.count());
  await p.fill('#pq','carrot'); await p.waitForTimeout(300); if(await all.count()) await all.click(); await p.waitForTimeout(900);
  log('T4 products:',await txt(p,'#history-list'),'| prices:',await txt(p,'#history-prices'));
  await shot(p,'T4-products-375',true);
  W.delay['GET /wastage']=1500; await p.locator('#history-list .big').first().click(); await p.waitForTimeout(200);
  await p.getByRole('button',{name:'Back to results'}).click(); await p.waitForTimeout(100); await p.locator('#history-list .big').nth(0).click(); await p.waitForTimeout(1800);
  log('T4 detail:',await txt(p,'#history-list'));
  await shot(p,'T4-product-375',true); log('T4 product layout',JSON.stringify(await offscreen(p)));
  W.delay['GET /wastage']=0; const posts0=W.posts.length;
  await p.getByRole('button',{name:'Log wastage'}).click(); await p.waitForTimeout(800);
  log('T4 waste from product: item=',await p.inputValue('#waste-item'),'| qty="'+await p.inputValue('#waste-qty')+'" | res=',await txt(p,'#waste-results'),'| posts during=',W.posts.length-posts0);
  p.answer=true; p.dialogs=[]; await p.locator('#app .shift-head button',{hasText:'Back'}).click(); await p.waitForTimeout(500);
  log('T4 Back from product wastage → dialogs',p.dialogs,'| lands on:',await txt(p,'#app h2'));
  log('T4 errors',p.errs); await ctx.close(); }
// ---- 5. Use-by due today → wastage; Today next job
{ const {p,W,ctx}=await setup(false,820,1180,0);
  log('T5 note1:',await txt(p,'#note1'));
  const posts0=W.posts.length; await p.locator('#note1').getByRole('button',{name:'Log wastage'}).click(); await p.waitForTimeout(800);
  log('T5 waste preset: item=',await p.inputValue('#waste-item'),'| dept=',await p.inputValue('#waste-dept'),'| qty="'+await p.inputValue('#waste-qty')+'" | note=',await p.inputValue('#waste-note'),'| res=',await txt(p,'#waste-results'),'| impact=',await txt(p,'#waste-impact'),'| posts=',W.posts.length-posts0);
  await shot(p,'T5-ipad-waste-from-useby',true);
  p.dialogs=[]; p.answer=true; await p.locator('#tab-today').click(); await p.waitForTimeout(600); log('T5 leave untouched preset: dialogs=',p.dialogs);
  await p.locator('#shift-next button').click().catch(()=>{}); await p.waitForTimeout(400); log('T5 next-job tap focus:',await p.evaluate(()=>document.activeElement?.id||document.activeElement?.className));
  log('T5 errors',p.errs); await ctx.close(); }
// ---- 6. Receiving: duplicate hint, photos, supplier switch, draft
{ const {p,W,ctx}=await setup(false,375,812,1);
  const jpg=`${OUT}/_page.jpg`; await p.screenshot({path:jpg,type:'jpeg'});
  await p.locator('#tab-deliveries').click(); await p.waitForTimeout(700); await shot(p,'T6-deliveries-375');
  await p.locator('button.dept',{hasText:'Grocer'}).click(); await p.waitForTimeout(600);
  await p.getByRole('button',{name:'Biodynamic',exact:true}).click(); await p.waitForTimeout(400);
  log('T6 photo screen:',(await txt(p,'#app')).slice(0,400)); await shot(p,'T6-photo-375',true);
  await p.setInputFiles('#paper-camera',jpg); await p.waitForTimeout(700); log('T6 after 1 photo:',await txt(p,'#photo-count'),'| label=',await txt(p,'#photo-label'));
  p.dialogs=[]; p.answer=true; await p.locator('#photo-back').click(); await p.waitForTimeout(500);
  await p.getByRole('button',{name:"Harvey's",exact:true}).click(); await p.waitForTimeout(500);
  log('T6 switch supplier: dialogs=',p.dialogs,'| photos now=',await txt(p,'#photo-count'));
  await p.setInputFiles('#paper-camera',jpg); await p.waitForTimeout(600);
  const see=p.getByRole('button',{name:'See recent deliveries'}); log('T6 Harvey dup box?',await see.count());
  await p.locator('#photo-back').click(); await p.waitForTimeout(400); await p.getByRole('button',{name:'Biodynamic',exact:true}).click(); await p.waitForTimeout(400);
  p.dialogs=[]; p.answer=d=>!/Discard/.test(d.message()); // refuse discard: keep Harvey's photos
  log('T6 (cancel switch) current header:',await txt(p,'#app h2'));
  // tab bar hidden on photo screen?
  log('T6 tabs visible on photo screen?',await p.locator('#tab-today').isVisible().catch(()=>false));
  // Today draft
  await p.evaluate(()=>{homeScreen()}); await p.waitForTimeout(600);
  log('T6 after homeScreen from photo:',(await txt(p,'#app')).slice(0,160));
  log('T6 errors',p.errs); await ctx.close(); }
// ---- 7. Can't finish a task → Ask Josh
{ const {p,W,ctx}=await setup(false,375,812,1);
  await p.evaluate(()=>deliveryScreen('for')); await p.waitForTimeout(500);
  await shot(p,'T7-delivery-375',true); log('T7 delivery layout',JSON.stringify(await offscreen(p)));
  await p.getByRole('button',{name:/Can.t finish a task/}).click(); await p.waitForTimeout(300); await shot(p,'T7-help-375',true);
  await p.locator('#app .big').first().click(); await p.waitForTimeout(400);
  log('T7 ask form:',(await txt(p,'#app')).slice(0,300));
  await shot(p,'T7-ask-375',true);
  const body=p.locator('#nf-body'); if(await body.count()) await body.fill('Tag is missing from the shelf');
  await p.getByRole('button',{name:'Sam',exact:true}).first().click(); await p.waitForTimeout(700);
  const n=W.notes.open.at(-1); log('T7 saved note:',n.kind,'|',n.body,'| task 21 still open:',W.cards[1].tasks[0].status,'| lands on:',await txt(p,'#app h2'));
  log('T7 errors',p.errs); await ctx.close(); }
// ---- 8. Owner vs staff on product page, and offline wastage
{ const {p,W,ctx}=await setup(true,390,844,1);
  await p.locator('#tab-find').click(); await p.waitForTimeout(300); await p.evaluate(()=>findPick('history')); await p.waitForTimeout(300);
  await p.fill('#history-q','carrots'); await p.getByRole('button',{name:'Search',exact:true}).click(); await p.waitForTimeout(700); await p.locator('#history-list .big').first().click(); await p.waitForTimeout(700);
  log('T8 owner product:',(await txt(p,'#history-list')).slice(0,300)); log('T8 errors',p.errs); await ctx.close(); }
{ const {p,W,ctx}=await setup(false,375,812,1); W.offline=true;
  await p.locator('#tab-stock').click(); await p.waitForTimeout(800); await p.evaluate(()=>wasteScreen()); await p.waitForTimeout(1000);
  log('T9 offline wastage:',(await txt(p,'#app')).slice(0,200)); W.offline=false;
  await p.locator('#tab-today').click(); await p.waitForTimeout(800); log('T9 recovered today?',await p.locator('#notes-head').count(),'errors',p.errs); await ctx.close(); }
await b.close();
