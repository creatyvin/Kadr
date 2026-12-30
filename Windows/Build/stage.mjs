import fs from 'node:fs'
import path from 'node:path'
import assert from 'node:assert/strict'
import {createPackage, listPackage,extractFile} from '@electron/asar'
import {configurePublic} from '../../Scripts/public-client.mjs'

const isPublic=process.env.KADR_PUBLIC==='1'
const root=isPublic?'.build/share/public':'.build/share'
const res=path.join(root,'payload')
fs.mkdirSync(res,{recursive:true})
const files=['app.css','app.js','ink.js','markup.html','markup.js','markup.cjs','editor.html','editor.js','index.html','main.cjs','package.json','preload.cjs','recorder.js','save.cjs','youtube.cjs','zoom.cjs','updates.cjs']
for(const f of files)fs.copyFileSync('Windows/'+f,path.join(res,f))
for(const f of ['GoogleMark.png','Kadr-test.mp4'])fs.copyFileSync('Resources/'+f,path.join(res,f))
if(!isPublic){
  const oauth=JSON.parse(fs.readFileSync('dist/Kadr.app/Contents/Resources/GoogleDesktop.json')).installed
  assert.equal(oauth.project_id,'kadr-desktop')
  assert.ok(oauth.client_id.endsWith('.apps.googleusercontent.com') && oauth.client_secret)
  fs.writeFileSync(path.join(res,'GoogleDesktop.json'),JSON.stringify({installed:{client_id:oauth.client_id,client_secret:oauth.client_secret,project_id:oauth.project_id}}))
}else {
  configurePublic(res)
  fs.copyFileSync('Resources/UpdateKey.txt',path.join(res,'UpdateKey.txt'))
}
fs.copyFileSync('LICENSE',path.join(res,'LICENSE'))
const images=[16,32,64,128,256].map(size=>{
  const name=size===64?'icon_32x32@2x.png':'icon_'+size+'x'+size+'.png'
  const img=fs.readFileSync('.build/AppIcon.iconset/'+name)
  assert.equal(img.readUInt32BE(16),size)
  return img
})
const header=Buffer.alloc(6+16*images.length)
header.writeUInt16LE(1,2)
header.writeUInt16LE(images.length,4)
let pos=header.length
images.forEach((v,i)=>{
  const o=6+i*16
  header[o]=header[o+1]=v.readUInt32BE(16)%256
  header.writeUInt16LE(1,o+4)
  header.writeUInt16LE(32,o+6)
  header.writeUInt32LE(v.length,o+8)
  header.writeUInt32LE(pos,o+12)
  pos+=v.length
})
fs.writeFileSync(path.join(res,'Kadr.ico'),Buffer.concat([header,...images]))
fs.writeFileSync(path.join(res,'logo.png'),images[3])
const archive=path.join(root,'app.asar')
await createPackage(res,archive)
const allowed=[...files,'Kadr.ico','logo.png','GoogleMark.png','Kadr-test.mp4','LICENSE']
if(!isPublic)allowed.push('GoogleDesktop.json')
if(isPublic)allowed.push('UpdateKey.txt')
if(isPublic && process.env.KADR_PUBLIC_OAUTH)allowed.push('KadrPublicOAuth.json')
assert.deepEqual(listPackage(archive).map(x=>x.slice(1)).sort(),allowed.sort())
for(const f of allowed)assert.ok(extractFile(archive,f).equals(fs.readFileSync(path.join(res,f))),f)
console.log('Verified application resources:',allowed.length)
