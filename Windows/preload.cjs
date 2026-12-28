const {contextBridge,ipcRenderer}=require('electron')
contextBridge.exposeInMainWorld('kadr',{
  call:(name,...args)=>ipcRenderer.invoke('kadr',name,...args),
  on:(event,fn)=>{if(['state','message','section','ink','drawing','overlay'].includes(event))ipcRenderer.on(event,(_,value)=>fn(value))}
})
