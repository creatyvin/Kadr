// Run from the repository root. The private key never goes into a build folder.
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import { generateKeyPairSync, createPublicKey, createHash, sign, verify } from 'node:crypto'
import assert from 'node:assert/strict'
const dir=path.join(os.homedir(),'Library','Application Support','Kadr Releases')
const keyFile=path.join(dir,'update-ed25519.pem')
const pin='Resources/UpdateKey.txt'
if (process.argv[2]==='--init') {
  assert(!fs.existsSync(pin) && !fs.existsSync(keyFile),'A release key already exists')
  fs.mkdirSync(dir,{recursive:true,mode:0o700})
  const {privateKey,publicKey}=generateKeyPairSync('ed25519')
  fs.writeFileSync(keyFile,privateKey.export({format:'pem',type:'pkcs8'}),{mode:0o600,flag:'wx'})
  fs.writeFileSync(pin,Buffer.from(publicKey.export({format:'jwk'}).x,'base64url').toString('base64')+'\n',{flag:'wx'})
  console.log('Created a private release key outside the repository and its public pin.')
} else {
  assert(process.argv.length===2,'Use --init only for a new project')
  const version=JSON.parse(fs.readFileSync('Windows/package.json')).version
  assert(/^\d+\.\d+\.\d+$/.test(version))
  const out=path.join('dist/public','Kadr-'+version)
  const sums=fs.readFileSync(path.join(out,'SHA256SUMS.txt'),'utf8').trim().split('\n')
  function asset(suffix) {
    const name='Kadr-'+version+'-'+suffix
    const bytes=fs.readFileSync(path.join(out,name))
    const sha256=createHash('sha256').update(bytes).digest('hex')
    assert(sums.includes(sha256+'  '+name))
    return {size:bytes.length,sha256}
  }
  const payload=Buffer.from(JSON.stringify({channel:'Kadr-public-v1',version,
    mac:asset('macOS-Universal.dmg'),windows:asset('Windows-x64-Setup.exe')}))
  const priv=fs.readFileSync(keyFile)
  const pub=createPublicKey(priv)
  assert.equal(pub.asymmetricKeyType,'ed25519')
  assert.equal(pub.export({format:'jwk'}).x,Buffer.from(fs.readFileSync(pin,'utf8').trim(),'base64').toString('base64url'))
  const signature=sign(null,payload,priv)
  assert(verify(null,payload,pub,signature))
  fs.writeFileSync(path.join(out,'Kadr-update.json'),JSON.stringify({
    payload:payload.toString('base64'),signature:signature.toString('base64')
  })+'\n',{flag:'wx'})
  console.log('Verified signed public release',version)
}
