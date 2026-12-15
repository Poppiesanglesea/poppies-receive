// Synthetic Labels to print check for v47 (Square name + shelf price). Every request answered in-page; no network.
//   node labels-square-v47.mjs <checkout-dir> <screenshot-dir>
import { createRequire } from 'module'; import fs from 'fs';
const require = createRequire(import.meta.url); const { chromium } = require('playwright');
const ROOT=process.argv[2], OUT=process.argv[3];
const at=new Date(Date.now()-2*3600e3).toISOString();
const sq=(s,o={})=>({state:s,item:o.n||"Alter Eco Dark Chocolate Sea Salt Organic Fair Trade 80g Bar (Blackout 85%)",variation:o.v??null,price:o.p,per:o.per??null});
let rev=0; const posts=[];
const labelsReady=()=>[
 {receipt_id:"r-photo",kind:"photo",supplier:"Forage Wholefoods Distribution Co",department:"Grocer",at,revision:rev,square:[
   sq("ok",{p:6.95,per:"each"}),{state:"ok",item:"Watermelon Seedless",variation:"Organic",price:4.5,per:"per kg"},sq("no_price",{n:"Mystery Tea"}),sq("archived",{n:"Old Granola 500g"}),sq("inactive",{n:"Seasonal Pudding"}),{state:"not_linked"}]},
 {receipt_id:"r-count",kind:"count",description:"Carrots 10KG box (organic, unwashed, very long description to test wrapping)",department:"Grocer",at,revision:0,square:[{state:"not_found"}]},
 {receipt_id:"r-old",kind:"photo",supplier:"Old server",department:"Gift Store",at,revision:0},
 {receipt_id:"r-empty",kind:"photo",supplier:"Empty",department:"Grocer",at,revision:0,square:[]}];
const handler=async route=>{const req=route.request(),u=new URL(req.url());
 if(u.host==='app.test'){const f=u.pathname==='/'?'index.html':u.pathname.slice(1);return fs.existsSync(ROOT+'/'+f)?route.fulfill({path:ROOT+'/'+f}):route.fulfill({status:404,body:''});}
 if(!u.pathname.includes('/functions/v1/'))return route.fulfill({status:200,body:''});
 const path=u.pathname.replace(/.*\/functions\/v1\/[^/]+/,''),m=req.method(),ok=j=>route.fulfill({json:j});
 if(m==='POST'){const b=JSON.parse(req.postData()||'{}');posts.push({path,b});if(path==='/shift/label'){if(b.revision!==rev)return route.fulfill({status:409,json:{ok:false,stale:true}});rev++;return ok({ok:true,revision:rev});}return ok({ok:true});}
 const lr=labelsReady(); const ready=lr.filter(x=>!(x.receipt_id==="r-photo"&&rev%2===1)); const printed=rev%2===1?[{...lr[0],revision:rev}]:[];
 const shift={labels_ready:ready,labels_printed:printed,counts_done:[],tags_done_today:0};
 const parts={"/notes":{open:[],staff:["Sam"],done_today:[],owner:false},"/deliveries":{owner:false,staff:["Sam"],cards:[]},"/retail-lines":{cards:[]},"/shift":shift};
 if(path==='/today'){const p={};for(const k in parts)p[k]={status:200,body:parts[k]};p[`/calendar?from=${u.searchParams.get('from')}&to=${u.searchParams.get('to')}`]={status:200,body:{notes:[],use_by:[]}};return ok({ok:true,parts:p});}
 if(parts[path])return ok(parts[path]); if(path.startsWith('/calendar'))return ok({notes:[],use_by:[]}); return ok({});};
const b=await chromium.launch(); const res={};
for(const [w,h] of [[320,640],[375,812],[820,1180]]){
 rev=0;
 const ctx=await b.newContext({timezoneId:"Australia/Melbourne",hasTouch:true,isMobile:w<800,deviceScaleFactor:1,viewport:{width:w,height:h}});
 await ctx.addInitScript(()=>localStorage.setItem('pd_key','k'.repeat(48))); await ctx.route('**/*',handler);
 const p=await ctx.newPage(); const errs=[]; p.on('pageerror',e=>errs.push(e.message));
 await p.goto('https://app.test/'); await p.waitForTimeout(1500);
 const lb=p.locator('#labels'); await lb.scrollIntoViewIfNeeded();
 const m=await p.evaluate(()=>{const de=document.documentElement;const rows=[...document.querySelectorAll('#labels .print-row')];
  return {docOverflow:de.scrollWidth-de.clientWidth,rows:rows.length,rowOverflow:rows.map(r=>r.scrollWidth-r.clientWidth),
   text:document.getElementById('labels').innerText}});
 await lb.screenshot({path:`${OUT}/labels-${w}.png`});
 // Mark all printed then Undo (revision check)
 await p.locator('#labels button',{hasText:'Mark all printed'}).first().click(); await p.waitForTimeout(800);
 const afterMark=await p.evaluate(()=>document.getElementById('labels').innerText.includes('Printed labels')||document.body.innerText.includes('Undo'));
 await p.evaluate(()=>document.querySelectorAll('details').forEach(d=>d.open=true)); await p.locator('button',{hasText:'Undo'}).first().click(); await p.waitForTimeout(800);
 res[w]={...m,afterMark,rev,errs,posts:posts.splice(0).map(x=>x.b)};
 await ctx.close();}
await b.close(); console.log(JSON.stringify(res,null,1));
