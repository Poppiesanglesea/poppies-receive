// Honeywell Voyager 1470g. EAN-13 only. Never match a supplier-wide prefix.
export function ean(s) {
  if (!/^\d{12}$/.test(s)) throw Error("Expected twelve digits")
  return s + (10-[...s].reduce((a,x,i)=>a+Number(x)*(i%2?3:1),0)%10)%10
}
export function label(code, grams, rate) {
  if (!/^29\d{11}$/.test(code) || ean(code.slice(0,12))!==code)
    throw Error("Check the 13 digits under the original barcode starting with 29.")
  const cents=Number(code.slice(7,12))
  if (!cents || !Number.isSafeInteger(rate)||rate<=0||!Number.isSafeInteger(grams)||grams<=0 ||
      Math.round(cents*1000/rate)!==grams)
    throw Error("Weight, price per kg and barcode total don’t agree. Check the original label.")
  if(Math.floor((grams*rate+500)/1000)!==cents)
    throw Error("This label has a cent rounding difference. Check the till and use a second pack for setup.")
  return {sku:code.slice(2,7), cents, converted:ean("02"+code.slice(2,12))}
}
export function command(skus,save=false) {
  const keys=[...new Set(skus)].sort()
  if(!keys.length || keys.length!==skus.length || keys.some(k=>!/^\d{5}$/.test(k)||k==="37400"||k==="00000"))
    throw Error("Duplicate, reserved or invalid SKU.")
  const rules=keys.map(k=>"BK30099649999"+[..."29"+k].map(d=>"FE3"+d).join("")+
    "F43001F43201F605E901E4203033313432353336343735383639373038313932E900E5")
  return "~DFM"+rules.join(",")+(save?".":"!")
}
// ECC200 ASCII with reader programming codeword 234. Six interleaved RS blocks.
export function matrix(skus,save=false) {
  let s=command(skus,save), a=[234]
  while(s) {
    const pair=/^\d\d/.test(s)
    a.push(pair?130+Number(s.slice(0,2)):1+s.charCodeAt(0))
    s=s.slice(pair?2:1)
  }
  const [n,region,limit,ecc]=a.length<816?[96,24,816,56]:[108,18,1050,68]
  if(a.length>=limit)throw Error("Scanner profile full. Keep your current rules and request a second profile.")
  a.push(129)
  while(a.length<limit)a.push((129+149*(a.length+1)%253)%254+1)
  function mul(x,y){
    let z=0
    for(;y;y>>=1){if(y&1)z^=x; x=(x<<1)^(x&128?301:0)}
    return z
  }
  let g=[1],p=1
  for(let i=0;i<ecc;i++){
    p=mul(p,2)
    g=[...g,0].map((v,j)=>v^mul(j?g[j-1]:0,p))
  }
  for(let k=0;k<6;k++){
    const b=Array.from({length:limit/6+ecc},(_,i)=>i<limit/6?a[6*i+k]:0)
    for(let i=0;i<limit/6;i++){
      const t=b[i]
      g.forEach((x,j)=>{b[i+j]^=mul(t,x)})
    }
    b.slice(-ecc).forEach((x,j)=>{a[limit+6*j+k]=x})
  }
  const cells=Array.from({length:n},()=>Array(n).fill(null))
  let idx=0
  function put(coords){
    const v=a[idx++]
    coords.forEach(([r,c],i)=>{
      if(r<0){r+=n;c+=4-(n+4)%8}
      if(c<0){c+=n;r+=4-(n+4)%8}
      if(cells[r][c]!==null) throw Error("Invalid symbol placement")
      cells[r][c]=(v>>(7-i))&1
    })
  }
  function block(r,c){
    put([[-2,-2],[-2,-1],[-1,-2],[-1,-1],[-1,0],[0,-2],[0,-1],[0,0]].map(([x,y])=>[r+x,c+y]))
  }
  let r=4,c=0
  do {
    if(r===n&&c===0)put([[n-1,0],[n-1,1],[n-1,2],[0,n-2],[0,n-1],[1,n-1],[2,n-1],[3,n-1]])
    if(r===n-2&&c===0&&n%8===4)put([[n-3,0],[n-2,0],[n-1,0],[0,n-2],[0,n-1],[1,n-1],[2,n-1],[3,n-1]])
    while(r>=0&&c<n){if(r<n&&c>=0&&cells[r][c]===null)block(r,c);r-=2;c+=2}
    r++;c+=3
    while(r<n&&c>=0){if(r>=0&&c<n&&cells[r][c]===null)block(r,c);r+=2;c-=2}
    r+=3;c++
  }while(r<n||c<n)
  if(idx!==a.length||cells.flat().includes(null))throw Error("Incomplete scanner code")
  const out=[],w=n+2*n/region
  cells.forEach((row,i)=>{
    if(i%region===0)out.push(Array.from({length:w},(_,x)=>1-x%2))
    let line=[]
    for(let j=0;j<n;j+=region)line.push(1,...row.slice(j,j+region),1-i%2)
    out.push(line)
    if(i%region===region-1)out.push(Array(w).fill(1))
  })
  return out
}
