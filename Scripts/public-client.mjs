import fs from 'node:fs'
import path from 'node:path'
import {pathToFileURL} from 'node:url'
import {desktopClient} from '../Windows/youtube.cjs'

// Only the installed-app registration is distributable. Never copy a source
// file as-is: endpoints, user grants and additional keys must stay out.
export function publicClient(raw) {
  const client=desktopClient(raw,true)
  return JSON.stringify({installed:{project_id:'kadr-public',...client}})
}

export function configurePublic(directory,check=false) {
  if(fs.existsSync(path.join(directory,'GoogleDesktop.json')))
    throw Error('Team registration in public build')
  const target=path.join(directory,'KadrPublicOAuth.json')
  const source=process.env.KADR_PUBLIC_OAUTH
  if(!source){
    if(fs.existsSync(target))throw Error('Unexpected public registration. Use a clean staging directory.')
    return false
  }
  const data=publicClient(fs.readFileSync(source,'utf8'))
  if(check){
    if(fs.readFileSync(target,'utf8')!==data)throw Error('Incorrect public registration')
  }else{
    fs.writeFileSync(target,data,{mode:0o644})
  }
  return true
}

if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href)
  configurePublic(process.argv[2],process.argv[3]==='--check')
