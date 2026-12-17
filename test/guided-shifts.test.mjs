// Guided shifts. No live data or writes.
// Synthetic data.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
function page() {
  const elements = new Map();
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: '', style: {}, dataset: {} }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : null), setItem() {}, removeItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, querySelectorAll: () => [], addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'x' }, fetch: async () => ({ ok: true, status: 200, json: async () => ({}) }),
  });
  vm.runInContext(script, ctx);
  return { run: s => vm.runInContext(s, ctx), bar: () => el('dlv-bar').innerHTML };
}
test('guide skips closed lines, separates roles and escapes names',()=>{
  const p=page();
  const next=p.run(`nextGuide({tasks:[{id:2,kind:"hold",status:"open"},
    {id:3,kind:"tag",status:"done"},{id:4,kind:"count",status:"open",info:{description:"<bread>"}}]})`);
  assert.match(next,/job-4/);
  assert.match(next,/1 job left/);
  assert.match(next,/&lt;bread&gt;/);
  assert.match(p.run('nextGuide({lines:[{unmatched_id:1,status:"with_josh"},{unmatched_id:2,status:"open"}]},true)'),/job-2/);
});
test('gross margins use backend percentages only for owner price-only work',()=>{
  const p=page();
  p.run('var t={status:"open",info:{origin:"packaged",issue:"price",old:6,new:7,cogs_now:60,cogs_new:51.4}}');
  assert.equal(p.run('marginImpact(t)'),'');
  assert.match(p.run('DLV.owner=true; marginImpact(t)'),/40.0%.*48.6%/);
  for(const issue of ['mixed_lines','box_size','supplier_change','price_and_stock'])
    assert.equal(p.run('t.info.issue="'+issue+'";marginImpact(t)'),'');
  assert.equal(p.run('t.info.issue="price";t.info.cogs_now=null; marginImpact(t)'),'');
});
test('booked history requires exact stock id and both owner checks for cost',()=>{
  const p=page();
  p.run('var invoice={owner:true,stock_item_id:5,deliveries:[{unit_price_ex_gst:9}]}');
  const read='bookedRows(invoice,{stock_item_id:5})';
  assert.equal(p.run(read).length,1);
  assert.equal(p.run("bookedRows(invoice,{stock_item_id:6})").length,0);
  assert.doesNotMatch(p.run(read)[0],/GST/);
  assert.match(p.run('OWNER_OK=true;'+read)[0],/GST/);
  assert.doesNotMatch(p.run('invoice.owner=false;'+read)[0],/GST/);
});
test('markdown check never offered for expired, today, distant or non-grocery notes',()=>{
  const p=page();
  p.run('var n={id:5,kind:"use_soon",department:"Grocer"}');
  for(const d of [-1,0,3,4]) assert.equal(p.run('n.use_by=melDate('+d+');reviewControl(n)'),'');
  assert.match(p.run('n.use_by=melDate(2);reviewControl(n)'),/recordReview/);
  assert.equal(p.run('n.department="Garden";reviewControl(n)'),'');
});
test('stale refresh cannot redraw over an intervening form',async()=>{
  const p=page();
  assert.equal(await p.run(`(async()=>{
    let called=false;deliveryScreen=()=>called=true;
    fetchDeliveries=async()=>{VIEW++;return true};
    await refreshDelivery();return called;
  })()`),false);
});
test('questions are distinct from heads-ups and product names render as plain text',()=>{
  const p=page();
  assert.equal(p.run('isQuestion({kind:"heads_up",body:"Ask Josh: Stock"})'),false);
  assert.equal(p.run('isQuestion({kind:"unfinished",body:"Ask Josh: Stock"})'),true);
  assert.match(p.run('NOTES.staff=["Sam"]; askJosh("<item>"); document.getElementById("app").innerHTML'),/&lt;item&gt;/);
});

