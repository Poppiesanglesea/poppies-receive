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
