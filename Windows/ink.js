'use strict'
// Use the screenshot editor's tools in the preview and in the encoded video.
const KadrInk=(()=>{
const colors=['#ff343f','#7dff36','#15cbff','#ffdb27']
function paint(c,m,width){
  c.strokeStyle=c.fillStyle=m.color
  c.lineWidth=width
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
const keys={KeyZ:'arrow',KeyA:'box',KeyQ:'pen'}
function snap(a,p,kind){
  const x=p.x-a.x,y=p.y-a.y
  if(kind==='box'){
    const side=Math.max(Math.abs(x),Math.abs(y))
    return {x:a.x+(x<0?-side:side),y:a.y+(y<0?-side:side)}
  }
  const angle=Math.round(Math.atan2(y,x)*4/Math.PI)*Math.PI/4,length=Math.hypot(x,y)
  return {x:a.x+length*Math.cos(angle),y:a.y+length*Math.sin(angle)}
}
function pulse(c,{x,y},t){
  const radius=11+16*(1-(1-t)**2)
  c.save()
  c.globalAlpha=Math.min(1,(1-t)*1.6)
  c.beginPath()
  c.arc(x,y,radius,0,Math.PI*2)
  c.fillStyle='#ffdb273d';c.fill()
  c.strokeStyle='#0009';c.lineWidth=5;c.stroke()
  c.strokeStyle=colors[3];c.lineWidth=3;c.stroke()
  c.restore()
}
// Both canvases consume the same stream of small deltas, in display-independent pixels.
class Scene{
  constructor(width,height){
    this.width=width;this.height=height
    this.marks=[];this.redo=[];this.clicks=[];this.draft=null
  }
  apply({op,p,kind,color,shift},now=performance.now()){
    switch(op){
      case 'start':this.draft={kind,color,points:[p]};break
      case 'move':{
        const m=this.draft
        if(!m)break
        if(m.kind==='pen')m.points.push(p)
        else m.points[1]=shift?snap(m.points[0],p,m.kind):p
        break
      }
      case 'end':
        if(this.draft?.points.length>1){this.marks.push(this.draft);this.redo=[]}
        this.draft=null;break
      case 'cancel':this.draft=null;break
      case 'clear':this.marks=[];this.draft=null;this.redo=[];break
      case 'undo':if(this.marks.length)this.redo.push(this.marks.pop());break
      case 'redo':if(this.redo.length)this.marks.push(this.redo.pop());break
      case 'click':this.clicks.push({...p,start:now});return
      case 'resetClicks':this.clicks=[];return
    }
    if(['end','clear','undo','redo'].includes(op))this.cache=null
  }
  draw(c,w,h,now=performance.now()){
    this.clicks=this.clicks.filter(p=>now-p.start<460)
    if(!this.marks.length&&!this.draft&&!this.clicks.length)return
    c.save()
    c.scale(w/this.width,h/this.height)
    if(this.marks.length){
      if(!this.cache){
        this.cache=document.createElement('canvas')
        this.cache.width=w;this.cache.height=h
        const fixed=this.cache.getContext('2d')
        fixed.scale(w/this.width,h/this.height)
        for(const m of this.marks)paint(fixed,m,3)
      }
      c.drawImage(this.cache,0,0,this.width,this.height)
    }
    if(this.draft?.points.length>1)paint(c,this.draft,3)
    for(const p of this.clicks)pulse(c,p,(now-p.start)/460)
    c.restore()
  }
}
return {colors,paint,keys,Scene}
})()
if(typeof module!=='undefined')module.exports=KadrInk
