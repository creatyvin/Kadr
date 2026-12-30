'use strict'
const fs=require('node:fs/promises')
const path=require('node:path')
const {randomUUID}=require('node:crypto')

async function savePNG(dialog,owner,image,defaultPath){
  const {canceled,filePath}=await dialog.showSaveDialog(owner,{
    title:'Сохранить изображение',defaultPath,filters:[{name:'PNG',extensions:['png']}]
  })
  if(canceled || !filePath || owner.isDestroyed())return false
  if(path.extname(filePath).toLowerCase()!=='.png')throw Error('Выберите имя файла с расширением .png.')
  // Only replace the confirmed file once the entire image is on disk.
  const staged=path.join(path.dirname(filePath),'.Kadr-'+randomUUID()+'.tmp')
  try{
    await fs.writeFile(staged,image.toPNG(),{flag:'wx'})
    await fs.rename(staged,filePath)
  }catch(error){
    if(error.code!=='EEXIST')await fs.unlink(staged).catch(()=>{})
    throw error
  }
  return true
}

module.exports={savePNG}
