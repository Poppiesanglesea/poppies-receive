// Synthetic boundary checks against the captured deployed source. No network or live writes.
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import { test } from 'node:test';

const source = stripTypeScriptTypes(readFileSync(new URL('../supabase/functions/new-stock-setup/index.ts', import.meta.url), 'utf8')
  .replace(/^import .*createClient.*;$/m, ''));
function app({ preError = false, readError = false, fixture = false, sweep = false } = {}) {
  let handler;
  const calls = [], writes = [];
  let lineReads = 0;
  const SB = {
    rpc: async (name, args) => {
      calls.push(name);
      if (name === 'new_stock_premap') return preError ? {data:null,error:{code:'42501',message:'denied'}}
        : {data:args.p_receipt_id.startsWith('00000000') ? {ok:false,error:'no such receipt'} : {ok:true,known:1},error:null};
      if (name === 'new_stock_sweep_key_ok') return {data:args.p_key === 'S'.repeat(64),error:null};
      return {data:name === 'canonical_supplier' ? 'Synthetic Supplier' : [],error:null};
    },
    from(table) {
      let op = 'select', body, receiptId;
      const q = {
        select() { return q; }, eq(key,value) { if (key === "id") receiptId=value; return q; }, order() { return q; }, in() { return q; }, lt() { return q; }, limit() { return q; },
        maybeSingle() { return q; },
        insert(b) { op='insert'; body=b; return q; }, update(b) { op='update'; body=b; return q; },
        then(resolve, reject) {
          calls.push(table+':'+op);
          if (op !== 'select') { writes.push({table,op,body}); return Promise.resolve({data:null,error:null}).then(resolve,reject); }
          let data;
          if (table === 'delivery_receipts') {
            if (sweep && !receiptId && !readError) return Promise.resolve({data:[{id:'bad-receipt'},{id:'good-receipt'}],error:null}).then(resolve,reject);
            if (readError || receiptId === 'bad-receipt') return Promise.resolve({data:null,error:{message:'read failed'}}).then(resolve,reject);
            data={status:'submitted',is_fixture:fixture,supplier:'Synthetic Supplier',department:'Grocer',submitted_lines:[{description:'Synthetic item'}]};
          } else if (table === 'app_config') data={value:'dry_run'};
          else if (table === 'new_stock_lines') { lineReads++; data=[{id:1,line_no:1,status:'known',decision:{action:'known'}}]; }
          else data=[];
          return Promise.resolve({data,error:null}).then(resolve,reject);
        }
      };
      return q;
    }
  };
  const ctx = vm.createContext({createClient:()=>SB,Deno:{env:{get:k=>k==='POPPIES_INVOICE_HOOK_KEY'?'synthetic-hook':k==='ANTHROPIC_API_KEY'?'synthetic-ai':'synthetic'},serve:h=>{handler=h}},
    Request,Response,Headers,Date,Uint8Array,btoa,fetch:async()=>{throw new Error('Unexpected external API call');}});
  vm.runInContext(source,ctx);
  return {calls,writes,raw:async(headers,body)=>handler(new Request('https://example.invalid/setup',{method:'POST',headers:{'content-type':'application/json',...headers},body:JSON.stringify(body)})),request:async(body,key='synthetic-hook',method='POST')=>handler(new Request('https://example.invalid/setup',{method,headers:{'x-poppies-key':key,'content-type':'application/json'},...(method==='POST'?{body:JSON.stringify(body)}:{})}))};
}
test('setup rejects missing hook credentials without database calls',async()=>{
  const a=app(),r=await a.request({selfcheck:true},''); assert.equal(r.status,401); assert.deepEqual(a.calls,[]);
});
test('setup rejects GET without database calls',async()=>{
  const a=app(),r=await a.request(null,'synthetic-hook','GET'); assert.equal(r.status,405); assert.deepEqual(a.calls,[]);
});
test('read-only setup selfcheck reaches restricted RPC and mode without writes',async()=>{
  const a=app(),r=await a.request({selfcheck:true}); assert.deepEqual(await r.json(),{ok:true,premap:'reachable'}); assert.deepEqual(a.writes,[]);
});
test('premap permission failure stops before AI or apply, and logs failure',async()=>{
  const a=app({preError:true}),r=await a.request({receipt_id:'synthetic-receipt'}); assert.equal(r.status,500);
  assert.ok(!a.calls.includes('new_stock_apply')); assert.ok(a.writes.some(w=>w.table==='engine_runs'&&w.body.steps_failed===1));
});
test('receipt read failure stops before premap, AI or apply',async()=>{
  const a=app({readError:true}),r=await a.request({receipt_id:'synthetic-receipt'}); assert.equal(r.status,500); assert.ok(!a.calls.includes('new_stock_premap'));
});
test('mapped receipt bypasses AI and apply and summarizes known lines',async()=>{
  const a=app(),r=await a.request({receipt_id:'synthetic-receipt'}); assert.equal(r.status,200);
  const b=await r.json(); assert.equal(b.setup_status,'empty'); assert.deepEqual(b.counts,{known:1}); assert.ok(!a.calls.includes('new_stock_apply'));
});
test('fixture receipt never enters setup or writes',async()=>{
  const a=app({fixture:true}),r=await a.request({receipt_id:'synthetic-receipt'}); assert.deepEqual(await r.json(),{skipped:'fixture'}); assert.deepEqual(a.writes,[]);
});

