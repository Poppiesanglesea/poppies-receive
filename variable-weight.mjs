import {label,matrix} from "./weighted-scanner.mjs"

export async function openWeights({root,call,active,back,setup,shrink,esc}){
  let rows=[],busy=false
  const el=id=>root.querySelector('#vw-'+id)
  const button=(id,name,cls='secondary')=>`<button id="vw-${id}" class="${cls}">${name}</button>`
  const here=()=>active()&&root.isConnected
  const money=n=>'$'+(n/100).toFixed(2)
  const profile=()=>rows.map(x=>x.sku).filter(x=>x!=='37400').sort()
  const status=message=>{
    if(!here())return
    const box=el('status')
    box.textContent=message
    box.hidden=!message
    if(message)box.scrollIntoView?.({block:'nearest'})
  }
  function draw(title,body){
    if(!here())return
    root.innerHTML=`<style>
    #vw{max-width:640px;margin:auto;padding-bottom:36px}
    #vw .sheet{background:#fff;color:#1d332c;border:1px solid #ced6ca;border-radius:16px;padding:16px;margin:12px 0}
    #vw label{display:block;font-weight:600;margin:14px 0 6px}
    #vw input{box-sizing:border-box;width:100%;font-size:17px;padding:12px}
    #vw button{min-height:46px;margin:5px 0;white-space:normal}
    #vw .pair{display:grid;grid-template-columns:1fr 1fr;gap:12px}
    #vw .alert{padding:10px;border-radius:8px;background:#fdf0d5;color:#654512}
    #vw small{display:block;line-height:1.6}
    #vw canvas{width:100%;background:white;image-rendering:pixelated}
    #vw .line{padding:14px 0;border-bottom:1px solid #ddd}
    #vw [hidden]{display:none}
    </style>${button('back',title==='Variable weight'?'‹ Josh':'‹ Variable weight','secondary small')}
    <h2>${title}</h2><div role="status" class="alert" hidden id="vw-status"></div>${body}`
    el('back').onclick=()=>run(()=>title==='Variable weight'?back():home())
    root.scrollIntoView?.({block:'start'})
  }
  async function run(fn){
    if(busy||!here())return
    busy=true
    const old=root.querySelectorAll('button:not(:disabled),input:not(:disabled)')
    old.forEach(x=>x.disabled=true)
    try{await fn()}catch(e){status(e.message||'Refresh to check status.')}
    finally{busy=false;old.forEach(x=>x.disabled=false)}
  }
  async function home(note=''){
    draw('Variable weight',button('refresh','Refresh'))
    el('refresh').onclick=()=>run(()=>home())
    status('Checking stock and prices…')
    const data=await call('list')
    if(!here())return
    rows=data.rows||[]
    if(!rows.length)throw Error('No scanner profile. Check setup.')
    draw('Variable weight',`<p>${rows.length} products · ${rows.filter(x=>x.alert).length} to check</p>
      ${data.pending?`<p class="alert">Update unfinished for ${esc(data.pendingName)}. Hold sales of this cut.</p>${button('retry','Check and resume update')}`:button('add','Add a product','big')+button('scanner','Program scanner')}
      ${button('refresh','Refresh')}
      <p class="muted">Square at last sync. Compare printed totals before selling.</p>
      ${[...rows].sort((a,b)=>Number(!!b.alert)-Number(!!a.alert)).map(x=>`<div class="line"><b>${esc(x.name)}</b>
        <small>${esc(x.sku)} · ${money(x.rate)}/kg · ${x.grams==null?'No count':Number(x.grams)/1000+' kg'}</small>
        ${x.alert?`<p class="alert">${esc(x.alert)}. Check before selling.</p>`:''}
        <small>${x.tested?'Scan confirmed '+esc(x.tested.slice(0,10)):'Scan unconfirmed'}</small>
        ${x.tested?'':button('check'+x.sku,'Confirm register test','secondary small')}</div>`).join('')}`)
    status(note)
    el('refresh').onclick=()=>run(()=>home())
    if(data.pending)el('retry').onclick=()=>run(()=>finish(data.pending))
    else{
      el('add').onclick=add
      el('scanner').onclick=()=>run(()=>program(profile(),false))
    }
    for(const x of rows)if(!x.tested)el('check'+x.sku).onclick=()=>run(async()=>{
      if(!confirm('Did the register show '+x.name+' and the correct label total?'))return
      await call('tested',{sku:x.sku,rate:x.rate});await home()
    })
  }
  function add(){
    draw('Add a product',`<p>Use one Cherry Tree label. For a new cut, first link the product to Square and stock.</p>${button('setup','Product set-up')}
    <div class="sheet"><label for="vw-file">Photo of one label</label>
    <small>Optional. Only this photo goes to Claude to read the label. Check all figures.</small>
    <input id="vw-file" type="file" accept="image/*"><p id="vw-name"></p>
    <label for="vw-code">Original barcode</label><input id="vw-code" inputmode="numeric" placeholder="29… (13 digits)">
    <div class="pair"><div><label for="vw-g">Grams</label><input id="vw-g" inputmode="numeric" placeholder="305"></div>
    <div><label for="vw-rate">AUD per kg</label><input id="vw-rate" inputmode="decimal" placeholder="53.25"></div></div>
    <label for="vw-total">Printed total (AUD)</label><input id="vw-total" inputmode="decimal" placeholder="16.24">
    <small>Use the original price. Apply discounts separately at checkout.</small></div>
    ${button('preview','Check label and invoice','big')}`)
    el('setup').onclick=setup
    el('file').onchange=()=>run(async()=>{
      const file=el('file').files[0]
      if(!file)return
      for(const id of ['code','g','rate','total'])el(id).value=''
      el('name').textContent=''
      status('Reading label…')
      const r=await call('photo',{photo:await shrink(file,1600)})
      if(!here())return
      el('name').textContent=r.name
      el('code').value=r.code||'';el('g').value=r.grams||''
      for(const id of ['rate','total'])el(id).value=r[id]?(r[id]/100).toFixed(2):''
      status('Check every field against the packet.')
    })
    function cents(id){
      const raw=el(id).value.trim()
      if(!/^\d{1,3}(\.\d{1,2})?$/.test(raw))throw Error('Enter dollars and cents, e.g. 16.24.')
      return Math.round(Number(raw)*100)
    }
    el('preview').onclick=()=>run(async()=>{
      const code=el('code').value.replace(/\s/g,''), grams=Number(el('g').value),rate=cents('rate')
      const {sku,converted,cents:price}=label(code,grams,rate)
      if(price!==cents('total'))throw Error('Barcode and printed total differ.')
      const match=rows.find(x=>x.sku===sku)
      if(match)throw Error(match.name+' already uses '+sku+(match.rate!==rate?'. Rate changed. Review the shelf before repricing.':'. No change needed.'))
      matrix([...profile(),sku])
      status('Checking the invoice and Square…')
      const r=await call('preview',{code,grams,rate,sku})
      if(!here())return
      if(r.base.join()!==rows.map(x=>x.sku).sort().join())throw Error('List changed. Refresh.')
      draw('Review product',`<div class="sheet"><h3>${esc(r.name)}</h3><p>Invoice · ${esc(r.invoice)}<br>${esc(r.description)} · ${money(r.cost)}/kg cost</p>
       <p>SKU ${esc(r.oldSku)} → ${sku}<br>Fixed price · ${money(rate)}/kg<br>${grams} g · <b>${money(price)}</b></p>
       <small>Expected scan · ${converted}</small></div>
       <p>Switch from pack sales to kg. Supabase will track grams. Square stock tracking turns off. No count adjustment.</p>
       <p class="alert">Pause sales for this cut. Check all packs have this rate. Confirm only if this is the exact cut.</p>
       ${button('apply','Update Square and stock mapping','big')} ${button('cancel','Cancel')}`)
      el('cancel').onclick=()=>run(()=>home())
      el('apply').onclick=()=>run(async()=>{
        if(!confirm('Apply '+money(rate)+'/kg to '+r.name+' and switch to gram deductions?'))return
        status('Saving. If interrupted, refresh to check status.')
        const state=await call('approve',{op:r.op})
        if(state.done)return home('Already saved. Check the scanner.')
        if(state.pending)await finish(r.op)
      })
    })
  }
  async function finish(op){
    const result=await call('finish',{op})
    if(!here())return
    if(result.conflict)return home('Square declined the change. Review the current settings.')
    if(!result.done)return home('Update uncertain. Hold this cut. Check Square before retrying.')
    const data=await call('list')
    if(!here())return
    rows=data.rows
    program(profile(),false,'Saved. Test the new cut before resuming sales.')
  }
  function program(keys,save,message=''){
    const grid=matrix(keys,save)
    draw(save?'Save scanner settings':'Test scanner settings',`
      <p>${esc(message)}</p><p>${keys.length} Cherry Tree codes · Honeywell 1470g. Bannockburn uses its separate rule.</p>
      <p>${save?'Scan once, restart the scanner, then check the new cut, porterhouse, Bannockburn and an ordinary grocery item.':'Scan this temporary code once. Check the new pack, porterhouse, Bannockburn and a normal item. Compare each product and total. Clear the cart without payment.'}</p>
      <canvas id="vw-symbol" aria-label="Scanner programming code"></canvas><small>${keys.join(' · ')}</small>
      <p>${save?'Confirm successful scans on the product list.':'If any check fails, reconnect the scanner to restore saved settings. Hold the new cut.'}</p>
      ${save?button('done','Back to products'):button('save','All checks passed · show save code')}`)
    const c=el('symbol'),d=10
    c.width=c.height=(grid.length+10)*d
    const ctx=c.getContext('2d')
    ctx.fillStyle='white';ctx.fillRect(0,0,c.width,c.height);ctx.fillStyle='black'
    grid.forEach((row,i)=>row.forEach((x,j)=>{if(x)ctx.fillRect((j+5)*d,(i+5)*d,d,d)}))
    if(save)el('done').onclick=()=>run(()=>home())
    else el('save').onclick=()=>run(async()=>{
      const data=await call('list')
      if(!here())return
      rows=data.rows
      if(data.pending||profile().join()!==keys.join())return home('Profile changed. Test the new list first.')
      program(keys,true)
    })
  }
  await run(()=>home())
}
