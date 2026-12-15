import { test } from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';
const scripts=[...readFileSync(new URL('../index.html',import.meta.url),'utf8').matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m=>m[1]);
function panel(){
  const els=new Map(),requests=[],timers=new Map();
  const el=id=>{
    if(!els.has(id)) els.set(id,{value:'',innerHTML:'',className:'',textContent:'',style:{},dataset:{},
      classList:{add(){},remove(){},toggle(){}},focus(){},querySelector:s=>s==='#notes-head',querySelectorAll:()=>[]});
    return els.get(id);
  };
  const ctx=vm.createContext({
    location:{hash:'',pathname:'/'},history:{replaceState(){}},navigator:{}, window:{scrollTo(){}},
    localStorage:{getItem:k=>({pd_key:'d'.repeat(48),pd_help:'on'})[k]||null,setItem(){},removeItem(){}},
    document:{getElementById:el,querySelector:()=>null,querySelectorAll:()=>[],addEventListener(){},createElement:()=>el('new'),head:{appendChild(){}},body:{appendChild(){}}},
    setTimeout:(f,ms)=>{timers.set(ms,f);return ms},clearTimeout:ms=>timers.delete(ms),setInterval(){},clearInterval(){},
    fetch:async()=>({ok:true,status:200,json:async()=>({})})
  });
  const run=s=>vm.runInContext(s,ctx);
  scripts.forEach(run);
  ctx.fetch=(url,init)=>new Promise(resolve=>requests.push({url,data:JSON.parse(init.body),finish:(b,ok=true)=>resolve({ok,json:async()=>b})}));
  run('HELP_PILOT.id="fixture";HELP_PILOT.until=Date.now()+600000;helpOpen()');
  const ask=q=>{el('help-q').value=q;return run('helpSend()')};
  return {run,requests,el,ask,timers};
}
test('reset during fetch isolates the next staff member, even during a second request',async()=>{
  const {run,ask,requests}=panel();
  const a=ask('old');run('helpReset(true)');const b=ask('new');
  requests[0].finish({ok:true,answer:'old answer',offer_josh:true});
  await a;assert.equal(run('HELP.pending'),true);
  requests[1].finish({ok:true,answer:'new answer'});await b;
  assert.equal(run('HELP.msgs.map(m=>m.text).join("/")'),'new/new answer');
  assert.equal(run('HELP.offer'),false);
});
test('idle clears an open panel and its pending response without another click',async()=>{
  const {run,ask,requests,timers,el}=panel();
  const a=ask('sensitive');timers.get(600000)();
  requests[0].finish({},false);await a;
  assert.equal(el('help-q').value,'');assert.equal(run('HELP.offer'),false);
  assert.doesNotMatch(el('help-log').innerHTML,/sensitive/);
});
test('long chats trim in pairs and do not carry a stale offer to a new answer',async()=>{
  const {run,ask,requests}=panel();
  for(let i=0;i<9;i++){
    const p=ask('question '+i),r=requests[i];
    assert.ok(r.data.messages.length<=11);
    r.data.messages.forEach((m,j)=>assert.equal(m.role,j%2?'assistant':'user'));
    r.finish({ok:true,answer:'reply',offer_josh:i===0});await p;
  }
  assert.equal(run('HELP.offer'),false);
});
test('failed request preserves newer typing and hands off the original question only on a safe page',async()=>{
  const {run,ask,requests,el}=panel();
  const a=ask('🥕'.repeat(370));el('help-q').value='new draft';
  requests[0].finish({error:'unavailable'},false);await a;
  assert.equal(el('help-q').value,'new draft');
  run('var handed=null;noteForm=f=>handed=f;SCREEN="claim-form";helpToJosh()');
  assert.equal(run('handed'),null);
  run('SCREEN=null;helpToJosh()');
  assert.equal(run('[...("Ask Josh: "+handed.body)].length'),280);
  assert.doesNotMatch(run('handed.body'),/new draft/);assert.equal(requests.length,1);
});
test('unconfirmed wastage uses only local recovery instructions',async()=>{
  const {run,ask,requests,el}=panel();
  run('SCREEN="waste-entry";wasteSession={uncertain:true}');await ask('retry?');
  assert.match(el('help-log').innerHTML,/Only if Retry save/);assert.equal(requests.length,0);
});
test('owner report is gated, excludes chat content and ignores a late response',async()=>{
  const {run,el}=panel();
  run('var n=0;api=async()=>{n++;return {ok:true,body:{topics:[{topic:"labels",questions:3}],question:"private"}}}');
  await run('helpReport()');assert.equal(run('n'),0);
  await run('TAB="josh";OWNER="owner";OWNER_OK=true;helpReport()');
  assert.match(el('app').innerHTML,/labels · 3/);assert.doesNotMatch(el('app').innerHTML,/private/);
  await run('var r=helpReport();VIEW++;document.getElementById("app").innerHTML="elsewhere";r');
  assert.equal(el('app').innerHTML,'elsewhere');
});
test('editing a handover, failed note, retry and confirmed report use one note id and no transcript',async()=>{
  const {run,ask,requests,el}=panel();
  run('NOTES.staff=["Sam"];homeScreen=()=>{}');
  const a=ask('private words');
  requests[0].finish({ok:true,answer:'full explanation',offer_josh:true,summary:'Check label'});await a;
  run('helpToJosh()');
  assert.match(el('app').innerHTML,/shared with staff/);
  assert.equal(requests.length,1);
  el('nf-body').value='Please check this label';
  run('var saved=[];api=async(path,o)=>{saved.push(JSON.parse(o.body));return saved.length===1?{ok:false,status:503,body:{}}:{ok:true,status:200,body:{ok:true}}}');
  await run('noteSave(0)');
  assert.equal(requests.length,1);
  assert.equal(run('saved[0].body'),'Ask Josh: Please check this label');
  await run('noteSave(0)');
  assert.equal(run('saved[0].op_id===saved[1].op_id'),true);
  assert.equal(requests.length,2);
  assert.match(requests[1].url,/help\/escalated$/);
  assert.deepEqual(requests[1].data,{installation:"fixture",chat_id:requests[0].data.chat_id});
  assert.equal(run('HELP.msgs.length'),0);
});
test('a disabled device cannot send, rendered answers are text and owner content stays off the wire',async()=>{
  const {run,ask,requests,el}=panel();
  run('TAB="josh";document.querySelector=()=>({textContent:"owner detail"});document.querySelectorAll=()=>[{offsetParent:{},textContent:"owner detail"}]');
  const p=ask('where are labels?');
  assert.doesNotMatch(JSON.stringify(requests[0].data),/owner detail/);
  requests[0].finish({ok:true,answer:'<b>test</b>'});await p;
  assert.match(el('help-log').innerHTML,/&lt;b&gt;test/);
  run('localStorage.getItem=()=>"off"');await ask('again');assert.equal(requests.length,1);
});
test('flagged contact text stays editable without offering to copy it to Today',async()=>{
  const {ask,requests,el,run}=panel();
  const p=ask('private@example.com');
  requests[0].finish({code:'private',error:'Remove contact details'},false);await p;
  assert.equal(run('HELP.offer'),false);assert.equal(el('help-q').value,'private@example.com');
  assert.equal(el('help-josh').innerHTML,'');
});
test('staff iPads register automatically, desktop, phone and owner devices stay off',()=>{
  const {run}=panel();
  for(const [platform,ua,touch,owner,want] of [['MacIntel','Macintosh',0,false,false],['iPhone','iPhone',5,false,false],['MacIntel','Macintosh',5,false,true],['iPad','iPad',5,false,true],['iPad','iPad',5,true,false]]){
    assert.equal(run('Object.assign(navigator,'+JSON.stringify({userAgent:ua,platform,maxTouchPoints:touch})+');OWNER='+JSON.stringify(owner)+';isStaffIPad()'),want);
  }
});
test('an expired installation cannot ask a question',async()=>{
  const {run,requests,ask}=panel();
  run('HELP_PILOT.until=Date.now()-1000');await ask('test');assert.equal(requests.length,0);assert.equal(run('helpOn()'),false);
});
test('model emphasis renders without allowing markup or links',async()=>{
  const {ask,requests,el}=panel();
  const p=ask('test');
  requests[0].finish({ok:true,answer:'Tap **Retry save**. **<i>**'});await p;
  assert.match(el('help-log').innerHTML,/<strong>Retry save<\/strong>/);
  assert.doesNotMatch(el('help-log').innerHTML,/<i>/);
});
