'use strict'
const {test}=require('node:test')
const crypto=require('node:crypto')
const {fileOK,release}=require('../updates.cjs')
const assert=require('node:assert/strict')
const fs=require('node:fs/promises')
const os=require('node:os')
const path=require('node:path')
const {YouTube,login,matches,sessionURL,desktopClient}=require('../youtube.cjs')
const {ZoomScan,isZoom,hasMp4Metadata,statMovie,sameFile}=require('../zoom.cjs')
const {savePNG}=require('../save.cjs')
const sample='Resources/Kadr-test.mp4'
test('Save asks for a PNG, keeps the crop on cancel, and only writes the chosen path',async t=>{
  const dir=await fs.mkdtemp(path.join(os.tmpdir(),'kadr-save-'))
  t.after(()=>fs.rm(dir,{recursive:true,force:true}))
  const suggested=path.join(dir,'Kadr.png'),chosen=path.join(dir,'другой файл.PNG')
  const image={toPNG:()=>Buffer.from('new image')},owner={isDestroyed:()=>false}
  let result={canceled:true}
  const dialog={showSaveDialog:async(win,options)=>{
    assert.equal(win,owner)
    assert.equal(options.defaultPath,suggested)
    assert.deepEqual(options.filters[0].extensions,['png'])
    return result
  }}
  await fs.writeFile(chosen,'original')
  assert.equal(await savePNG(dialog,owner,image,suggested),false)
  assert.equal(await fs.readFile(chosen,'utf8'),'original')
  result={canceled:false,filePath:path.join(dir,'other.jpg')}
  await assert.rejects(savePNG(dialog,owner,image,suggested),/png/)
  result={canceled:false,filePath:chosen}
  await assert.rejects(savePNG(dialog,owner,{toPNG:()=>{throw Error('encode')}},suggested),/encode/)
  assert.equal(await fs.readFile(chosen,'utf8'),'original')
  assert.equal(await savePNG(dialog,owner,image,suggested),true)
  assert.equal(await fs.readFile(chosen,'utf8'),'new image')
  assert.deepEqual(await fs.readdir(dir),[path.basename(chosen)])
})
test('updater only accepts signed, newer Kadr builds with the exact bytes',async()=>{
  const {publicKey,privateKey}=crypto.generateKeyPairSync('ed25519')
  const pin=publicKey.export({format:'jwk'}).x
  const bytes=await fs.readFile(sample)
  const windows={size:bytes.length,sha256:crypto.createHash('sha256').update(bytes).digest('hex')}
  const envelope=(version,channel='Kadr-public-v1',tamper=false)=>{
    const raw=Buffer.from(JSON.stringify({version,channel,windows}))
    const signature=crypto.sign(null,raw,privateKey).toString('base64')
    if(tamper)raw[15]^=1
    return JSON.stringify({payload:raw.toString('base64'),signature})
  }
  const signed=envelope('0.13.0')
  const update=release(signed,pin,'0.9.9')
  assert.equal(update.url,'https://github.com/creatyvin/Kadr/releases/download/v0.13.0/Kadr-0.13.0-Windows-x64-Setup.exe')
  assert(fileOK(sample,update))
  assert(!fileOK(sample,{...update,sha256:'f'.repeat(64)}))
  assert(!fileOK(sample,{...update,size:11}))
  assert.equal(release(signed,pin,'0.13.0'),null)
  assert.equal(release(signed,pin,'1.0.0'),null)
  for(const bad of [envelope('../'),envelope('1.2.3-beta'),envelope('1.2.3','other'),envelope('1.2.3',undefined,true)])
    assert.throws(()=>release(bad,pin,'0.12.0'))
})
const client={client_id:'test.apps.googleusercontent.com',client_secret:'fixture'}
test('public installers accept only Kadr Public and discard unrelated fields',async()=>{
  const {publicClient}=await import('../../Scripts/public-client.mjs')
  const source=project_id=>JSON.stringify({installed:{...client,project_id,refresh_token:'private'},web:{}})
  assert.deepEqual(JSON.parse(publicClient(source('kadr-public'))),{installed:{...client,project_id:'kadr-public'}})
  assert.deepEqual(desktopClient(source('kadr-public'),true),client)
  for(const id of [undefined,'kadr-desktop','personal']){
    assert.throws(()=>publicClient(source(id)))
    assert.throws(()=>desktopClient(source(id),true))
  }
})
test('public build imports only the Desktop registration and ignores endpoints',()=>{
  const raw=JSON.stringify({installed:{...client,auth_uri:'https://example.org',redirect_uris:['http://example.org']}})
  assert.deepEqual(desktopClient(raw),client)
  for(const bad of ['null','invalid',JSON.stringify({web:client}),JSON.stringify({installed:{...client,client_id:'test'}})])
    assert.throws(()=>desktopClient(bad),/Desktop app/)
})
const body=(data,code=200,headers={})=>new Response(JSON.stringify(data),{status:code,headers})
const profile=(id,n=0)=>({id,snippet:{title:'Twin',customUrl:'@'+id,thumbnails:{default:{url:'https://yt3.ggpht.com/image'}}},statistics:{subscriberCount:String(n)}})
test('Google: PKCE, loopback and state, no personal login',async()=>{
  let url
  const result=await login(client,async href=>{
    url=new URL(href)
    assert.equal(url.host,'accounts.google.com')
    assert.ok(!href.includes(client.client_secret))
    assert.equal(url.searchParams.get('prompt'),'select_account consent')
    assert.equal(url.searchParams.get('code_challenge_method'),'S256')
    const redirect=url.searchParams.get('redirect_uri')
    assert.equal(new URL(redirect).hostname,'127.0.0.1')
    assert.equal((await fetch(redirect+'?state=wrong&code=test')).status,400)
    await fetch(redirect+'?state='+url.searchParams.get('state')+'&code=test')
  },new AbortController().signal)
  assert.equal(result.code,'test')
  assert.ok(result.code_verifier.length>=43)
})
test('identity filter, multiple pages, reject bad sessions',async()=>{
  const api=new YouTube(client,async url=>body(url.includes('pageToken=')?{items:[profile('b',29)]}:{items:[profile('a')],nextPageToken:'next'}))
  const list=await api.profiles('token')
  assert.equal(list.length,2)
  assert.equal(list[0].count,'0')
  assert.equal(list[1].count,'29')
  assert.ok(matches(list[1],'@B') && !matches(list[0],'@b'))
  assert.throws(()=>sessionURL('https://www.googleapis.com.evil.example/upload/youtube/v3/videos'))
  assert.throws(()=>sessionURL('http://www.googleapis.com/upload/youtube/v3/videos'))
})
test('no upload on wrong or ambiguous channel',async()=>{
  for(const items of [[profile('other')],[profile('work'),profile('other')],[]]){
    let uploads=0
    const api=new YouTube(client,async url=>{
      if(url.includes('token'))return body({access_token:'token'})
      if(url.includes('/channels'))return body({items})
      uploads++;throw Error('wrong destination')
    })
    await assert.rejects(api.upload(sample,'work','refresh','demo',()=>{},new AbortController().signal))
    assert.equal(uploads,0)
  }
})
test('private YouTube request, resume after a failed transfer and confirm final status',async()=>{
  const bytes=await fs.readFile(sample)
  let attempts=0
  const api=new YouTube(client,async(url,request)=>{
    assert.equal(request.redirect,'manual')
    if(String(url).includes('/token'))return body({access_token:'yes'})
    if(String(url).includes('/channels'))return body({items:[profile('work')]})
    if(request.method==='POST'){
      assert.equal(JSON.parse(request.body).status.privacyStatus,'private')
      return body({},200,{location:'https://www.googleapis.com/upload/youtube/v3/videos?upload_id=test'})
    }
    assert.equal(request.method,'PUT')
    attempts++
    if(attempts===1)throw new TypeError('timeout')
    if(attempts===2){
      assert.ok(request.headers['Content-Range'].startsWith('bytes */'))
      return body({},308,{range:'bytes=0-127'})
    }
    assert.equal(request.headers.Authorization,undefined)
    assert.deepEqual(request.body,bytes.subarray(128))
    return body({id:'abc123xyz_0',snippet:{channelId:'work'},status:{privacyStatus:'private'}},201)
  })
  assert.equal(await api.upload(sample,'work','refresh','test',()=>{},new AbortController().signal),'https://youtu.be/abc123xyz_0')
  assert.equal(attempts,3)
})
test('Zoom: old, partial, duplicated, changed, renamed and symlinked recordings stay local',async t=>{
  const dir=await fs.mkdtemp(path.join(os.tmpdir(),'kadr-zoom-'))
  t.after(()=>fs.rm(dir,{recursive:true,force:true}))
  const folder=path.join(dir,'Meeting')
  await fs.mkdir(folder)
  const old=path.join(folder,'zoom_0.mp4'), recent=path.join(folder,'video12345.mp4')
  await fs.copyFile(sample,old)
  const since=(await fs.stat(old)).birthtimeMs
  await new Promise(resolve=>setTimeout(resolve,80))
  await fs.writeFile(recent,await fs.readFile(sample))
  await fs.copyFile(sample,path.join(dir,'random.mp4'))
  await fs.writeFile(path.join(dir,'video1.mp4'),'unfinished')
  if(process.platform!=='win32')await fs.symlink(recent,path.join(dir,'zoom_1.mp4'))
  const scan=new ZoomScan(), v=await statMovie(recent),later=Date.now()+30000
  assert.ok(await hasMp4Metadata(v.file,v.size))
  assert.ok(!isZoom('old-zoom_0.mp4'))
  assert.deepEqual(await scan.ready(dir,since,[],later),[])
  assert.deepEqual(await scan.ready(dir,since,[],Date.now()),[])
  assert.deepEqual(await scan.ready(dir,since,[],later),[v])
  assert.deepEqual(await scan.ready(dir,since,[v],later),[])
  await fs.appendFile(recent,'extra')
  assert.ok(!sameFile(await statMovie(recent),v))
})

