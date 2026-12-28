'use strict'
const $=id=>document.getElementById(id)
function platform(os){
  const mac=os==='mac'
  $('macInfo').hidden=!mac
  $('winInfo').hidden=mac
  document.querySelectorAll('kbd').forEach((el,i)=>el.textContent=(mac?'⇧ ⌘ ':'Ctrl + Shift + ')+[9,7,8][i])
  document.querySelectorAll('[data-os]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.os===os)))
  $('win').classList.toggle('primary',!mac)
  $('mac').classList.toggle('primary',mac)
  $('win').style.order=mac?'1':'-1'
}
for(const button of document.querySelectorAll('[data-os]'))button.onclick=()=>platform(button.dataset.os)
platform(/Windows/i.test(navigator.userAgent)?'win':'mac')
const surface=$('picture'),ctx=surface.getContext('2d')
const landscape=document.createElement('canvas')
const W=landscape.width=surface.width,H=landscape.height=surface.height
// An illustrated landscape for the editor. Everything is painted locally.
function alpine(c){
  let seed=812
  const rand=()=>((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296)
  function poly(color,...pts) {
    c.fillStyle=color;c.beginPath();c.moveTo(...pts[0])
    pts.slice(1).forEach(p=>c.lineTo(...p));c.closePath();c.fill()
  }
  function grad(y,b,...colors){
    const g=c.createLinearGradient(0,y,0,b)
    colors.forEach((v,i)=>g.addColorStop(i/(colors.length-1),v))
    return g
  }
  function rect(color,x,y,w,h){c.fillStyle=color;c.fillRect(x,y,w,h)}
  function oval(color,x,y,r,h=r){c.fillStyle=color;c.beginPath();c.ellipse(x,y,r,h,0,0,Math.PI*2);c.fill()}
  rect(grad(0,535,'#5d85ad','#9abcc9','#ffd0a4','#ffaf7a'),0,0,W,H)
  const glow=c.createRadialGradient(973,310,50,973,310,370)
  glow.addColorStop(0,'#ffecb68c');glow.addColorStop(1,'#ffebc400')
  rect(glow,0,0,W,610)
  oval('#fff1bd',973,300,101)
  for(const [x,y,w] of [[225,211,262],[1140,214,220],[825,283,150],[80,328,197],[1260,311,300],[560,231,96]]){
    for(let i=0;i<34;i++){
      const a=rand(),b=Math.sin(Math.PI*a)
      oval('#ffebcc40',x+a*w-w/2,y-rand()*12*b,w*(.05+rand()*.23),rand()*6*b)
    }
  }
  function ridge(points,jitter){
    const pts=[points[0]]
    function add(a,b,j){
      if(b[0]-a[0]<4){pts.push(b);return}
      const mid=[(a[0]+b[0])/2,(a[1]+b[1])/2+(rand()-.5)*j]
      add(a,mid,j*.64);add(mid,b,j*.64)
    }
    for(let i=1;i<points.length;i++)add(points[i-1],points[i],jitter)
    return pts
  }
  function mountains(color,pts,j=34){
    const top=ridge(pts,j)
    poly(color,...top,[W,800],[0,800])
    return top
  }
  mountains('#db8e78',[[0,495],[360,380],[885,452],[1050,390],[1230,450],[1440,320]])
  const peaks=[[0,413],[186,335],[269,368],[343,290],[406,327],[555,183],[619,256],[696,287],[841,413],[934,445],[1081,374],[1190,285],[1320,425],[1440,364]]
  const face=mountains(grad(215,580,'#52668c','#7e80a0','#ec9d85'),peaks,28)
  for(const [x,y,reach,depth] of [[186,335,88,69],[343,290,95,84],[555,183,224,198],[696,287,145,131],[1190,285,143,156]]){
    const slope=face.filter(p=>p[0]>=x && p[0]<=x+reach)
    poly('#ffbc8f',...slope,[x+reach*.7,y+depth*.78],[x+reach*.78,y+depth],[x+reach*.28,y+depth*.56],[x+reach*.33,y+depth*.8],[x+reach*.04,y+depth*.4],[x+reach*.095,y+depth*.37])
    const cap=face.filter(p=>p[0]>=x-reach*.53 && p[0]<=x+reach*.46)
    poly('#ffe1be',...cap,[x+reach*.23,y+depth*.37],[x+reach*.13,y+depth*.39],[x+reach*.06,y+depth*.18],[x-reach*.07,y+depth*.41],[x-reach*.07,y+depth*.24],[x-reach*.42,y+depth*.58],[x-reach*.26,y+depth*.34])
  }
  mountains(grad(338,593,'#4e6486','#78859b'),[[0,300],[235,418],[320,394],[540,490],[634,430],[710,464],[900,552],[1100,437],[1342,337],[1440,362]],32)
  function tree(x,y,h,color){
    rect(color,x-h*.012,y-h,h*.024,h)
    for(let i=0;i<9;i++){
      const a=i/10, width=h*(.035+.16*a)*(.7+.4*rand()), b=y-h*(.84-a*.88)
      poly(color,[x-width,b+rand()*2],[x-width*.51,b-h*.07],[x-width*.79,b-h*.05],[x,b-h*(.19+a*.2)],[x+width,b],[x+width*.28,b-h*.018],[x,b+h*.02])
    }
  }
  function forest(color,pts,size){
    const top=mountains(color,pts,13)
    for(const [x,y] of top)tree(x,y+3,size*(.27+rand()),color)
  }
  forest('#42627b',[[0,355],[330,504],[450,513],[631,573],[936,605],[1230,450],[1440,406]],19)
  forest('#274f63',[[0,425],[195,504],[407,549],[513,588],[740,624],[1050,596],[1312,523],[1440,460]],35)
  const water=628
  rect(grad(water,H,'#f9c197','#7fb9ba','#438e9a','#215168'),0,water,W,H-water)
  c.save();c.translate(0,water*2);c.scale(1,-1);c.globalAlpha=.27
  c.drawImage(c.canvas,0,200,W,water-200,0,200,W,water-200);c.restore()
  for(let i=0;i<2100;i++){
    const t=rand(),x=rand()*W,y=water+t*430
    rect(rand()>.55?'#06365724':'#f9e3be44',x,y,5+rand()*95,rand()*3)
    if(i<180)rect('#ffe7a974',973+(rand()-.5)*(t*370+58),y,rand()*66,rand()*4)
  }
  function shore(color,points,size){
    const top=ridge(points,10)
    poly(color,...top,[top.at(-1)[0],top.at(-1)[1]+6],[top[0][0],top.at(-1)[1]+8])
    for(const [x,y] of top)if(rand()>.22)tree(x,y+9,size*(.28+rand())*(top.at(-1)[1]-y)/200,color)
  }
  shore('#163e51',[[0,485],[220,609],[300,630],[443,655]],102)
  poly('#284e55',...ridge([[797,694],[1007,588],[1280,565],[1440,437]],24),[1440,724],[797,699])
  poly('#173c46',[790,696],[1160,581],[1440,443],[1440,770],[900,709])
  for(let i=0;i<86;i++){
    const x=910+rand()*530
    tree(x,676-(x-910)*.19,42+(x-910)*rand()*.44,rand()>.42?'#10363c':'#194451')
  }
  // Light through two windows in the cabin on the far shore.
  poly('#47736a',[733,705],[896,661],[1040,656],[1275,698],[1440,730],[1440,791],[877,719])
  rect('#c0522d',889,592,184,78)
  poly('#ec7842',[888,670],[888,594],[935,531],[980,593],[980,672])
  poly('#692e25',[975,595],[935,531],[1040,531],[1088,595])
  poly('#ff975b',[877,596],[933,522],[1044,522],[1088,586],[1040,532],[936,532],[888,596])
  rect('#49332e',918,612,32,58);rect('#ffdb80',923,619,22,25)
  for(const x of [994,1031]){rect('#4a302c',x,610,26,34);rect('#ffda85',x+3,614,20,25);rect('#b45534',x+12,612,2,32)}
  for(const x of [835,866,1114,1146,1263,1371,1430])tree(x,691+(x-930)*.1,(85+rand()*135)*(x<900?.57:1),'#102e36')
  poly('#102f3e',[712,706],[1092,681],[1323,741],[1440,718],[1440,798],[1124,745],[890,713])
  for(let i=0;i<78;i++)rect('#ffb26a69',900+rand()*152,722+rand()*97,rand()*24,rand()*3)
  for(let i=0;i<86;i++){
    const x=rand()*382
    tree(x,895-x*.24,Math.pow(1-x/414,1.3)*(100+rand()*485),'#102e40')
  }
  poly('#102e40',[0,800],[288,803],[481,867],[626,993],[914,H],[0,H])
  for(let i=0;i<41;i++){
    const x=1044+rand()*460
    tree(x,1110,56+(x-999)*rand()*.89,'#122e3c')
  }
  for(const [x,y,r] of [[709,204,17],[765,160,12],[825,206,10],[749,236,8]]){
    c.strokeStyle='#334a5c';c.lineWidth=3.5;c.beginPath();c.moveTo(x-r,y-7);c.quadraticCurveTo(x-3,y-6,x,y+3);c.quadraticCurveTo(x+4,y-8,x+r,y-7);c.stroke()
  }
  const pixels=c.getImageData(0,0,W,H)
  for(let i=0;i<pixels.data.length;i+=4){
    const v=(rand()-.5)*10
    for(let j=0;j<3;j++)pixels.data[i+j]+=v
  }
  c.putImageData(pixels,0,0)
}
alpine(landscape.getContext('2d'))
const palette=['#ff533f','#64ffba','#ffe251','#fff','#103147']
let color=0,mode='move',crop,marks,drag
const prompt=$('hint').textContent
const clip=(v,l,h)=>Math.max(l,Math.min(h,v))
function reset(){
  marks=[{tool:'arrow',pts:[[604,696],[864,623]],color:palette[0]}]
  crop={x:212,y:134,w:1000,h:650}
  drag=null;choose('move');draw()
}
function paint(c,m){
  const [a,b]=[m.pts[0],m.pts.at(-1)]
  c.lineWidth=10;c.strokeStyle=c.fillStyle=m.color;c.lineCap=c.lineJoin='round'
  if(m.tool==='box'){c.strokeRect(a[0],a[1],b[0]-a[0],b[1]-a[1]);return}
  c.beginPath();c.moveTo(...a);m.pts.forEach(p=>c.lineTo(...p));c.stroke()
  if(m.tool==='arrow'){
    const angle=Math.atan2(b[1]-a[1],b[0]-a[0])
    c.beginPath();c.moveTo(...b)
    for(const d of [-.38,.38])c.lineTo(b[0]-46*Math.cos(angle+d),b[1]-46*Math.sin(angle+d))
    c.closePath();c.fill()
  }
}
function content(c){
  c.drawImage(landscape,0,0)
  for(const m of marks)paint(c,m)
}
function corners(){
  const {x,y,w,h}=crop
  return [[x,y],[x+w,y],[x+w,y+h],[x,y+h]]
}
function draw(){
  const {x,y,w,h}=crop
  content(ctx)
  ctx.fillStyle='rgba(6,23,41,.40)'
  ctx.beginPath();ctx.rect(0,0,W,H);ctx.rect(x,y,w,h);ctx.fill('evenodd')
  ctx.strokeStyle='#fff';ctx.lineWidth=3;ctx.strokeRect(x,y,w,h)
  for(const [a,b] of corners()){
    ctx.fillStyle='#fff';ctx.fillRect(a-9,b-9,18,18)
  }
  ctx.fillStyle='#112531ee';ctx.beginPath();ctx.roundRect(x-2,y-67,174,50,13);ctx.fill()
  ctx.font='550 27px system-ui';ctx.fillStyle='white';ctx.fillText(w+' × '+h,x+12,y-32)
  $('undo').disabled=!marks.length
}
function choose(next){
  mode=next
  document.querySelectorAll('[data-tool]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.tool===mode)))
  surface.style.cursor=mode==='move'?'grab':'crosshair'
  $('hint').textContent=mode==='move'?prompt:'Проведите по картинке, чтобы добавить разметку'
}
document.querySelectorAll('[data-tool]').forEach(b=>b.onclick=()=>choose(b.dataset.tool))
function point(e){
  const r=surface.getBoundingClientRect()
  return [clip(Math.round((e.clientX-r.left)*W/r.width),0,W),clip(Math.round((e.clientY-r.top)*H/r.height),0,H)]
}
function handle(x,y){return corners().findIndex(([a,b])=>Math.hypot(a-x,b-y)<43)}
surface.onpointerdown=e=>{
  if(drag||e.button!==0)return
  surface.setPointerCapture(e.pointerId)
  const [x,y]=point(e)
  drag={id:e.pointerId,x,y,start:{...crop},corner:mode==='move'?handle(x,y):-1}
  if(mode==='move'){
    if(drag.corner>=0)drag.fixed=corners()[(drag.corner+2)%4]
    surface.style.cursor='grabbing'
  }else{
    drag.mark={tool:mode,pts:[[x,y]],color:palette[color]}
    marks.push(drag.mark)
  }
}
surface.onpointermove=e=>{
  const [x,y]=point(e)
  if(!drag){if(mode==='move'){const h=handle(x,y);surface.style.cursor=h===-1?'grab':h%2?'nesw-resize':'nwse-resize'}return}
  if(e.pointerId!==drag.id)return
  if(drag.fixed){
    const [a,b]=drag.fixed
    const l=drag.corner===0||drag.corner===3,t=drag.corner<2
    const u=l?clip(x,14,a-235):clip(x,a+235,W-14),v=t?clip(y,75,b-132):clip(y,b+132,791)
    crop={x:Math.min(u,a),y:Math.min(v,b),w:Math.abs(u-a),h:Math.abs(v-b)}
  }else if(drag.mark){
    const p=drag.mark.pts
    if(drag.mark.tool==='pen')p.push([x,y]);else p[1]=[x,y]
  }else{
    crop.x=clip(drag.start.x+x-drag.x,14,W-14-crop.w)
    crop.y=clip(drag.start.y+y-drag.y,75,791-crop.h)
  }
  draw()
}
surface.onlostpointercapture=e=>{
  if(drag?.id!==e.pointerId)return
  if(drag.mark?.pts.length===1)marks.pop()
  drag=null;surface.style.cursor=mode==='move'?'grab':'crosshair';draw()
}
$('color').onclick=()=>{$('color').firstChild.style.background=palette[++color%palette.length];color%=palette.length}
$('undo').onclick=()=>{marks.pop();draw()}
$('reset').onclick=reset
function png(){
  const out=document.createElement('canvas')
  out.width=crop.w;out.height=crop.h
  const c=out.getContext('2d');c.translate(-crop.x,-crop.y);content(c)
  return new Promise((ok,fail)=>out.toBlob(b=>b?ok(b):fail()))
}
$('save').onclick=async()=>{
  const link=document.createElement('a')
  link.download='Kadr.png';link.href=URL.createObjectURL(await png());link.click()
  setTimeout(()=>URL.revokeObjectURL(link.href),30000)
  $('hint').textContent='Фрагмент сохранён в PNG'
}
$('copy').onclick=async()=>{
  try{
    await navigator.clipboard.write([new ClipboardItem({'image/png':png()})])
    $('hint').textContent='Скопировано в буфер обмена'
  }catch{$('hint').textContent='Браузер не разрешил копирование. Сохраните PNG кнопкой со стрелкой вниз.'}
}
reset()

// Keep the pinned, working links if GitHub is offline or returns unexpected assets.
async function latest(){
  const repo='https://github.com/creatyvin/Kadr/releases/'
  const r=await fetch('https://api.github.com/repos/creatyvin/Kadr/releases/latest',
    {credentials:'omit',referrerPolicy:'no-referrer',signal:AbortSignal.timeout(6000)})
  if(!r.ok)return
  const data=await r.json()
  if(data.draft||data.prerelease||!/^v\d{1,5}\.\d{1,5}\.\d{1,5}$/.test(data.tag_name))return
  const v=data.tag_name.slice(1)
  const files={mac:'Kadr-'+v+'-macOS-Universal.dmg',win:'Kadr-'+v+'-Windows-x64-Setup.exe'}
  if(![...Object.values(files),'Kadr-update.json'].every(f=>data.assets.some(a=>a.name===f&&a.state==='uploaded')))return
  const badge=document.querySelector('.release')
  badge.href=repo+'tag/v'+v
  badge.childNodes[1].nodeValue='Kadr '+v+' '
  for(const [id,file] of Object.entries(files))$(id).href=repo+'download/v'+v+'/'+file
}
latest().catch(()=>{})
