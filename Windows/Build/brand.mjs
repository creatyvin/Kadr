import fs from 'node:fs'
import path from 'node:path'
import {NtExecutable,NtExecutableResource} from 'pe-library'
import {Resource,Data} from 'resedit'
import assert from 'node:assert/strict'
const dir=process.argv[2]
const root=process.env.KADR_PUBLIC==='1'?'.build/share/public':'.build/share'
const original=path.join(dir,'electron.exe')
const exe=NtExecutable.from(fs.readFileSync(original),{ignoreCert:true})
const res=NtExecutableResource.from(exe)
const icon=Data.IconFile.from(fs.readFileSync(path.join(root,'payload/Kadr.ico')))
const groups=Resource.IconGroupEntry.fromEntries(res.entries)
assert.ok(groups.length)
for (const group of groups)Resource.IconGroupEntry.replaceIconsForResource(res.entries,group.id,group.lang,icon.icons.map(item=>item.data))
const versions=Resource.VersionInfo.fromEntries(res.entries)
assert.ok(versions.length)
for (const version of versions) {
  for (const language of version.getAllLanguagesForStringValues()) {
    version.setFileVersion('0.15.0.0',language.lang)
    version.setProductVersion('0.15.0.0',language.lang)
    version.setStringValues(language,{ProductName:'Kadr',FileDescription:'Kadr',CompanyName:'Kadr contributors',
      LegalCopyright:'Copyright 2026 Kadr contributors',InternalName:'Kadr',OriginalFilename:'Kadr.exe'})
  }
  version.outputToResourceEntries(res.entries)
}
res.outputResource(exe)
fs.writeFileSync(path.join(dir,'Kadr.exe'),Buffer.from(exe.generate()))
fs.unlinkSync(original)
const list=fs.readdirSync(dir,{recursive:true}).sort().reverse()
const clean=[]
for(const item of list) {
  assert.ok(/^[A-Za-z0-9 ._+/-]+$/.test(item) && !item.includes('..'))
  const status=fs.lstatSync(path.join(dir,item))
  assert.ok(status.isFile()||status.isDirectory())
  clean.push((status.isDirectory()?'RMDir':'Delete')+' "$INSTDIR\\'+item.replaceAll('/','\\')+'"')
}
fs.writeFileSync(path.join(root,'uninstall.nsh'),clean.join('\n')+'\n')
console.log('Verified Windows package entries:',list.length)
