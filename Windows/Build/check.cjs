'use strict'
const {test}=require('node:test')
const assert=require('node:assert/strict')
const fs=require('node:fs/promises')
const os=require('node:os')
const path=require('node:path')
const {YouTube,login,matches,sessionURL,desktopClient}=require('../youtube.cjs')
const {ZoomScan,isZoom,hasMp4Metadata,statMovie,sameFile}=require('../zoom.cjs')
const sample='Resources/Kadr-test.mp4'
const client={client_id:'test.apps.googleusercontent.com',client_secret:'fixture'}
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
