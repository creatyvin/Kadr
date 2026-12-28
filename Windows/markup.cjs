'use strict'
const path=require('node:path')
function nativeButtons(){
  if(process.platform!=='win32')throw Error('Windows only')
  const koffi=require(path.join(process.resourcesPath,'koffi.node'))
  const mouse=koffi.load('user32.dll').func('GetAsyncKeyState','int16',['int'])
  // Read only the current left, right and middle mouse button states.
  return ()=> (mouse(1)<0?1:0) | (mouse(2)<0?2:0) | (mouse(4)<0?4:0)
}
function relative(point,rect){
  const x=point.x-rect.x,y=point.y-rect.y
  if(x>=0&&x<rect.width&&y>=0&&y<rect.height)return {x,y}
}
class MovieMarkup{
  constructor({win,panel,display,cursor,blocked,clicks,buttons=nativeButtons}){
    this.win=win
    this.panel=panel
    this.display=display
    this.cursor=cursor
    this.blocked=blocked
    this.drawing=false
    this.paused=false
    try{this.buttons=buttons()}catch{this.buttons=null}
    this.clicks=clicks&&!!this.buttons
    win.setContentProtection(true)
    win.setIgnoreMouseEvents(true)
    win.setAlwaysOnTop(true,'floating')
    win.on('blur',()=>{
      // A click on the drawing toggle first transfers focus to the recording panel.
      setImmediate(()=>{
        if(!this.ready||!this.drawing||win.isFocused())return
        if(!this.panel.isFocused())this.edit(false)
      })
    })
    win.on('closed',()=>this.stop())
    win.webContents.on('render-process-gone',()=>this.stop())
    win.on('unresponsive',()=>this.stop())
  }
  async open(file){
    await this.win.loadFile(file)
    if(!this.win)return
    this.win.setBounds(this.display.bounds)
    this.win.showInactive()
    this.ready=true
    this.sync()
  }
  sync(){
    clearInterval(this.timer)
    if(!this.ready)return
    if(this.drawing&&this.panel.isFocused())this.win.focus()
    const {width,height}=this.display.bounds
    const state={width,height,drawing:this.drawing,clicks:this.clicks,available:!!this.buttons,paused:this.paused}
    this.win.webContents.send('overlay',{...state,p:relative(this.cursor(),this.display.bounds)})
    this.panel.webContents.send('drawing',state)
    if(this.clicks&&!this.drawing&&!this.paused){
      this.previous=this.buttons()
      this.timer=setInterval(()=>this.poll(),12)
    }else this.broadcast({op:'resetClicks'})
  }
  poll(){
    const down=this.buttons(),pressed=down&~this.previous
    this.previous=down
    if(!pressed||this.blocked())return
    const pos=this.cursor(),p=relative(pos,this.display.bounds)
    if(!p||(!this.panel.isMinimized()&&this.panel.isVisible()&&relative(pos,this.panel.getBounds())))return
    this.broadcast({op:'click',p})
  }
  broadcast(command){
    this.win.webContents.send('ink',command)
    this.panel.webContents.send('ink',command)
  }
  edit(value){
    if(!this.ready||this.drawing===value||(value&&(this.paused||this.blocked())))return
    this.drawing=value
    if(!value)this.broadcast({op:'end'})
    this.win.setIgnoreMouseEvents(!value)
    this.win.setFocusable(value)
    this.sync()
    if(value){
      this.win.focus()
      if(this.panel.isVisible()&&!this.panel.isMinimized())this.panel.moveTop()
    }
  }
  pause(value){
    this.paused=value
    if(this.drawing)this.edit(false)
    else this.sync()
  }
  command(key,command){
    if(key==='done')return this.edit(false)
    if(!this.drawing||key!=='mark'||!['start','move','end','cancel','clear','undo','redo'].includes(command?.op))return
    this.panel.webContents.send('ink',command)
  }
  stop(){
    clearInterval(this.timer)
    this.ready=false
    const win=this.win
    this.win=null
    if(win&&!win.isDestroyed()){
      win.setIgnoreMouseEvents(true)
      win.destroy()
    }
    if(win&&!this.panel.isDestroyed())this.panel.webContents.send('drawing',null)
  }
}
module.exports={MovieMarkup,relative}
