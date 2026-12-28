'use strict'
const fs=require('node:fs')
const path=require('node:path')
const {createHash,createPublicKey,verify}=require('node:crypto')
const {spawn}=require('node:child_process')
const repo='https://github.com/creatyvin/Kadr/releases/'
const feed=repo+'latest/download/Kadr-update.json'
const day=86400000
function requireOK(ok){if(!ok)throw Error('Проверка обновления не пройдена.')}
function version(s) {
  requireOK(typeof s==='string' && /^(?:0|[1-9]\d{0,4})(?:\.(?:0|[1-9]\d{0,4})){2}$/.test(s))
  return s.split('.').reduce((n,x)=>100000*n+Number(x),0)
}
function release(bytes,pin,current){
  requireOK(bytes.length<=16384)
  const envelope=JSON.parse(bytes)
  const payload=Buffer.from(envelope.payload,'base64')
  const key=createPublicKey({key:{kty:'OKP',crv:'Ed25519',x:Buffer.from(pin,'base64').toString('base64url')},format:'jwk'})
  requireOK(verify(null,payload,key,Buffer.from(envelope.signature,'base64')))
  const data=JSON.parse(payload)
  requireOK(data.channel==='Kadr-public-v1')
  const {size,sha256}=data.windows
  requireOK(Number.isSafeInteger(size) && size>0 && size<=350*1024*1024 && /^[0-9a-f]{64}$/.test(sha256))
  if(version(data.version)<=version(current))return null
  return {version:data.version,size,sha256,url:repo+'download/v'+data.version+'/Kadr-'+data.version+'-Windows-x64-Setup.exe'}
}
function fileOK(file,item) {
  try {
    const s=fs.lstatSync(file)
    if(!s.isFile() || s.size!==item.size)return false
    const fd=fs.openSync(file,'r'),buf=Buffer.alloc(1024*1024)
    try{
      const h=createHash('sha256')
      for(let n;(n=fs.readSync(fd,buf,0,buf.length,null))>0;)h.update(buf.subarray(0,n))
      return h.digest('hex')===item.sha256
    }finally{fs.closeSync(fd)}
  }catch{return false}
}
async function retrieve(url,limit,signal,consume){
  for(let i=0;i<6;i++) {
    const u=new URL(url)
    requireOK(u.protocol==='https:' && !u.port && !u.username && !u.password &&
      ['github.com','release-assets.githubusercontent.com','objects.githubusercontent.com'].includes(u.hostname))
    const result=await fetch(u,{redirect:'manual',signal,headers:{'Cache-Control':'no-cache'}})
    if([301,302,303,307,308].includes(result.status)){
      await result.body?.cancel()
      url=new URL(result.headers.get('location'),url).href
      continue
    }
    requireOK(result.status===200 && Number(result.headers.get('content-length')||0)<=limit)
    let size=0
    for await(const chunk of result.body){
      size+=chunk.length
      requireOK(size<=limit)
      await consume(chunk)
    }
    return
  }
  throw Error('Слишком много перенаправлений.')
}
class Updater {
  constructor(app,notify){
    this.app=app
    this.notify=notify
    this.current=app.getVersion()
    this.dir=path.join(app.getPath('userData'),'Updates')
    this.status='Проверяем раз в сутки. Установка при выходе из Kadr.'
    const key=path.join(__dirname,'UpdateKey.txt')
    if(fs.existsSync(key) && !fs.existsSync(path.join(__dirname,'GoogleDesktop.json'))){
      this.pin=fs.readFileSync(key,'utf8').trim()
    }
  }
  info(){return {current:this.current,supported:!!this.pin,status:this.status,busy:!!this.request,ready:this.ready?.version||''}}
  report(text){this.status=text;this.notify()}
  stop(){this.request?.abort();this.ready=null;this.report('Автообновление выключено.')}
  async check(){
    if(!this.pin || this.request || this.ready)return
    const ctrl=this.request=new AbortController()
    try {
      this.report('Ищем обновления…')
      const chunks=[]
      await retrieve(feed,16384,AbortSignal.any([ctrl.signal,AbortSignal.timeout(60000)]),x=>chunks.push(x))
      const item=release(Buffer.concat(chunks),this.pin,this.current)
      if(!item){this.report('Установлена последняя версия.');return}
      fs.mkdirSync(this.dir,{recursive:true})
      const file=path.join(this.dir,'Kadr-'+item.version+'.exe')
      if(!fileOK(file,item)){
        this.report('Загружаем Kadr '+item.version+'…')
        const tmp=file+'.partial'
        fs.rmSync(tmp,{force:true})
        const stream=await fs.promises.open(tmp,'wx')
        try {
          try {
            await retrieve(item.url,item.size,AbortSignal.any([ctrl.signal,AbortSignal.timeout(1800000)]),c=>stream.writeFile(c))
          }finally{await stream.close()}
          requireOK(fileOK(tmp,item))
          fs.renameSync(tmp,file)
        }finally{fs.rmSync(tmp,{force:true})}
      }
      ctrl.signal.throwIfAborted()
      this.ready={...item,file}
      this.report('Kadr '+item.version+' готов к установке.')
    }catch{
      if(!ctrl.signal.aborted)this.report('Не удалось получить или проверить обновление. Попробуйте позже.')
    }finally{this.request=null;this.notify()}
  }
  schedule(prefs,save){
    if(!this.pin)return
    const run=()=>{
      if(prefs.autoUpdate===false || Date.now()-Number(prefs.lastUpdateCheck||0)<day)return
      prefs.lastUpdateCheck=Date.now()
      save()
      void this.check()
    }
    setTimeout(run,20000).unref()
    setInterval(run,3600000).unref()
  }
  install(restart){
    const it=this.ready
    if(!it || !fileOK(it.file,it))return false
    const target=path.join(process.env.LOCALAPPDATA||'','Programs','Kadr','Kadr.exe')
    if(!this.app.isPackaged || process.execPath.toLowerCase()!==target.toLowerCase())return false
    const args=['/S','/KADRUPDATE']
    if(restart)args.push('/KADRRESTART')
    const child=spawn(it.file,args,{cwd:this.dir,detached:true,stdio:'ignore',windowsHide:true})
    child.on('error',()=>{})
    child.unref()
    return !!child.pid
  }
}
module.exports={Updater,release,fileOK,version}
