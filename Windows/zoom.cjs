'use strict'
const fs = require('node:fs/promises')
const path = require('node:path')

function isZoom(name) {return /^(video_?\d+|zoom(_?\d+)?)\.mp4$/i.test(name)}

async function statMovie(file) {
  const stat=await fs.lstat(file)
  if (!stat.isFile() || stat.isSymbolicLink() || !stat.size) return null
  return {file, birth:stat.birthtimeMs, size:stat.size, mtime:stat.mtimeMs}
}
function sameFile(a,b) {return !!a && !!b && a.file===b.file && a.size===b.size && a.birth===b.birth && a.mtime===b.mtime}
async function hasMp4Metadata(file, size) {
  const fd=await fs.open(file,'r')
  try {
    let pos=0, moov=false, mdat=false
    const header=Buffer.alloc(16)
    for (let i=0;i<4096 && pos+8<=size;i++) {
      const n=(await fd.read(header,0,16,pos)).bytesRead
      if(n<8)return false
      let length=header.readUInt32BE(0)
      const kind=header.toString('ascii',4,8)
      if (length===1) { if(n<16)return false; length=Number(header.readBigUInt64BE(8)) }
      if(length<8 || pos+length>size)return false
      moov ||= kind==='moov'
      mdat ||= kind==='mdat'
      pos+=length
      if(moov && mdat)return true
    }
    return false
  } finally {await fd.close()}
}
class ZoomScan {
  previous = new Map()
  async ready(folder,since,known,now=Date.now()) {
    const next=new Map(), ready=[]
    const list=async (dir, root) => {
      for (const entry of await fs.readdir(dir,{withFileTypes:true})) {
        if(entry.isSymbolicLink() || entry.name.startsWith('.'))continue
        const file=path.join(dir,entry.name)
        if(root && entry.isDirectory()) {await list(file,false).catch(()=>{});continue}
        if(!entry.isFile() || !isZoom(entry.name))continue
        const v=await statMovie(file).catch(()=>null)
        if(!v || v.birth<=since || known.some(j=>j.file===file && j.birth===v.birth))continue
        next.set(file,v)
        if(now-v.mtime>=24000 && sameFile(v,this.previous.get(file)) && await hasMp4Metadata(file,v.size).catch(()=>false))ready.push(v)
      }
    }
    await list(folder,true)
    this.previous=next
    return ready
  }
}
module.exports={ZoomScan,statMovie,sameFile,isZoom,hasMp4Metadata}
