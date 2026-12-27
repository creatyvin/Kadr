'use strict'
const $=id=>document.getElementById(id), call=window.kadr.call
const img=new Image(),canvas=$('canvas'),ctx=canvas.getContext('2d')
let select,mode='select',drag,marks=[],redo=[],ink=0,base,loaded=false,busy=false
const colors=['#ff343f','#7dff36','#15cbff','#ffdb27']
function tool(t){mode=t;document.querySelectorAll('[data-tool]').forEach(b=>b.classList.toggle('on',b.dataset.tool===t))}
function paint(c,m){
  c.strokeStyle=c.fillStyle=m.color
  c.lineWidth=Math.max(2,Math.round(canvas.width/innerWidth*3))
  c.lineJoin=c.lineCap='round'
  const [a,b]=[m.points[0],m.points.at(-1)]
  if(m.kind==='box'){c.strokeRect(a.x,a.y,b.x-a.x,b.y-a.y);return}
  c.beginPath();c.moveTo(a.x,a.y)
  for(const p of m.points)c.lineTo(p.x,p.y)
  c.stroke()
  if(m.kind==='arrow'){
    const angle=Math.atan2(b.y-a.y,b.x-a.x),len=5*c.lineWidth
    c.beginPath();c.moveTo(b.x,b.y)
    for(const dir of [-1,1])c.lineTo(b.x-len*Math.cos(angle+dir*.43),b.y-len*Math.sin(angle+dir*.43))
    c.closePath();c.fill()
  }
}
function content(c){
  c.drawImage(img,0,0)
  for(const m of marks)paint(c,m)
  if(drag?.kind && drag.kind!=='select')paint(c,drag)
}
function render(){
  if(!loaded)return
  ctx.clearRect(0,0,canvas.width,canvas.height)
  content(ctx)
  ctx.fillStyle='rgba(6,13,28,.50)'
  ctx.beginPath();ctx.rect(0,0,canvas.width,canvas.height)
  if(select)ctx.rect(select.x,select.y,select.w,select.h)
  ctx.fill('evenodd')
  $('hint').hidden=!!select
  $('tools').hidden=!select || !!drag
  if(!select)return
  const {x,y,w,h}=select
  ctx.lineWidth=2;ctx.strokeStyle='#4ff6d1';ctx.strokeRect(x,y,w,h)
  $('size').textContent=w+' × '+h
  $('color').style.background=colors[ink]
  const bar=$('tools'),rect=canvas.getBoundingClientRect()
  const left=rect.x+(x+w)*rect.width/canvas.width-bar.offsetWidth
  const bottom=rect.y+(y+h)*rect.height/canvas.height+9
  bar.style.left=Math.max(8,Math.min(innerWidth-bar.offsetWidth-8,left))+'px'
  bar.style.top=Math.max(8,Math.min(innerHeight-60,bottom))+'px'
}
function point(e) {
  const b=canvas.getBoundingClientRect()
  return {x:Math.max(0,Math.min(canvas.width,Math.round((e.clientX-b.x)*canvas.width/b.width))),
    y:Math.max(0,Math.min(canvas.height,Math.round((e.clientY-b.y)*canvas.height/b.height)))}
}
function selectAll(){select={x:0,y:0,w:canvas.width,h:canvas.height};render()}
canvas.onpointerdown=e=>{
  if(!loaded || e.button!==0)return
  canvas.setPointerCapture(e.pointerId)
  drag={kind:select?mode:'select',color:colors[ink],points:[point(e)]}
  render()
}
canvas.onpointermove=e=>{
  if(!drag)return
  const p=point(e),a=drag.points[0]
  if(drag.kind==='select')select={x:Math.min(a.x,p.x),y:Math.min(a.y,p.y),w:Math.abs(p.x-a.x),h:Math.abs(p.y-a.y)}
  else if(drag.kind==='pen')drag.points.push(p)
  else drag.points[1]=p
  render()
}
canvas.onpointerup=e=>{
  if(!drag)return
  canvas.onpointermove(e)
  if(drag.kind!=='select'){marks.push(drag);redo=[]}
  if(select && (!select.w||!select.h))select=null
  drag=null;render()
}
canvas.onpointercancel=()=>{drag=null;render()}
async function finish(action){
  if(busy)return
  if(action==='cancel')return call('end',action)
  if(!select||!select.w||!select.h||drag)return
  busy=true
  try{
    const out=document.createElement('canvas')
    out.width=select.w;out.height=select.h
    const c=out.getContext('2d')
    c.translate(-select.x,-select.y)
    content(c)
    await call('end',action,out.toDataURL('image/png'))
  }catch(e){busy=false;$('hint').textContent=e.message;$('hint').hidden=false}
}
for(const b of document.querySelectorAll('[data-tool]'))b.onclick=()=>tool(b.dataset.tool)
$('undo').onclick=()=>{if(marks.length)redo.push(marks.pop());render()}
$('redo').onclick=()=>{if(redo.length)marks.push(redo.pop());render()}
$('copy').onclick=()=>finish('copy')
$('save').onclick=()=>finish('save')
$('exit').onclick=()=>finish('cancel')
$('color').onclick=()=>{ink=(ink+1)%colors.length;render()}
onkeydown=e=>{
  if(e.code==='Escape')return finish('cancel')
  if(e.code==='Space'){e.preventDefault();return finish('copy')}
  if(e.ctrlKey){
    e.preventDefault()
    if(e.code==='KeyA')selectAll()
    if(e.code==='KeyS')finish('save')
    if(e.code==='KeyC')finish('copy')
    if(e.code==='KeyZ')$(e.shiftKey?'redo':'undo').click()
    if(e.code==='KeyY')$('redo').click()
    return
  }
  if(e.key==='Shift'&&!e.repeat)$('color').click()
  const t={KeyZ:'arrow',KeyA:'box',KeyQ:'pen'}[e.code]
  if(t)tool(t)
}
onresize=render
call('shot').then(({data,photo})=>{
  img.onload=()=>{
    canvas.width=img.naturalWidth;canvas.height=img.naturalHeight
    if(photo){
      const size=Math.min(innerWidth/canvas.width,innerHeight/canvas.height)
      canvas.style.width=canvas.width*size+'px';canvas.style.height=canvas.height*size+'px'
      canvas.style.margin='auto';canvas.style.marginTop=(innerHeight-canvas.height*size)/2+'px'
    }
    loaded=true;tool('select')
    if(photo)selectAll()
    else render()
  }
  img.src=data
})
