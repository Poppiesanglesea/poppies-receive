import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import vm from 'node:vm';

const html=readFileSync(new URL('../index.html',import.meta.url),'utf8');
const src=html.slice(html.indexOf('const QUICK_GUIDES ='),html.indexOf('\n}',html.indexOf('function quickGuides('))+2);
function setup(opts={}){
  const calls=[], ids=new Set(opts.ids || ['notes-head']);
  const root={querySelector:q=>q.startsWith('#')?ids.has(q.slice(1)):opts.form,
    querySelectorAll:()=>[{value:opts.search||''}]};
  const ctx=vm.createContext({VIEW:9,SCREEN:null,TAB:'today',S:{photos:[]},CLAIM_PICK:false,
    wasteSession:null,document:{getElementById:id=>id==='app'?root:ids.has(id)?{focus(){calls.push('focus')}}:null},
    editingShift:()=>!!opts.editing,esc:s=>s,quickDismiss:()=>calls.push('close'),
    wasteScreen:()=>calls.push('waste'),calendarScreen:()=>calls.push('calendar'),
    goTab:t=>calls.push(t),jumpTo:t=>calls.push(t),findPick:t=>calls.push(t),...opts});
  vm.runInContext(src,ctx);
  return {calls,run:s=>vm.runInContext(s,ctx)};
}
test('guides are local and relevant to the job even without API access',()=>{
  for(const [opts,first] of [[{},'start'],[{TAB:'deliveries'},'receipt'],[{SCREEN:'claim-form'},'claim'],
    [{SCREEN:'use-by'},'addDate'],[{SCREEN:'low-entry'},'low'],[{TAB:'find'},'product'],
    [{SCREEN:'delivery:1'},'receipt'],[{SCREEN:'waste-entry'},'waste']]){
    const {run,calls}=setup(opts);
    assert.equal(run('quickTopics()[0]'),first);
    assert.match(run('quickGuides()'),/summary/);
    assert.deepEqual(calls,[]);
  }
});
test('a blocked group stays open and price decisions stay with Josh',()=>{
  const {run}=setup();
  assert.match(run('quickGuides()'),/whole group open/);
  assert.match(run('quickGuides()'),/Josh handles price changes/);
  assert.match(run('quickGuides()'),/storeroom/);
  assert.doesNotMatch(run('quickGuides()'),/Show labels/);
  assert.match(setup({ids:['notes-head','labels .label-group']}).run('quickGuides()'),/Show labels/);
});
test('uncertain, pending or restored wastage never invites a new deduction',()=>{
  for(const state of ['uncertain','pending','payload','recovery']){
    const {run}=setup({SCREEN:'waste-entry',wasteSession:{[state]:true}});
    const result=run('quickGuides()');
    assert.match(result,/Only if Retry save is available/);
    assert.doesNotMatch(result,/button|More guides|How do I log/);
  }
});
test('shortcuts recheck unsaved work at click time and reject stale or unknown links',()=>{
  for(const opt of [{editing:true},{CLAIM_PICK:true},{form:true},{search:'carrots'},{S:{sending:true}},
    {S:{preparing:true}},{S:{photos:[1]}},{S:{receipt:1}},{TAB:'josh'},{SCREEN:'claims'},{SCREEN:'note-form'}]){
    const {calls,run}=setup(opt);
    run('quickGo("waste",VIEW)');
    assert.deepEqual(calls,[]);
  }
  const {calls,run}=setup();
  run('quickGo("waste",VIEW-1);quickGo("constructor",VIEW);quickGo("wasteSubmit",VIEW)');
  assert.deepEqual(calls,[]);
  run('quickGuides();S.sending=true;quickGo("waste",VIEW)');
  assert.deepEqual(calls,[]);
});
test('approved destinations only open views, never save',()=>{
  for(const [key,actions] of [['waste',['waste']],['find',['history']],['recent',['deliveries','rd-head']],['low',['stock']],['calendar',['calendar']],['labels',['labels']]]){
    const {run,calls}=setup({ids:['notes-head','labels .label-group']});
    run('quickGo("'+key+'",VIEW)');
    assert.deepEqual(calls,['close',...actions]);
  }
});

test('the Help guide has no steps for the removed Supplier claims buttons', () => {
  const guide = readFileSync(new URL('../supabase/functions/delivery-app/help-guide.ts', import.meta.url), 'utf8');
  assert.doesNotMatch(guide, /Report short or damaged|\*\*Supplier claims\*\*|Save claim/);
  assert.match(guide, /### Short or damaged deliveries[\s\S]*Ask Josh/);
});
