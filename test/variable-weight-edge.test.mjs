import test from "node:test"
import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import {stripTypeScriptTypes} from "node:module"
const read=p=>readFileSync(new URL("../supabase/functions/"+p,import.meta.url),"utf8")
test("owner isolation, photo and RPC scope",async()=>{
  const owner="a".repeat(48), device="b".repeat(48)
  let handler,queries=0,photos=0
  const auth=read("owner-setup-reply/auth.ts").replace(/^export /gm,"")
  const edge=read("variable-weight/index.ts").replace(/^import .*$/gm,"")
  const sb={
    from:()=>({select:()=>({eq:(_,k)=>({maybeSingle:async()=>({data:{value:k==="delivery_owner_key"?owner:device}})})})}),
    rpc:async()=>{queries++;return {data:{rows:[]}}}
  }
  const mockPhoto=async()=>{photos++;return Response.json({content:[{text:'{"code":"2900200027785","grams":500,"rate":5555,"total":2778,"name":"Loin"}'}]})}
  new Function("Deno","createClient","fetch",stripTypeScriptTypes(auth+"\n"+edge))(
    {env:{get:()=>""},serve:h=>handler=h},()=>sb,mockPhoto)
  const post=(action,key,input={})=>handler(new Request("https://example.invalid",{method:"POST",headers:{"x-owner-key":key,"x-device-key":device},body:JSON.stringify({action,input})}))
  assert.equal((await post("approve",device)).status,403)
  assert.equal((await post("photo","")).status,403)
  assert.equal((await post("square_api",owner)).status,400)
  assert.equal(queries+photos,0)
  assert.equal((await post("list",owner)).status,200)
  assert.equal(queries,1)
  const photo=await post("photo",owner,{photo:"data:image/jpeg;base64,AQ=="})
  assert.equal((await photo.json()).grams,500)
  assert.equal(photos,1)
})
