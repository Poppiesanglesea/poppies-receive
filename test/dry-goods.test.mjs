import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
const src=readFileSync(new URL('../index.html',import.meta.url),'utf8');
const ctx=vm.createContext({OWNER_OK:false,api:()=>assert.fail('staff read')});
vm.runInContext(src.slice(src.indexOf('let dryTrial;'),src.indexOf('function drawJoshButtons()')),ctx);
const item={sold7:14,sold28:56,sold56:112,balance:8,pack:12,price_pack:12,pack_cost:32.73,
  unique_pack:true,sources:1,sale_unit_ok:true,needs_review:false,last_seen_on:'2026-12-12',first_seen:'2026-09-01'};
const line=(x={},count={stock:8,incoming:0},params={lead:4,cycle:7})=>ctx.dryLine({...item,...x},params,count,'2026-12-15');
test('2/day, 14 days target, 8 on shelf needs two 12-unit packs',()=>{
  assert.equal(line().packs,2);assert.equal(line().value,6546);
  assert.equal(line({},{stock:8,incoming:12}).packs,1);
  assert.equal(line({},{stock:8,incoming:20}).packs,0);
});
test('unknowns, negative numbers, invalid lead and zero cycle cannot become orders',()=>{
  for(const count of [{},{stock:0},{stock:-1,incoming:0},{stock:'1e1',incoming:0},{stock:3,incoming:''}])assert.equal(line({},count).packs,null);
  for(const params of [{},{lead:1,cycle:0},{lead:null,cycle:7}])assert.equal(line({},undefined,params).packs,null);
  assert.equal(line({},{stock:0,incoming:0}).packs,3);
});
test('holds on unreliable packs, costs, pending orders and stale history',()=>{
  for(const x of [{price_pack:6},{unique_pack:false},{needs_review:true},{pack_cost:0},{pending:true},{standing_order:true},{issue:true},{sale_unit_ok:false},{sources:2},{last_seen_on:null},{first_seen:'2026-12-10'},{sold28:0}])assert.equal(line(x).packs,null);
});
test('excess cover from rounding and short shelf life stop draft quantities',()=>{
  assert.equal(line({pack:144,price_pack:144}).packs,null);
  assert.equal(line({shelf_life_days:15}).packs,null);
});
test('no staff read and only owner GET inside protected Edge block',async()=>{
  await ctx.dryOpen();
  const edge=readFileSync(new URL('../supabase/functions/delivery-app/index.ts',import.meta.url),'utf8');
  assert.match(edge,/if \(path.startsWith\("\/owner"\)\) \{\s*if \(!w.owner\) return json\([^\n]+403\);\s*if \(req.method === "GET" && path === "\/owner\/dry-goods"\)/);
  assert.doesNotMatch(src.slice(src.indexOf('let dryTrial;'),src.indexOf('function drawJoshButtons()')),/POST|localStorage|sessionStorage/);
});
test('a new product does not use missing weeks as zero sales',()=>{
  const r=line({sold7:4,sold28:17,sold56:17,first_seen:'2026-11-11'},{stock:18,incoming:0},{lead:3,cycle:30});
  assert.equal(r.packs,1);
  assert.equal(r.value,3273);
});
test('invoice booking needs explicit reconciliation even for a physical count',()=>{
  assert.equal(line({invoiced_week:12}).packs,null);
  assert.equal(line({invoiced_week:12},{stock:8,incoming:12,reconciled:true}).packs,1);
});
test('open balances deduct receipts and cancellations and reject double entry',()=>{
  const orders='PO1 18 4 2 2026-12-19\nPO2 2 2 0 2026-12-14';
  assert.equal(line({pending:true},{stock:8,orders}).packs,1);
  assert.equal(line({},{stock:8,orders,incoming:0}).packs,null);
  for(const bad of ['po1 4 0 0 2026-12-18','A 12 11 2 2026-12-18','B 4 0 0 2026-12-20','B 4 0 0 2026-12-14','B 4 0 0 2026-02-30','B 4 ? 0 unknown','C 2 1']){
    assert.equal(line({},{stock:8,orders:orders+'\n'+bad}).packs,null);
  }
});
test('holiday scenario only changes school days within coverage',()=>{
  const calendar={'2026-12-15':'public_holiday','2026-12-16':'school_holiday','2026-12-29':'school_holiday'};
  const params={lead:4,cycle:7,calendar,school:150};
  assert.equal(line({},{stock:4,incoming:0},params).packs,3);
  assert.equal(line({},{stock:5,incoming:0},params).packs,2);
  assert.equal(line({},undefined,{...params,school:151}).packs,null);
  assert.equal(line({},undefined,{...params,school:''}).packs,null);
});
test('replay uses old inputs only, gates short or negative histories',()=>{
  const x={prior_first:'2026-08-01',prior_balance:4,prior7:7,prior28:28,prior56:56};
  const replay=extra=>ctx.dryReplay({...x,...extra},'2026-12-15');
  assert.equal(replay({sold28:900,booked28:999,balance:22}).units,27);
  assert.equal(replay({}).forecast,28);
  assert.equal(replay({prior_balance:-1}),null);
  assert.equal(replay({prior_first:'2026-11-01'}),null);
  const sql=readFileSync(new URL('../db/migrations/20261224_grocer_shadow.sql',import.meta.url),'utf8');
  assert.match(sql,/day<d-28 and l.created_at</);
});
test('last absolute count anchors each balance independently of prior movements',()=>{
  const sql=readFileSync(new URL('../db/migrations/20261224_grocer_shadow.sql',import.meta.url),'utf8');
  for(const period of ['live','prior']){
    assert.ok(sql.includes('coalesce(max(a.'+period+'_qty),0)'));
    assert.ok(sql.includes("l.movement_type<>'stocktake' and (a."+period+"_at is null or l.occurred_at>a."+period+"_at)"));
  }
  assert.equal(sql.match(/order by occurred_at desc,id desc limit 1/g)?.length,2);
  assert.match(sql,/movement_type='stocktake'\s+and occurred_at<[^\n]+\s+and created_at</);
});
test('only eligible and recently verified Square balances prefill, including zero',()=>{
  const good={square_ready:true,balance:0};
  const items=[{}, {square_ready:false},{balance:-1},{balance:1.5},{issue:true},{pending:true},{standing_order:true},{balance:null}].map((x,id)=>({...good,...x,id}));
  assert.equal(Object.keys(ctx.drySeed({items,sync_ok:false})).length,0);
  assert.equal(Object.keys(ctx.drySeed({items})).length,0);
  const counts=ctx.drySeed({items,sync_ok:true});
  assert.deepEqual(Object.keys(counts),['0']);
  assert.equal(counts[0].stock,0);
  assert.equal(counts[0].incoming,undefined);
});
test('carton evidence changes rounding and extends unit price only once',()=>{
  const x={pack:1,price_pack:1,carton_size:10,carton_consistent:true,pack_cost:4.03};
  const r=line(x,{stock:7,incoming:0});
  assert.equal(r.packs,3);
  assert.equal(r.value,12090);
  assert.equal(line({...x,carton_consistent:false}).packs,null);
  assert.equal(line({...x,carton_size:null,smallest_qty:2}).packs,null);
  assert.equal(line({...x,carton_size:null,smallest_qty:1}).packs,20);
  assert.equal(line({...x,carton_size:null,smallest_qty:2},{stock:30,incoming:0}).packs,0);
  assert.equal(line({carton_size:12,carton_consistent:true}).value,6546);
});
test('supplier confirmation only changes empty unflagged inputs and can be undone',()=>{
  const c=vm.createContext({});
  vm.runInContext(src.slice(src.indexOf('let dryTrial;'),src.indexOf('function drawJoshButtons()')),c);
  const result=vm.runInContext(`(()=>{
    dryDraw=()=>{};
    const items=[{},{pending:true},{issue:true},{invoiced_week:4},{standing_order:true},{vendor:2},{},{}].map((x,id)=>({vendor:1,id,...x}));
    dryTrial={data:{items},params:{1:{}},counts:{6:{incoming:9},7:{orders:"A 4 1 0 2026-12-16"}}};
    dryCheckOrders(1,true);
    const values=items.map(x=>dryTrial.counts[x.id]?.incoming??null);
    dryCheckOrders(1,false);
    return JSON.stringify([values,dryTrial.counts[0].incoming??null,dryTrial.counts[6].incoming]);
  })()`,c);
  assert.deepEqual(JSON.parse(result),[[0,null,null,null,null,null,9,null],null,9]);
});
test('replay reports excluded sales and avoids signed error cancellation',()=>{
  const x={prior_first:'2026-08-01',prior_balance:4,prior7:7,prior28:28,prior56:56};
  const rows=[{x:{...x,sold28:20}},{x:{...x,sold28:36}},{x:{sold28:11}}];
  assert.deepEqual({...ctx.dryReplaySummary(rows,'2026-12-15')},{n:2,sales:56,excluded:11,forecast:56,error:16});
});
test('preview is a fixed owner-only query with sync, receipt and history gates',()=>{
  const sql=readFileSync(new URL('../db/migrations/20261224_grocer_shadow.sql',import.meta.url),'utf8');
  assert.match(sql,/security definer set search_path=pg_catalog,pg_temp/);
  assert.match(sql,/revoke all on function public.grocer_shadow_v1\(\) from public, anon, authenticated/);
  assert.match(sql,/grant execute on function public.grocer_shadow_v1\(\) to service_role/);
  assert.match(sql,/interval '45 minutes'/);
  assert.match(sql,/h.outcome like 'review%'/);
  assert.match(sql,/l.created_at>a.live_at and l.movement_type='delivery'/);
  assert.doesNotMatch(sql.split('$pilot$')[1],/\b(insert|delete|update|execute|square_api)\b/i);
});
test('blank incoming is only harmless when checked stock alone covers demand',()=>{
  assert.equal(line({},{stock:28}).packs,0);
  assert.equal(line({},{stock:27}).packs,null);
  assert.equal(line({},{stock:28,incoming:'xx'}).packs,null);
  assert.equal(line({pending:true},{stock:28}).packs,null);
  assert.equal(line({invoiced_week:1},{stock:28}).packs,null);
  assert.equal(line({},{stock:28,orders:'BAD'}).packs,null);
});
test('priority shelf check list stays separate from invoice and supplier exceptions',()=>{
  const r=line();
  assert.equal(ctx.dryPriority(item,r),true);
  for(const x of [{sold28:0},{balance:31},{pending:true},{issue:true},{invoiced_week:12},{standing_order:true}]){
    assert.equal(ctx.dryPriority({...item,...x},r),false);
  }
  assert.equal(ctx.dryPriority(item,r,{stock:0}),false);
  assert.equal(ctx.dryPriority({...item,balance:-1},r,{fromSquare:true}),false);
});
test('replay reconciles excluded sales into mutually exclusive causes',()=>{
  const x={prior_first:'2026-08-01',prior_balance:4,prior7:7,prior28:28,prior56:56,sold28:3};
  const rows=[{},{prior_first:null},{prior_balance:-1},{prior28:0,prior_balance:-1},{prior7:-1}].map(o=>({x:{...x,...o}}));
  const bins=ctx.dryExclusions(rows,'2026-12-15');
  assert.deepEqual(JSON.parse(JSON.stringify(bins)),[[1,3],[1,3],[1,3],[1,3]]);
});
test('the actual owner route refuses staff, ignores writes and fails closed on bad payloads',async()=>{
  const edge=readFileSync(new URL('../supabase/functions/delivery-app/index.ts',import.meta.url),'utf8');
  const section=edge.slice(edge.indexOf('if (path.startsWith("/owner")) {'),edge.indexOf('// Read only. Keep this behind the server'));
  const calls=[];
  const run=vm.runInNewContext('(async(w,req,path,SB,json)=>{'+section+'}})');
  async function invoke(owner,method,response){
    const rpc=async(...args)=>{calls.push(args);return response};
    return run({owner},{method},'/owner/dry-goods',{rpc},(data,status=200)=>({data,status}));
  }
  assert.equal((await invoke(false,'GET')).status,403);
  assert.equal(await invoke(true,'POST'),undefined);
  assert.equal(calls.length,0);
  for(const bad of [{data:null},{data:{items:{}}},{data:{items:[]},error:'private test detail'}]){
    const r=await invoke(true,'GET',bad);
    assert.equal(r.status,503);
    assert.doesNotMatch(JSON.stringify(r),/private test detail/);
  }
  const ok=await invoke(true,'GET',{data:{items:[item]}});
  assert.equal(ok.status,200);
  assert.equal(ok.data.items[0],item);
  assert.ok(calls.every(a=>a.length===1&&a[0]==='grocer_shadow_v1'));
});
test('Back and idle reset discard the private preview',()=>{
  const home=src.slice(src.indexOf('async function homeScreen()'),src.indexOf('// Today: Coming up'));
  const app=vm.createContext({dryTrial:{data:{items:[item]}},HOME:null,KEY:null,OWNER:null,noKey:()=>{}});
  vm.runInContext(home,app);
  return app.homeScreen().then(()=>assert.equal(app.dryTrial,null));
});
test('weekly comparisons use paired samples and absolute misses even when totals cancel',()=>{
  const rows=[0,2].map(n=>({x:{weeks:[['2026-11-10',56,1,4,8,n],['2026-11-03',27,1,4,4,3]]}}));
  const {weeks,total}=ctx.dryWeeks(rows);
  assert.equal(weeks.size,2);
  assert.deepEqual({...total},{n:2,forecast:2,sold:2,error:2,simpleError:2,held:2,missed:6});
  assert.equal(ctx.dryWeekView([{x:{}}]),'');
});
test('weekly scoring includes quiet weeks and separates held sales from eligible demand',()=>{
  const {total}=ctx.dryWeeks([{x:{weeks:[['a',28,4,4,4,0],['b',60,0,0,2,1],['c',null,0,0,0,3],['d',56,9,2,3,1]]}}]);
  assert.equal(total.n,1);
  assert.equal(total.missed,5);
  assert.equal(total.error,2);
  assert.equal(total.simpleError,1);
});
test('ordinary-day sensitivity keeps holidays and unknown dates separate',()=>{
  const calendar={'2026-12-15':'weekday','2026-12-16':'weekend','2026-12-17':'school_holiday','2026-12-18':'public_holiday'};
  assert.equal(ctx.drySeason(calendar,'2026-12-15',5,140,80).weighted,5);
  assert.equal(ctx.drySeason(calendar,'2026-12-15',5,140).weighted,5.4);
  assert.equal(ctx.dryLead({lead_estimate:5,lead_days:2}),5);
  assert.equal(ctx.dryLead({lead_estimate:5,lead_days:2,schedule_confirmed_on:'2026-12-10'}),2);
});
test('latest three weeks score against the same eligible lines regardless of input order',()=>{
  const weeks=[1,4,3,2].map(i=>['2026-11-0'+i,56,1,4,8,i===1?50:1]);
  const t=ctx.drySensitivity([{x:{weeks}}]);
  assert.equal(t.count,3);assert.equal(t.sold,3);assert.equal(t.error,0);
  assert.ok(Math.abs(t.lowerError-.6)<1e-8);
});
test('basket lists only positive pack recommendations and explains rounding',()=>{
  const c=vm.createContext({esc:v=>String(v).replaceAll('<','&lt;'),money:n=>'$'+n.toFixed(2)});
  vm.runInContext(src.slice(src.indexOf('let dryTrial;'),src.indexOf('function drawJoshButtons()')),c);
  const html=c.dryBasket([{x:{name:'<Test>'},r:line()},{x:{name:'Held'},r:line({pending:true})}]);
  assert.match(html,/1 suggested · 1 held/); assert.match(html,/20 needed/);
  assert.match(html,/rounded up/);assert.match(html,/65.46/);assert.doesNotMatch(html,/Held|<Test>/);
});
test('inconsistent or fractional sales hold the recommendation',()=>{
  for(const x of [{sold7:57},{sold56:53},{sold7:1.5}]) assert.equal(line(x).packs,null);
});
test('recent ingestion and old invoice dates both trigger the incoming check',()=>{
  const sql=readFileSync(new URL('../db/migrations/20261224_grocer_shadow.sql',import.meta.url),'utf8');
  assert.match(sql,/day>=d-7 or l.created_at>=/);
  assert.match(sql,/prof.reviewed between/);
  assert.match(sql,/revoke all on grocer_trial.profiles from public, anon, authenticated/);
});
test('count shortlist keeps high sales first and excludes verified, invoice, priority and order lines',()=>{
  const rows=Array.from({length:12},(_,id)=>({x:{id,sold28:id,balance:99},r:{target:2}}));
  Object.assign(rows[10].x,{invoiced_week:5});
  rows[9].x.pending=true;rows[8].x.balance=-1;rows[7].x.issue=true;
  assert.deepEqual(Array.from(ctx.dryNextChecks(rows,{11:{stock:0}}),e=>e.x.id),[6,5,4,3,2]);
});
test('forward trial hides incomplete sales and respects selected supplier',()=>{
  const c=vm.createContext({esc:String,plural:(n,w)=>n+' '+w});
  vm.runInContext(src.slice(src.indexOf('let dryTrial;'),src.indexOf('function drawJoshButtons()')),c);
  const w={starts:'2026-12-16',vendor:22,finished:false,eligible:2,lines:3,predicted:3,sold:4,error:3,simple_error:5};
  const data={forward:[w,{...w,vendor:67,sold:999}],sync_ok:true};
  const draw=()=>c.dryForward(data,'22');
  assert.match(draw(),/2026-12-23/);assert.doesNotMatch(draw(),/4 sold/);
  w.finished=true;assert.match(draw(),/Score held/);
  w.complete=true;assert.match(draw(),/1.50 vs 2.50/);assert.doesNotMatch(draw(),/999/);
  data.sync_ok=false;assert.match(draw(),/Score held/);
  assert.equal(c.dryForward({},'all'),'');
});