test('sweep database failure returns 500 rather than success',async()=>{
  const a=app({readError:true}),r=await a.request({sweep:true}); assert.equal(r.status,500);
  assert.ok(a.writes.some(w=>w.table==='engine_runs'&&w.body.steps_failed===1));
});
test('sweep isolates a failed receipt and processes the next receipt',async()=>{
  const a=app({sweep:true}),r=await a.request({sweep:true}); assert.equal(r.status,200);
  const b=await r.json(); assert.equal(b.swept.length,2);
  assert.equal(b.swept[0].receipt,'bad-receipt'); assert.match(b.swept[0].error,/read failed/);
  assert.equal(b.swept[1].receipt,'good-receipt'); assert.equal(b.swept[1].setup_status,'empty');
});

// v8 (10 Dec 2026): the cron's Vault key may run the sweep and nothing else
test('sweep key runs the sweep',async()=>{
  const a=app({sweep:true}),r=await a.raw({'x-poppies-sweep-key':'S'.repeat(64)},{sweep:true});
  assert.equal(r.status,200); assert.ok(a.calls.includes('new_stock_sweep_key_ok'));
});
test('sweep key cannot run anything but the sweep',async()=>{
  for (const body of [{receipt_id:'synthetic-receipt'},{selfcheck:true},{line_id:1,josh_price:5},{sweep:true,receipt_id:'x'}]) {
    const a=app(),r=await a.raw({'x-poppies-sweep-key':'S'.repeat(64)},body);
    assert.equal(r.status,401); assert.ok(!a.calls.includes('delivery_receipts:select'));
  }
});
test('wrong sweep key is refused without reading receipts',async()=>{
  const a=app({sweep:true}),r=await a.raw({'x-poppies-sweep-key':'T'.repeat(64)},{sweep:true});
  assert.equal(r.status,401); assert.ok(!a.calls.includes('delivery_receipts:select'));
});
test('a short sweep key is refused before the database',async()=>{
  const a=app({sweep:true}),r=await a.raw({'x-poppies-sweep-key':'short'},{sweep:true});
  assert.equal(r.status,401); assert.deepEqual(a.calls,[]);
});
test('set-up copies the receipt status onto its count jobs',async()=>{
  const a=app(),r=await a.request({receipt_id:'synthetic-receipt'}); assert.equal(r.status,200);
  assert.ok(a.calls.includes('delivery_tasks:select'));
});
test('prompt asks for the specific doubt',()=>{
  const src=readFileSync(new URL('../supabase/functions/new-stock-setup/index.ts', import.meta.url),'utf8');
  assert.match(src,/doubt: \{ type: \["string", "null"\], enum: \["product", "tile"/);
  assert.match(src,/existing_items: cands/);
  assert.match(src,/Everything from Biodynamic is organic/);
});
