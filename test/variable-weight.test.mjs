import test from "node:test"
import assert from "node:assert/strict"
import {createHash} from "node:crypto"
import {label,ean,command,matrix} from "../weighted-scanner.mjs"
import {openWeights} from "../variable-weight.mjs"
async function checks(assert,ean,command,matrix,label,openWeights,confirm){
const codes=['00003','00005','00022','00350','00389','01024','01060','01216','01260','01261']
const keys=[...codes,'00200']
assert(matrix(keys).length===104)
assert(matrix([...keys,"00201"]).length===120)
assert(command(keys).slice(0,-1)===command(keys,true).slice(0,-1))
assert(command(keys).endsWith('!')&&command(keys,true).endsWith('.'))
function rejects(fn,reason){try{fn()}catch(e){assert(!reason||e.message.includes(reason));return}throw Error('unexpected acceptance')}
rejects(()=>matrix([...codes,'37400']))
rejects(()=>matrix([...codes,'00005']))
rejects(()=>matrix([...keys,'00201','00202','00203','00204']))
for(const sku of keys){
  for(let i=0;i<100000;i++){
    const tail=sku+String(i).padStart(5,'0')
    assert((+ean('29'+tail)[12]+3)%10===+ean('02'+tail)[12])
  }
}
for(const [code,grams,rate] of [
 ['2900003022963',295,7782],['2900003023359',300,7782],['2900005016243',305,5325],
 ['2900022018411',495,3719],['2901260021416',530,4039],['2901261018316',430,4259],
 ['2901060016827',435,3868],['2901216012918',353,3658],['2900350012808',220,5818],
 ['2900389019823',288,6881],['2900389018789',273,6881],['2901024015866',405,3917],
 ['2901024015477',395,3917],['2937400012136',592,2049],['2937400013034',636,2049],
 ['2900200027785',500,5555]]){
 if(['2901060016827','2900389018789'].includes(code))rejects(()=>label(code,grams,rate),'cent')
 else assert(label(code,grams,rate).converted===ean('02'+code.slice(2,-1)))
}
rejects(()=>label('2900003022964',295,7782))
rejects(()=>label('2900003022963',295,7900))
rejects(()=>label('0200003022966',295,7782))
let els={},calls=[]
const root={isConnected:true,querySelectorAll(){return []},querySelector(q){return els[q.slice(4)]},
 set innerHTML(h){els={};for(const [,id] of h.matchAll(/id="vw-([^"]+)"/g))els[id]={getContext(){return {fillRect(){}}}}}}
const rows=[...codes,'37400'].map(sku=>({sku,name:"Product",rate:1500}))
const call=async(action,input)=>{
 calls.push(action)
 if(action==="list")return {rows}
 if(action==="photo")return {code:"2900200027785",name:"Loin",grams:500,rate:5555,total:2778}
 if(action==="preview")return {base:rows.map(x=>x.sku).sort(),op:"abc",cost:4273,oldSku:"200",name:"Loin"}
 assert(input.op==="abc")
 if(action==="approve")return {pending:true}
 if(action==="finish"){rows.push({sku:"00200",rate:5555});return {done:true}}
 throw Error(action)
}
await openWeights({root,call,active:()=>true,shrink:async()=>"",esc:String})
els.add.onclick()
els.file.files=[{}];await els.file.onchange()
els.total.value="25.00";await els.preview.onclick()
assert(calls.join()==="list,photo")
els.total.value="27.78";await els.preview.onclick();await els.apply.onclick()
assert(calls.at(-1)==="preview")
confirm.approved=true
await Promise.all([els.apply.onclick(),els.apply.onclick()])
assert(calls.slice(-3).join()==="approve,finish,list")
assert(els.save)
await els.save.onclick()
assert(els.done)
}
test("reference scanner code",()=>{
 const codes=['00003','00005','00022','00350','00389','01024','01060','01216','01260','01261']
 assert.equal(createHash('sha256').update(JSON.stringify(matrix(codes))).digest('hex'),'52666c1583e55f471fb2db65e2b7ef8e771e5b6ee45e8a54d0845601d523ecde')
})
test("SKU set, prices, photo review, confirmation, duplicate tap and programming",async()=>{
 const consent=()=>consent.approved
 globalThis.confirm=consent
 try{await checks(assert,ean,command,matrix,label,openWeights,consent)}
 finally{delete globalThis.confirm}
})