test('a check cannot roll past Melbourne midnight while the form is open',async()=>{
  const p=page();
  assert.equal(await p.run(`(async()=>{
    let sent=false, message="";
    api=()=>{sent=true};
    await saveReview({review:{day:melDate(-1)},body:"1 left"},"Sam",m=>message=m);
    return !sent && message.includes("day changed");
  })()`),true);
});
test('another iPad already checked, replay recovers attribution without a second note',async()=>{
  const p=page();
  const result=await p.run(`(async()=>{
    const calls=[], f=NOTEF={op:"same-id",review:{id:19,day:melDate(0)},body:"3 left"};
    homeScreen=()=>{};
    api=async(path,o)=>{
      calls.push([path,JSON.parse(o.body).op_id]);
      return calls.length===1?{ok:false,status:503,body:{}}:
        {ok:true,body:{ok:true,already_checked:true,note:{checked_today:{by:"Sam"}}}};
    };
    await saveReview(f,"Alex",()=>{});
    await saveReview(f,"Alex",()=>{});
    return JSON.stringify([calls,NOTE_FLASH]);
  })()`);
  assert.deepEqual(JSON.parse(result),[[["/notes/19/check","same-id"],["/notes/19/check","same-id"]],"Already checked by Sam."]);
});
test('age uses server Melbourne days only, ignoring invoice dates and closed jobs',()=>{
  const p=page();
  assert.equal(p.run('jobAge({invoice_date:"2020-01-01"})'),null);
  assert.equal(p.run('carried({status:"open",age_days:2})'),true);
  assert.equal(p.run('carried({status:"done",age_days:20})'),false);
  assert.equal(p.run('jobAge({created_at:melDate(-9)+"T14:30:00Z"})'),null);
});
test('checked use-by never suppresses a same-day warning and escapes staff text',()=>{
  const p=page();
  p.run('var checked={kind:"use_soon",department:"Grocer",use_by:melDate(0),checked_today:{by:"Sam",text:"<tag>"}}');
  assert.match(p.run('dateAction(checked)'),/Use by today/);
  assert.match(p.run('reviewControl(checked)'),/&lt;tag&gt;/);
  assert.doesNotMatch(p.run('reviewControl(checked)'),/recordReview/);
});

