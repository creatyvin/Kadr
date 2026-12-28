'use strict'
const $=id=>document.getElementById(id)
const canvas=$('canvas'),ctx=canvas.getContext('2d'),bar=document.querySelector('nav')
let scene,editing=false,tool='pen',index=0,held,position,shiftTap=false,scheduled=false
function refresh(){
  if(scheduled)return
  scheduled=true
  requestAnimationFrame(()=>{
    scheduled=false
    ctx.clearRect(0,0,canvas.width,canvas.height)
    scene.draw(ctx,canvas.width,canvas.height)
    if(scene.clicks.length)refresh()
  })
}
function controls(){
  for(const b of bar.querySelectorAll('[data-tool]'))b.classList.toggle('on',b.dataset.tool===tool)
  $('color').style.background=KadrInk.colors[index]
  $('undo').disabled=!scene.marks.length
  $('redo').disabled=!scene.redo.length
}
function apply(command){
  scene.apply(command)
  if(command.op!=='move')controls()
  refresh()
}
function submit(op,extra={}){
  if(!editing)return
  const command={op,...extra}
  apply(command)
  window.kadr.call('mark',command)
}
window.kadr.on('overlay',state=>{
  if(!scene){
    scene=new KadrInk.Scene(state.width,state.height)
    canvas.width=Math.round(state.width*devicePixelRatio)
    canvas.height=Math.round(state.height*devicePixelRatio)
  }
  if(editing!==state.drawing){position=state.p;held=null;shiftTap=false}
  editing=state.drawing
  bar.hidden=!editing
  document.body.classList.toggle('active',editing)
  controls()
  refresh()
})
window.kadr.on('ink',command=>{if(scene)apply(command)})
const point=e=>({x:e.clientX*scene.width/innerWidth,y:e.clientY*scene.height/innerHeight})
function start(kind,p){
  shiftTap=false
  submit('start',{kind,p,color:KadrInk.colors[index]})
}
canvas.onpointerdown=e=>{
  if(e.button!==0||!editing||scene.draft)return
  canvas.setPointerCapture(e.pointerId)
  start(tool,point(e))
}
onpointermove=e=>{
  if(!editing)return
  position=point(e)
  if(scene.draft)submit('move',{p:position,shift:e.shiftKey})
}
canvas.onpointerup=e=>{
  if(!held&&scene.draft){
    onpointermove(e)
    submit('end')
  }
}
canvas.onpointercancel=()=>{held=null;submit('cancel')}
for(const b of bar.querySelectorAll('[data-tool]'))b.onclick=()=>{tool=b.dataset.tool;controls()}
$('color').onclick=()=>{index=(index+1)%KadrInk.colors.length;controls()}
for(const op of ['undo','redo','clear'])$(op).onclick=()=>{if(!scene.draft)submit(op)}
$('done').onclick=()=>window.kadr.call('done')
onkeydown=e=>{
  if(!editing||e.repeat)return
  shiftTap=false
  if(e.code==='Escape')return $('done').click()
  if(e.ctrlKey||e.altKey||e.metaKey){
    if(e.ctrlKey&&e.code==='KeyZ')$(e.shiftKey?'redo':'undo').click()
    if(e.ctrlKey&&e.code==='KeyY')$('redo').click()
    return
  }
  if(scene.draft)return
  if(e.key==='Shift'){shiftTap=true;return}
  if(e.code==='Delete'||e.code==='Backspace')return $('clear').click()
  const kind=KadrInk.keys[e.code]
  if(kind){
    tool=kind;controls()
    if(position){held=e.code;start(kind,position)}
  }
}
onkeyup=e=>{
  if(!editing)return
  if(e.key==='Shift'&&shiftTap){shiftTap=false;$('color').click()}
  if(held===e.code){held=null;submit('end')}
}