const {MovieMarkup,relative}=require('../markup.cjs')
const {Scene,keys}=require('../ink.js')
const {EventEmitter}=require('node:events')
test('screen ink uses editor keys, constrained shapes, undo and clear',()=>{
  const scene=new Scene(1200,900)
  assert.deepEqual(keys,{KeyZ:'arrow',KeyA:'box',KeyQ:'pen'})
  for(const kind of Object.values(keys)){
    scene.apply({op:'start',kind,color:'#ffdb27',p:{x:100,y:100}})
    scene.apply({op:'move',shift:true,p:{x:130,y:125}})
    scene.apply({op:'move',shift:true,p:{x:150,y:95}})
    scene.apply({op:'end'})
  }
  assert.equal(scene.marks[0].points[1].y,100)
  assert.deepEqual(scene.marks[1].points[1],{x:150,y:50})
  assert.equal(scene.marks[2].points.length,3)
  scene.apply({op:'undo'});assert.equal(scene.marks.length,2)
  scene.apply({op:'redo'});assert.equal(scene.marks.length,3)
  scene.apply({op:'clear'})
  assert.equal(scene.marks.length,0)
  scene.apply({op:'click',p:{x:50,y:50}},100)
  scene.draw(null,0,0,560)
  assert.equal(scene.clicks.length,0)
})
test('only new press edges on the recorded display are highlighted and listeners stop on pause',async()=>{
  const bounds={x:-1280,y:140,width:1280,height:720}
  assert.deepEqual(relative({x:-880,y:240},bounds),{x:400,y:100})
  assert.equal(relative({x:0,y:250},bounds),undefined)
  const events=[]
  const win=Object.assign(new EventEmitter(),{
    webContents:Object.assign(new EventEmitter(),{send(){}}),
    setContentProtection(){},setIgnoreMouseEvents(value){this.passThrough=value},setAlwaysOnTop(){},
    loadFile(){},setBounds(){},showInactive(){},setFocusable(){},focus(){},isDestroyed(){return false},destroy(){}
  })
  const panel={webContents:{send:(event,data)=>events.push({event,data})},
    isDestroyed:()=>false,isVisible:()=>true,isMinimized:()=>false,isFocused:()=>false,moveTop(){},
    getBounds:()=>({...bounds,width:150,height:150})}
  let down=1,pos={x:-880,y:240},blocked=false
  const ink=new MovieMarkup({win,panel,display:{bounds},clicks:true,cursor:()=>pos,blocked:()=>blocked,buttons:()=>()=>down})
  try{
    await ink.open('fixture')
    function press(){down=0;ink.poll();down=1;ink.poll();ink.poll()}
    ink.poll();press()
    blocked=true;press();blocked=false
    pos={x:-1250,y:160};press()
    pos={x:300,y:150};press()
    assert.deepEqual(events.filter(e=>e.data?.op==='click').map(e=>e.data.p),[{x:400,y:100}])
    ink.edit(true)
    assert.equal(win.passThrough,false)
    ink.pause(true);ink.edit(true)
    assert.equal(win.passThrough,true)
    assert.equal(ink.drawing,false)
    ink.pause(false);ink.edit(true)
    assert.equal(ink.drawing,true)
    ink.command('done')
    assert.equal(win.passThrough,true)
  }finally{ink.stop()}
  assert.equal(ink.ready,false)
})