test('unfinished stock entries survive cancelled tab exits and idle checks',()=>{
  for(const mode of ['low-entry','waste-entry']){
    const p=page();
    p.run(`SCREEN="${mode}";TAB="stock";LOWF=wasteSession={dirty:true};var prompts=0;confirm=()=>{prompts++;return false};`);
    assert.equal(p.run('editingShift()'),true);
    assert.equal(p.run("goTab('today')"),false);
    assert.equal(p.run("TAB"),'stock');
    assert.equal(p.run('stockBack();prompts'),2);
    assert.equal(p.run('SCREEN'),mode);
    assert.equal(p.run('stockDraft().pending=true;goTab("find")'),false);
    assert.equal(p.run('prompts'),2);
    assert.equal(p.run('stockDraft().pending=false;confirm=()=>true;allowStockExit()'),true);
    assert.equal(p.run('stockDraft()'),null);
  }
});
test('no exit prompt for a blank form and uncertain retries keep the reference',()=>{
  const p=page();
  assert.equal(p.run('SCREEN="waste-entry";wasteSession={};editingShift()'),false);
  assert.equal(p.run('wasteSession.payload={op:"saved-reference"};confirm=()=>false;allowStockExit()'),false);
  assert.equal(p.run('wasteSession.payload.op'),'saved-reference');
});
test('Today picks due dates first, then older staff jobs, never practice or owner holds',()=>{
  const p=page();
  const ids=p.run(`var make=(source_id,age_days,kind="count",practice=false)=>({source_id,practice,supplier:source_id,tasks:[{id:age_days,age_days,kind,status:"open"}]});
    var cards=deliveryQueue([make('P',15,'tag',true),make('Owner',10,'hold'),make('Recent',1),make('Old',7)]);
    cards.map(x=>x.source_id)`);
  assert.deepEqual([...ids],['Old','Recent','P']);
  assert.equal(p.run(`NOTES.open=[{id:42,item:"Rice",use_by:melDate(0)}];nextShiftJob({dates:[42],open:cards}).title`),'Check use-by · Rice');
  assert.equal(p.run(`NOTES.open[0].use_by=melDate(2);nextShiftJob({dates:[42],open:cards}).title`),'Overdue · Old');
  assert.equal(p.run(`nextShiftJob({open:[make('Recent',1)]}).title`),'Start next delivery · Recent');
  assert.equal(p.run('nextShiftJob({open:cards.slice(-1)})'),undefined);
  assert.match(p.run('nextGuide({tasks:[...make("X",1,"tag").tasks,...make("Y",6).tasks]})'),/job-6/);
});
test('Today never starts an old job while updating, or after leaving Today',()=>{
  const p=page();
  p.run(`var opened=0; deliveryScreen=()=>opened++; workState={view:VIEW,open:[{source_id:"abc",supplier:"<script>"}]};
    document.getElementById("today-upd").innerHTML="Updating";startShiftJob()`);
  assert.equal(p.run('opened'),0);
  p.run('document.getElementById("today-upd").innerHTML="";workUpdate("labels",1)');
  assert.match(p.run('document.getElementById("shift-next").innerHTML'),/&lt;script&gt;/);
  assert.equal(p.run('startShiftJob();VIEW++;startShiftJob();opened'),1);
});
test('use-by opens a wastage draft with a product, never a presumed waste quantity',()=>{
  const p=page();
  const a=p.run(`var draft;wasteScreen=(msg,review,preset)=>{draft=preset};NOTES.open=[{id:12,item:"Rice",department:"Grocer",kind:"use_soon",use_by:melDate(0),qty:6,stock_item_id:134}];wasteFromNote(12);draft`);
  assert.equal(a.stock_item_id,134);assert.equal(a.qty,undefined);
  assert.match(p.run('noteCard(NOTES.open[0],false)'),/wasteFromNote\(12\)/);
  assert.doesNotMatch(p.run('noteCard(NOTES.open[0],true)'),/wasteFromNote/);
  assert.doesNotMatch(p.run('NOTES.open[0].use_by=melDate(1);noteCard(NOTES.open[0],false)'),/wasteFromNote/);
});
test('waste stepper preserves decimals, refuses invalid values and avoids negatives',()=>{
  const p=page();
  assert.equal(p.run('wasteSession={};var field=document.getElementById("waste-qty");field.value="0,2";wasteStep(1);field.value'),'1.2');
  assert.equal(p.run('wasteStep(-1);wasteStep(-1);field.value'),'0.2');
  assert.equal(p.run('field.focus=()=>{};field.value="bad";wasteStep(1);field.value'),'bad');
  assert.equal(p.run('field.value="1";wasteStep(-1);field.value'),'');
});
test('delivery help never completes a task or includes owner holds',()=>{
  const p=page();
  const html=p.run(`DLV.cards=[{source_id:"abc",supplier:"Milk",tasks:[{id:1,kind:"tag",status:"open",info:{name:"<Rice>"}},{id:2,kind:"hold",status:"open",info:{name:"Sensitive"}}]}];deliveryHelp("abc");document.getElementById('app').innerHTML`);
  assert.match(html,/askJosh/);assert.match(html,/&lt;Rice&gt;/);
  assert.doesNotMatch(html,/Sensitive|tickTag|saveCount/);
});
test('selecting a product for wastage rechecks the mapping and never auto-submits',async()=>{
  const p=page();
  await p.run(`var paths=[];document.getElementById('waste-results').isConnected=true;api=async path=>{paths.push(path);return {ok:true,body:path==="/wastage"?{entries:[],staff:["Sam"],owner:false}:{target:{unit:"each",balance:4,variation:"fixture"}}}};
    wasteScreen("",false,{name:"Rice",department:"Grocer",stock_item_id:12,fromDate:"2026-12-15"})`);
  assert.deepEqual([...p.run('paths')],['/wastage','/wastage?item=12']);
  assert.equal(p.run('document.getElementById("waste-item").value'),'Rice');
  assert.equal(p.run('document.getElementById("waste-qty").value'),'');
  assert.equal(p.run('wasteSession.target.balance'),4);
  assert.equal(p.run('stockDirty()'),false);
  assert.equal(p.run('wasteStep(1);stockDirty()'),true);
});
test('late stock lookup cannot attach a previous product to edited wastage',async()=>{
  const p=page();
  p.run(`var finishLookup;api=()=>new Promise(r=>finishLookup=r);wasteSession={seq:0,results:[{stock_item_id:10,name:"Rice",department:"Grocer"}]};
    var msg=document.getElementById('waste-results');msg.isConnected=true;var pendingPick=wastePick(0);wasteSearch("Beans")`);
  await p.run('finishLookup({ok:true,body:{target:{balance:6}}});pendingPick');
  assert.equal(p.run('wasteSession.target'),null);
  assert.equal(p.run('wasteSession.item'),null);
  assert.equal(p.run('document.getElementById("waste-save").disabled'),false);
});
test('a single date action or resumed job appears once on Today',()=>{
  const p=page();
  p.run(`workState={view:VIEW};NOTES.open=[{id:21,item:"Loaf",use_by:melDate(0)}];workUpdate("dates",[21]);`);
  assert.match(p.run('document.getElementById("shift-next").innerHTML'),/Loaf/);
  assert.doesNotMatch(p.run('document.getElementById("work-summary").innerHTML'),/Check dates/);
  p.run('workUpdate("dates",[]);workUpdate("resume",{supplier:"Example"})');
  assert.match(p.run('document.getElementById("shift-next").innerHTML'),/Resume/);
  assert.doesNotMatch(p.run('document.getElementById("work-summary").innerHTML'),/Resume/);
});

