import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
import {orderRoute} from '../supabase/functions/delivery-app/ordering.ts';
const src=readFileSync(new URL('../index.html',import.meta.url),'utf8');
const js=src.slice(src.indexOf('let wasteSession='),src.indexOf('async function lowScreen('));
const op='6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const body={op,item:'Bread',item_id:null,staff:'Sam',qty:'0.5',unit:'kg',department:'Kitchen',reason:'Unsold',square_status:'Check needed',note:'',separate:false};
function route(b,owner=false,reply={saved:true}){
  const calls=[];
  return orderRoute(async(fn,args)=>{calls.push({fn,args});return {data:reply,error:null}},
    b?'POST':'GET','/wastage',new URL('https://example.test/wastage'),async()=>b,async()=>['Sam'],owner)
    .then(r=>({...r,calls}));
}
test('wastage reads use device authority and staff cannot review',async()=>{
  for(const owner of [true,false]){
    const r=await route(null,owner,[]);
    assert.equal(r.body.owner,owner);
    assert.deepEqual(r.calls,[{fn:'staff_waste_list',args:{p_owner:owner}}]);
  }
  const b={op,owner:true,decision:'Void'};
  const r=await route(b);
  assert.equal(r.status,403);assert.equal(r.calls.length,0);
  assert.equal((await route(b,true,true)).status,200);
  assert.equal((await route(b,true,false)).status,409);
});
test('reject malformed inputs and unknown names before sending',async()=>{
  for(const change of [{staff:'Not staff'},{op:'no'},{qty:'0'},{qty:'1e2'},{qty:'-3'},{item_id:'2'},{separate:'yes'},{note:'a'.repeat(241)}]){
    const r=await route({...body,...change});assert.equal(r.status,400);assert.equal(r.calls.length,0);
  }
});
test('save, possible duplicate and uncertain write are distinct',async()=>{
  const r=await route(body);assert.equal(r.status,200);assert.equal(r.calls[0].fn,'staff_waste_log');
  assert.equal((await route(body,false,{duplicate:true})).status,409);
  assert.equal((await route(body,false,null)).status,503);
});
function storage(){
  const m=new Map();
  return {getItem:k=>m.get(k)??null,setItem:(k,v)=>m.set(k,v),removeItem:k=>m.delete(k)};
}
function mock(localStorage=storage(),sessionStorage=storage()){
  const nodes={},calls=[];
  for(const [k,v] of Object.entries({item:'Soup',qty:'0,5',unit:'L',dept:'Kitchen',why:'Unsold',square:'Check needed',note:'',who:'Sam',status:'',save:'',fields:''}))
    nodes['waste-'+k]={value:v,isConnected:true};
  const ctx=vm.createContext({localStorage,sessionStorage,document:{getElementById:k=>nodes[k]},api:async(path,b)=>{calls.push(JSON.parse(b.body));return {status:503,ok:false}},esc:s=>String(s).replaceAll('<','&lt;'),noteWhen:()=>''});
  vm.runInContext(js+'\nwasteSession={op:"'+op+'"};',ctx);
  return {nodes,calls,ctx};
}
test('double taps and lost replies keep the same payload on retry',async()=>{
  const {nodes,calls,ctx}=mock();
  await Promise.all([ctx.wasteSubmit(),ctx.wasteSubmit()]);
  assert.equal(calls.length,1);assert.equal(calls[0].qty,'0.5');
  nodes['waste-qty'].value='4';await ctx.wasteSubmit();
  assert.deepEqual(calls[0],calls[1]);assert.equal(nodes['waste-fields'].disabled,true);
});
test('staff display omits private metadata and escapes product text',()=>{
  const {ctx}=mock(),rows=[{...body,item:'<img>',note:'Private',daily_allowance:true}];
  const staff=ctx.wasteCards(rows,false);
  assert.doesNotMatch(staff,/Private|Sam|<img>|wasteReview/);
  assert.match(ctx.wasteCards(rows,true),/Daily waste allowance/);
});
test('original log-only migration does not write stock or purchase records',()=>{
  const sql=readFileSync(new URL('../db/migrations/20261229_staff_wastage.sql',import.meta.url),'utf8');
  assert.doesNotMatch(sql,/stock_ledger|square_api|order_requests|delete from/i);
  assert.match(sql,/from public,anon,authenticated;/);
});
const deduction={...body,item_id:123,unit:'units',qty:'2',department:'Grocer',square_status:'Deduct from Square',variation:'fixture',selling_unit:'each',confirmed:true};
test('only confirmed whole matched Grocer units can request an inventory movement',async()=>{
  for(const change of [{confirmed:false},{qty:'0.5'},{unit:'packs'},{department:'Kitchen'},{variation:null},{item_id:null}]){
    const r=await route({...deduction,...change});assert.equal(r.status,400);assert.equal(r.calls.length,0);
  }
  const r=await route(deduction);assert.equal(r.status,200);assert.deepEqual(r.calls,[{fn:'staff_waste_log',args:{p_entry:deduction}}]);
});
test('mapping lookup uses one ID and never triggers a stock write',async()=>{
  const calls=[];
  const run=q=>orderRoute(async(fn,args)=>{calls.push({fn,args});return {data:null,error:null}},'GET','/wastage',
    new URL('https://example.test/wastage?'+q),async()=>null,async()=>[],false);
  assert.equal((await run('item=1&item=2')).status,400);
  assert.equal((await run('item=125')).body.target,null);
  assert.deepEqual(calls,[{fn:'staff_waste_target',args:{p_item:125}}]);
});
test('cancelled deduction never posts, retry retains the confirmed reference and mapping',async()=>{
  const {nodes,calls,ctx}=mock();
  vm.runInContext('wasteSession.item={stock_item_id:123};wasteSession.target={unit:"each",balance:4,variation:"abc"}',ctx);
  for(const [k,v] of Object.entries({qty:'2',unit:'units',dept:'Grocer',square:'Deduct from Square'})) nodes['waste-'+k].value=v;
  ctx.confirm=()=>false;await ctx.wasteSubmit();assert.equal(calls.length,0);
  ctx.confirm=()=>true;await ctx.wasteSubmit();ctx.confirm=()=>assert.fail('second confirmation');await ctx.wasteSubmit();
  assert.deepEqual(calls[0],calls[1]);assert.equal(calls[0].variation,'abc');assert.equal(calls[0].confirmed,true);
});
test('stock deductions cannot be voided as simple log entries',()=>{
  const {ctx}=mock();
  const html=ctx.wasteCards([{...deduction,sync_note:'Check Square sync'}],true);
  assert.match(html,/Check Square sync/);assert.doesNotMatch(html,/Void entry|Mark checked/);
});
test('lost reply then reload after six minutes replays one confirmed operation with no automatic POST',async()=>{
  const device=storage(),tab=storage(),first=mock(device,tab);
  vm.runInContext('wasteSession.item={stock_item_id:123};wasteSession.target={unit:"each",balance:4,variation:"abc"}',first.ctx);
  for(const [k,v] of Object.entries({qty:'2',unit:'units',dept:'Grocer',square:'Deduct from Square',note:'private batch'})) first.nodes['waste-'+k].value=v;
  first.ctx.confirm=()=>true;
  await first.ctx.wasteSubmit();
  const key='pd_waste_pending_v1',raw=device.getItem(key);
  assert.doesNotMatch(raw,/Sam|private batch/);
  const mark=JSON.parse(raw);mark.at-=360000;device.setItem(key,JSON.stringify(mark));
  assert.equal(mock(device,storage()).ctx.recoveryBody(mark),null);
  const {ctx}=mock(device,tab),saved=new Set([first.calls[0].op]);
  assert.equal(ctx.recoveryBody({...mark,at:Date.now()-13*3600000}),null);
  let html='',posts=0;
  Object.assign(ctx,{VIEW:0,$:s=>{ctx.VIEW++;html=s},productOrigin:()=>null,newOp:()=> 'fresh',wasteCards:()=>'',api:async(path,o)=>{
    if(!o.body)return {ok:true,body:{entries:[],staff:['Sam']}};
    posts++;const b=JSON.parse(o.body);assert.deepEqual(b,first.calls[0]);saved.add(b.op);return {ok:true,body:{saved:true}};
  }});
  await ctx.wasteScreen();assert.match(html,/Retry save/);assert.equal(posts,0);
  await ctx.wasteSubmit();assert.equal(posts,1);assert.equal(saved.size,1);
  assert.equal(device.getItem(key),null);assert.equal(tab.getItem(key),null);
});
test('storage failure and a different pending operation block a fresh deduction',()=>{
  const device=storage(),{ctx}=mock(device);
  assert.equal(ctx.rememberWaste({...body,op}),true);
  assert.equal(ctx.rememberWaste({...body,op:'another'}),false);
  ctx.forgetWaste('another');assert.equal(ctx.pendingWaste().op,op);
  device.setItem=()=>{throw Error('full')};assert.equal(ctx.rememberWaste(body),false);
});