test('changing supplier never reuses another supplier’s pages or retry reference',()=>{
  const p=page();
  p.run('S={dept:"Grocer",supplier:"A",photos:["old"],op:"prior",uncertain:true};confirm=()=>false;chooseSupplier("B")');
  assert.equal(p.run('S.supplier'),"A");
  assert.equal(p.run('S.photos[0]'),"old");
  p.run('chooseSupplier("A")');
  assert.equal(p.run('S.op'),"prior");
  p.run('confirm=()=>true;chooseSupplier("B")');
  assert.equal(p.run('S.supplier'),"B");
  assert.equal(p.run('S.photos.length'),0);
  assert.equal(p.run('S.op'),null);
});
test('receipt warning uses recent supplier matches from all departments and escapes invoice numbers',()=>{
  const p=page();
  const html=p.run(`RD.checked=Date.now();RD.dept="Garden";RD.recent=[
    {date:"2026-12-15",supplier:"Wild & Co",invoice_number:"<001>",kind:"invoice",depts:["Grocer"]},
    {date:"2026-12-15",supplier:"Wild",invoice_number:"wrong"}];receiptMatches("Wild & Co")`);
  assert.match(html,/&lt;001&gt;/);
  assert.doesNotMatch(html,/wrong/);
  assert.match(p.run('RD.checked=0;receiptMatches("Wild")'),/haven’t been verified/);
});
test('preparing a photo blocks sending and protects the previous pages on failure',async()=>{
  const p=page();
  p.run('S={supplier:"A",photos:["a"],op:"same",uncertain:true};photoScreen();var fail;shrink=()=>new Promise((_,reject)=>fail=reject);var busy=addPhotos(["b"])');
  assert.equal(p.run('document.getElementById("send").disabled'),true);
  assert.equal(p.run('removePage(0);S.photos.length'),1);
  await p.run('fail(new Error("bad photo"));busy');
  assert.equal(p.run('S.op'),"same");
  assert.equal(p.run('document.getElementById("send").disabled'),false);
  assert.match(p.run('document.getElementById("pmsg").textContent'),/Earlier pages/);
});
test('in-flight uploads cannot be edited or resent and a timeout keeps the retry reference',async()=>{
  const p=page();
  p.run(`S={supplier:"A",photos:["data:image/png;base64,AA"],op:"same"};photoScreen();
    var calls=0,done;api=()=>{calls++;return new Promise(r=>done=r)};var pending=sendPhotos();
    removePage(0);chooseSupplier("B");sendPhotos();homeScreen();`);
  assert.equal(p.run("calls"),1);
  assert.equal(p.run('S.supplier'),"A");
  assert.equal(p.run('S.photos.length'),1);
  await p.run('done({ok:false,status:0,body:{}});pending');
  assert.equal(p.run('S.uncertain'),true);
  assert.equal(p.run('S.op'),"same");
  assert.equal(p.run('document.getElementById("send").disabled'),false);
});
test('product detail keeps price candidates separate and passes only the chosen ID to a date note',async()=>{
  const p=page();
  await p.run(`productScreen();document.getElementById("history-q").value="Rice";var paths=[];
    api=async path=>{paths.push(path);return {ok:true,body:path==="/prices/all"?{ok:true,rows:[{i:"Rice other size",d:"Grocer",p:55}]}:
      path.startsWith("/order-items/")?[{name:"Rice",stock_item_id:2,department:"Grocer",open_request:{status:"on_order"}}]:
      path.startsWith("/wastage")?{target:{balance:4,unit:"bag"}}:{stock_item_id:2,deliveries:[],shelf_changes:[]}}};
    searchHistory()`);
  assert.match(p.run('document.getElementById("history-prices").innerHTML'),/Rice other size/);
  await p.run('productDetail(0)');
  assert.equal(p.run('document.getElementById("history-prices").hidden'),true);
  assert.match(p.run('document.getElementById("history-list").innerHTML'),/On order/);
  assert.doesNotMatch(p.run('document.getElementById("history-list").innerHTML'),/Rice other size/);
  assert.match(p.run('document.getElementById("product-balance").textContent'),/4 on hand \(bag\)/);
  assert.equal(p.run('drawNoteForm=()=>{};historyUseBy();NOTEF.item.stock_item_id'),2);
  assert.equal(p.run('NOTEF.qty'),"");
  assert.equal(p.run('NOTEF.useBy'),"");
});
test('barcode search skips fuzzy shelf prices and late counts cannot overwrite another screen',async()=>{
  const p=page();
  await p.run(`productScreen();document.getElementById("history-q").value="12345678";var paths=[],resolveStock;
    api=async path=>{paths.push(path);if(path.startsWith("/wastage")) return new Promise(r=>resolveStock=r);
    return {ok:true,body:path.startsWith("/order-items/")?[{name:"Pasta",stock_item_id:2,department:"Grocer"}]:{stock_item_id:2,deliveries:[],shelf_changes:[]}}};
    searchHistory()`);
  assert.equal(p.run('paths.includes("/prices/all")'),false);
  await p.run('productDetail(0)');
  await p.run('renderProducts(productRun);resolveStock({ok:true,body:{target:{balance:8,unit:"pack"}}});Promise.resolve()');
  assert.doesNotMatch(p.run('document.getElementById("product-balance").textContent'),/8 recorded/);
  assert.match(p.run('document.getElementById("history-list").innerHTML'),/Pasta/);
});
test('a failed camera conversion releases its object URL and returns control to staff',async()=>{
  const p=page();
  await p.run(`var released=0;
    URL={createObjectURL:()=>"photo",revokeObjectURL:()=>released++};
    Image=class {set src(v){this.width=20;this.height=30;this.onload()}};
    document.createElement=()=>({getContext:()=>null});
    S={supplier:"A",photos:[]};photoScreen();addPhotos(["picture"])`);
  assert.equal(p.run("released"),1);
  assert.equal(p.run("S.preparing"),false);
  assert.equal(p.run("document.getElementById('paper-camera').disabled"),false);
  assert.equal(p.run("document.getElementById('send').disabled"),true);
});
test('cancelling discard keeps a waiting invoice draft intact',()=>{
  const p=page();
  p.run('DRAFT={supplier:"A",photos:["page"]};confirm=()=>false;discardDraft()');
  assert.equal(p.run('DRAFT.photos[0]'),'page');
});
test('wastage from a café or garden use-by note selects the matching wastage department',()=>{
  const p=page();
  assert.equal(p.run('wasteDept("Cafe")'),'Café');
  assert.equal(p.run('wasteDept("Garden")'),'Nursery');
  assert.equal(p.run('wasteDept("Gift Store")'),'Gift');
  assert.equal(p.run('wasteDept("Grocer")'),'Grocer');
  assert.equal(p.run('wasteDept(null)'),'');
});
test('running low from Find ignores a request already closed on this device',()=>{
  const p=page();
  p.run('var picked;lowPick=i=>{picked=LOW.results[i]};productRun={view:VIEW,item:{stock_item_id:3,name:"Oats",department:"Grocer",open_request:{id:8,status:"open"}}};CLOSED.add(8);historyLow()');
  assert.equal(p.run('picked.open_request'),null);
});
test('Back restores the selected Find result for both stock forms and refreshes detail',async()=>{
  for(const mode of ['low-entry','waste-entry']){
    const p=page();
    await p.run(`TAB='find';SCREEN='${mode}';var rice={name:"Rice",stock_item_id:4};productRun={view:VIEW,item:rice,items:[{},rice]};
      document.getElementById('history-q').value="ric";
      LOWF=wasteSession={back:productOrigin(rice)};var calls=[];
      api=async path=>{calls.push(path);return {ok:true,body:{stock_item_id:4,deliveries:[],shelf_changes:[]}}};stockBack()`);
    assert.equal(p.run('productRun.item.stock_item_id'),4);
    assert.equal(p.run('document.getElementById("tab-find").className'),'on');
    assert.equal(p.run('document.getElementById("tab-today").className'),'');
    assert.equal(p.run('document.getElementById("history-q").value'),'ric');
    assert.deepEqual([...p.run('calls')],['/product-history/4']);
  }
});
test('receiving progress begins with the supplier and multiple dates use one Today action',()=>{
  const p=page();
  assert.match(p.run('receiptStep(1,"Choose supplier")'),/Step 1 of 3/);
  p.run('workState={view:VIEW};NOTES.open=[{id:21,item:"Loaf",use_by:melDate(0)}];workUpdate("dates",[21,22]);');
  assert.match(p.run('document.getElementById("shift-next").innerHTML'),/Loaf \+ 1 more/);
  assert.doesNotMatch(p.run('document.getElementById("work-summary").innerHTML'),/Check dates/);
});
