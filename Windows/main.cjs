'use strict'
const {app, BrowserWindow, Menu, Tray, ipcMain, screen, desktopCapturer, globalShortcut, clipboard,
       nativeImage, dialog, shell, safeStorage, session} = require('electron')
const path=require('node:path')
const fs=require('node:fs')
const {pathToFileURL}=require('node:url')
const {randomUUID}=require('node:crypto')
const {YouTube,login,matches,desktopClient}=require('./youtube.cjs')
const {ZoomScan,statMovie,sameFile}=require('./zoom.cjs')
const {Updater}=require('./updates.cjs')
const {MovieMarkup}=require('./markup.cjs')
const {savePNG}=require('./save.cjs')
let markup,capturedDisplay
const here=f=>path.join(__dirname,f)
const url=f=>pathToFileURL(here(f)).href
const config=path.join(app.getPath('userData'),'kadr.json')
const sample=app.isPackaged ? path.join(process.resourcesPath,'Kadr-test.mp4') : here('Kadr-test.mp4')
const publicBuild=fs.existsSync(here('UpdateKey.txt'))
const registration=here(publicBuild?'KadrPublicOAuth.json':'GoogleDesktop.json')
const bundled=fs.existsSync(registration) ? desktopClient(fs.readFileSync(registration,'utf8'),publicBuild) : null
const state={folders:{photo:path.join(app.getPath('pictures'),'Kadr'),movie:path.join(app.getPath('videos'),'Kadr'),zoom:''},
  kadr:{id:'',auto:false,since:0},zoom:{id:'',auto:false,since:0},channels:[],jobs:[],startup:false}
let panel,tray,exiting=false,recording=false,selectedDisplay,streamFile,uploading,signing,pending,scanBusy=false
let hotkey='Ctrl+Shift+9',videoKey='Ctrl+Shift+7',cameraKey='Ctrl+Shift+8'
const shots=new Map()
const zoom=new ZoomScan()
const updater=new Updater(app,update)
let restartForUpdate=false
function busyForUpdate(){return !!(recording || shots.size || signing || pending || uploading || state.jobs.some(j=>j.status==='queued'))}

function save() {
  const tmp=config+'.tmp'
  fs.writeFileSync(tmp,JSON.stringify(state))
  fs.renameSync(tmp,config)
  update()
}
function load() {
  fs.mkdirSync(path.dirname(config),{recursive:true})
  if(fs.existsSync(config)) Object.assign(state,JSON.parse(fs.readFileSync(config,'utf8')))
  for(const j of state.jobs) {
    if(j.status==='uploading' || j.status==='queued') {
      j.status='stopped'
      j.error='Передача прервана. Проверьте YouTube Studio перед повтором.'
    }
  }
  save()
}
function info() {
  return {...state,updates:updater.info(),channels:state.channels.map(({secret,...c})=>c),
    jobs:state.jobs.slice(0,40).map(({file,...j})=>({...j,name:path.basename(file)})),
    hotkey,videoKey,cameraKey,needsClient:!bundled,signing:!!signing,proposals:pending?.channels || [],
    target:pending?.target || '',displays:screen.getAllDisplays().map((d,i)=>({id:String(d.id),name:d.label || 'Экран '+(i+1)}))}
}
function send(event,...args){if(panel && !panel.isDestroyed()) panel.webContents.send(event,...args)}
function update(){if(panel) send('state',info())}
function alertUser(message){send('message',message); if(panel && !panel.isVisible() && tray) tray.displayBalloon?.({title:'Kadr',content:message})}
function focus(section) {
  if(!panel || panel.isDestroyed())return
  if(panel.isMinimized())panel.restore()
  panel.show()
  panel.focus()
  if(section)send('section',section)
}
function onceWindow(opts) {
  const win=new BrowserWindow({...opts,show:false,icon:here('Kadr.ico'),backgroundColor:opts.transparent?'#00000000':'#F3F6FB',
    webPreferences:{preload:here('preload.cjs'),contextIsolation:true,nodeIntegration:false,sandbox:true,
      backgroundThrottling:false,webSecurity:true,devTools:false}})
  win.webContents.setWindowOpenHandler(()=>({action:'deny'}))
  win.webContents.on('will-navigate',e=>e.preventDefault())
  win.webContents.on('will-attach-webview',e=>e.preventDefault())
  return win
}
async function snap(photo) {
  markup?.edit(false)
  const d=screen.getDisplayNearestPoint(screen.getCursorScreenPoint())
  let base
  if(photo)base=photo
  else{
    const thumb={width:Math.round(d.bounds.width*d.scaleFactor),height:Math.round(d.bounds.height*d.scaleFactor)}
    const sources=await desktopCapturer.getSources({types:['screen'],thumbnailSize:thumb})
    const source=sources.find(s=>s.display_id===String(d.id)) || (sources.length===1 && sources[0])
    if(!source || source.thumbnail.isEmpty())throw Error('Не удалось получить снимок экрана.')
    base=source.thumbnail.toDataURL()
  }
  const win=onceWindow({...d.bounds,frame:false,resizable:false,skipTaskbar:true,alwaysOnTop:true,hasShadow:false})
  shots.set(win.webContents.id,{win,base,photo:!!photo})
  const id=win.webContents.id
  win.on('closed',()=>shots.delete(id))
  win.once('ready-to-show',()=>{win.setBounds(d.bounds);win.setAlwaysOnTop(true,'screen-saver');win.show();win.focus()})
  await win.loadFile(here('editor.html'))
}
const stamp=()=>new Date(Date.now()-new Date().getTimezoneOffset()*60000).toISOString().slice(0,19).replace('T',' ').replaceAll(':','.')
function fileFor(kind,ext) {
  fs.mkdirSync(state.folders[kind],{recursive:true})
  const name='Kadr '+stamp()
  for(let n=0;n<10000;n++) {
    const file=path.join(state.folders[kind],name+(n?' ('+n+')':'')+'.'+ext)
    if(!fs.existsSync(file) && !fs.existsSync(file+'.part'))return file
  }
  throw Error('Выберите другую папку.')
}
function ident(id){const c=state.channels.find(c=>c.id===id); if(!c)throw Error('Выберите подключённый канал.');return c}
function access(c) {
  const data=safeStorage.decryptString(Buffer.from(c.secret,'base64'))
  if(data.startsWith('{')){
    const {client,refresh}=JSON.parse(data)
    return {api:new YouTube(client),refresh}
  }
  if(publicBuild || !bundled)throw Error('Для этого канала нужен повторный вход с исходным клиентом Google.')
  return {api:new YouTube(bundled),refresh:data}
}
async function authenticate(target) {
  if(signing)throw Error('Вход уже выполняется.')
  if(!safeStorage.isEncryptionAvailable())throw Error('Защищённое хранилище Windows недоступно.')
  const ctrl=signing=new AbortController()
  pending=null
  update()
  try {
    let client=bundled
    if(!client){
      const result=await dialog.showOpenDialog(panel,{title:'Выберите клиент Google для компьютера',
        properties:['openFile'],filters:[{name:'Desktop app',extensions:['json']}]})
      if(result.canceled || ctrl.signal.aborted)return
      const file=result.filePaths[0]
      if(fs.statSync(file).size>65536)throw Error('Выберите файл клиента Google Cloud.')
      client=desktopClient(fs.readFileSync(file,'utf8'))
    }
    const api=new YouTube(client)
    const request=await login(client,href=>shell.openExternal(href),ctrl.signal)
    const token=await api.token(request)
    if(!token.refresh_token)throw Error('Войдите повторно и предоставьте доступ к каналу.')
    const channels=await api.profiles(token.access_token)
    if(!ctrl.signal.aborted) {
      pending={channels,refresh:token.refresh_token,target:target.trim(),client}
      panel.flashFrame(true)
    }
  } finally {if(signing===ctrl)signing=null;update()}
}
async function confirmChannel(id){
  const g=pending
  const p=g?.channels.find(c=>c.id===id)
  if(!p || !matches(p,g.target))throw Error('Google вернул другой канал. Проверьте псевдоним.')
  const {channel}=await new YouTube(g.client).authorize(id,g.refresh)
  if(pending!==g || !matches(channel,g.target))throw Error('Подключение отменено или канал изменился.')
  const grant=bundled && !publicBuild ? g.refresh : JSON.stringify({client:g.client,refresh:g.refresh})
  const secret=safeStorage.encryptString(grant).toString('base64')
  state.channels=[...state.channels.filter(c=>c.id!==id),{...channel,secret}]
  for(const k of ['kadr','zoom'])if(!state[k].id && !state[k].auto)state[k].id=id
  pending=null
  save()
}
function dropChannel(id){
  if(uploading?.channel===id)throw Error('Дождитесь окончания загрузки.')
  state.channels=state.channels.filter(c=>c.id!==id)
  for(const k of ['kadr','zoom'])if(state[k].id===id)state[k]={id:'',auto:false,since:0}
  state.jobs=state.jobs.filter(j=>j.channel!==id)
  save()
}
function stopAuto(source){
  state[source].auto=false
  if(uploading?.source===source && uploading.auto)uploading.ctrl.abort()
  for(const j of state.jobs)if(j.auto && j.source===source && j.status==='queued')j.status='stopped'
}
async function queue(file,source,channel,auto=false,meta=null) {
  ident(channel)
  const v=meta || await statMovie(file)
  if(!v)throw Error('Файл недоступен.')
  if(auto && (!state[source].auto || state[source].id!==channel || v.birth<=state[source].since))return
  const prev=state.jobs.find(j=>j.file===file && (source==='test'?j.channel===channel:j.birth===v.birth))
  if(prev) {
    if(prev.link){clipboard.writeText(prev.link);alertUser('Файл уже загружен. Ссылка скопирована.')}
    else alertUser('Этот файл уже есть в очереди.')
    return
  }
  const title=source==='test'?'Kadr — проверка закрытой загрузки (3 секунды)':(source==='zoom'?'Zoom':'Kadr')+' · '+stamp()
  state.jobs.unshift({...v,source,channel,title,auto,key:randomUUID(),status:'queued'})
  save()
  void pump()
}
async function pump(){
  if(uploading || exiting)return
  const j=state.jobs.findLast(j=>j.status==='queued')
  if(!j)return
  const ctrl=new AbortController()
  uploading={ctrl,...j}
  j.status='uploading';j.progress=0;save()
  try {
    const c=ident(j.channel)
    if(!sameFile(j,await statMovie(j.file)))throw Error('Файл изменился. Передача остановлена.')
    if(j.auto && (!state[j.source].auto || state[j.source].id!==j.channel || j.birth<=state[j.source].since))throw Error('Изменилось правило загрузки.')
    const {api,refresh}=access(c)
    j.link=await api.upload(j.file,c.id,refresh,j.title,p=>{j.progress=p;update()},ctrl.signal)
    j.status='finished'
    clipboard.writeText(j.link)
    alertUser('Закрытое видео загружено. Ссылка скопирована.')
  }catch(e){j.error=ctrl.signal.aborted?'Загрузка остановлена.':e.message;j.status='stopped';alertUser('Проверьте очередь YouTube.')}
  finally {uploading=null;save();void pump()}
}
async function scan(){
  if(scanBusy || !state.zoom.auto || !state.folders.zoom)return
  scanBusy=true
  try {
    const rule=state.zoom,folder=state.folders.zoom
    for(const v of await zoom.ready(folder,rule.since,state.jobs)){
      if(state.zoom!==rule || !rule.auto || folder!==state.folders.zoom)break
      await queue(v.file,'zoom',rule.id,true,v)
    }
  }catch(e){send('message','Проверьте папку Zoom. '+e.message)}
  finally{scanBusy=false}
}
function toggleCompact(value){
  if(value){
    panel.setContentProtection(true)
    panel.setMinimumSize(456,96)
    panel.setSize(476,136)
    panel.setAlwaysOnTop(true)
  }else{
    panel.setAlwaysOnTop(false)
    panel.setContentProtection(false)
    panel.setMinimumSize(720,580)
    panel.setSize(860,710)
    panel.center()
  }
}
async function beginMovie(ext,desktop){
  if(recording || !['mp4','webm'].includes(ext))throw Error('Не удалось начать запись.')
  const dest=fileFor('movie',ext), tmp=dest+'.part'
  const fd=fs.openSync(tmp,'wx')
  streamFile={dest,tmp,fd}
  recording=true
  toggleCompact(true)
  if(!desktop)return
  try{
    // Older Windows versions black out protected windows instead of excluding them.
    if(process.platform==='win32'&&Number(require('node:os').release().split('.')[2])<19041)
      throw Error('Требуется Windows 10 2004 или новее.')
    const display=screen.getAllDisplays().find(d=>String(d.id)===capturedDisplay)
    if(!display)throw Error('Дисплей недоступен.')
    const win=onceWindow({...display.bounds,transparent:true,frame:false,resizable:false,skipTaskbar:true,
      hasShadow:false,focusable:false,enableLargerThanScreen:true})
    markup=new MovieMarkup({win,panel,display,clicks:state.clicks!==false,
      cursor:()=>screen.getCursorScreenPoint(),blocked:()=>shots.size>0})
    await markup.open(here('markup.html'))
    if(!markup.buttons)alertUser('Подсветка кликов недоступна. Можно продолжить рисовать.')
  }catch{
    stopMarkup()
    alertUser('Не удалось включить рисование и подсветку кликов.')
  }
}
function stopMarkup(){
  markup?.stop()
  markup=null
}
function toggleDrawing(){
  if(markup?.ready)markup.edit(!markup.drawing)
  else focus('record')
}
async function finishMovie(discard=false,normal=false){
  stopMarkup()
  if(!streamFile)return
  const {fd,tmp,dest}=streamFile
  streamFile=null;recording=false
  toggleCompact(false)
  fs.closeSync(fd)
  if(discard){fs.unlinkSync(tmp);return}
  if(fs.existsSync(dest))throw Error('Такой файл уже существует. Ваша запись сохранена в '+tmp)
  fs.renameSync(tmp,dest)
  const v=await statMovie(dest)
  if(!v)throw Error('Запись пуста. Проверьте устройство.')
  if(normal && state.kadr.auto && v.birth>state.kadr.since)await queue(dest,'kadr',state.kadr.id,true,v)
  return dest
}
let latest=''
const actions={
  info,
  autoUpdate:value=>{
    state.autoUpdate=!!value
    if(value)void updater.check()
    else updater.stop()
    save()
  },
  checkUpdate:()=>updater.check(),
  restartUpdate:()=>{
    if(!updater.ready)return
    if(busyForUpdate())throw Error('Сначала завершите съёмку, редактирование, вход или загрузку.')
    restartForUpdate=true
    app.quit()
  },
  screenshot:()=>snap(),
  photo:data=>{if(typeof data==='string' && data.startsWith('data:image/png;base64,'))return snap(data)},
  display:id=>{selectedDisplay=String(id)},
  start:(ext,desktop)=>beginMovie(ext,desktop),
  draw:toggleDrawing,
  endDrawing:()=>markup?.edit(false),
  clicks:()=>{
    if(!markup?.ready||!markup.buttons)return
    state.clicks=markup.clicks=!markup.clicks
    markup.sync()
    save()
  },
  pauseDrawing:value=>markup?.pause(!!value),
  stopDrawing:stopMarkup,
  chunk:bytes=>{if(!streamFile || !(bytes instanceof Uint8Array))throw Error('Запись остановлена.')
    let i=0;while(i<bytes.length)i+=fs.writeSync(streamFile.fd,bytes,i,bytes.length-i)},
  finish:async (discard,normal)=>{latest=await finishMovie(discard,normal);return latest && path.basename(latest)},
  play:()=>latest && shell.openPath(latest),
  latest:id=>{if(latest)return queue(latest,'kadr',id)},
  minimize:()=>panel.minimize(),
  folder:async key=>{
    if(!['movie','photo','zoom'].includes(key))return
    const result=await dialog.showOpenDialog(panel,{properties:['openDirectory','createDirectory'],defaultPath:state.folders[key] || app.getPath('documents')})
    if(!result.canceled){
      if(key==='zoom')stopAuto('zoom')
      state.folders[key]=result.filePaths[0]
      save()
    }
  },
  showFolder:key=>{if(['movie','photo','zoom'].includes(key)&&state.folders[key]){
    fs.mkdirSync(state.folders[key],{recursive:true});shell.openPath(state.folders[key])}},
  startup:value=>{app.setLoginItemSettings({name:'com.creatyvin.Kadr',openAtLogin:!!value,args:['--tray']});state.startup=!!value;save()},
  connect:authenticate,
  cancel:()=>{signing?.abort();pending=null;update()},
  confirm:confirmChannel,
  drop:dropChannel,
  refresh:async()=>{
    for(const c of state.channels){
      const {api,refresh}=access(c)
      const {channel}=await api.authorize(c.id,refresh)
      if(state.channels.includes(c))Object.assign(c,channel)
      save()
    }
  },
  open:key=>{
    const links={switch:'https://www.youtube.com/channel_switcher',defaults:'https://www.youtube.com/account_advanced',
      privacy:'https://kadr.creatyvin.com/privacy/',google:'https://policies.google.com/privacy',terms:'https://www.youtube.com/t/terms',
      revoke:'https://myaccount.google.com/connections',studio:'https://studio.youtube.com/'}
    if(Object.hasOwn(links,key))return shell.openExternal(links[key])
  },
  rule:async(source,id,auto)=>{
    if(!['zoom','kadr'].includes(source))return
    const c=ident(id)
    if(auto && source==='zoom' && !state.folders.zoom)throw Error('Сначала выберите папку Zoom.')
    if(auto && !await ask('Автозагрузка · '+source,'Загружать только новые записи в закрытом режиме на '+c.name+' '+c.handle+' (…'+id.slice(-6)+')? Получите согласие участников.')){update();return}
    stopAuto(source)
    state[source]={id,auto:!!auto,since:Date.now()}
    save()
  },
  upload:async id=>{
    ident(id)
    const f=await dialog.showOpenDialog(panel,{properties:['openFile'],filters:[{name:'Видео',extensions:['mp4','webm']}]})
    if(!f.canceled)await queue(f.filePaths[0],'manual',id)
  },
  test:id=>queue(sample,'test',id),
  copy:key=>{const j=state.jobs.find(j=>j.key===key);if(j?.link){clipboard.writeText(j.link);alertUser('Ссылка скопирована.')}},
  retry:async key=>{
    const j=state.jobs.find(j=>j.key===key)
    if(j?.status==='stopped' && await ask('Повторить загрузку?','Сначала проверьте YouTube Studio. Если видео уже загружено, появится дубликат. Канал '+ident(j.channel).name+' '+ident(j.channel).handle)){
      j.auto=false;j.status='queued';delete j.error;save();void pump()
    }
  }
}
async function ask(title,message){
  return (await dialog.showMessageBox(panel,{type:'question',title,message,buttons:['Отмена','Подтвердить'],defaultId:0,cancelId:0})).response===1
}
ipcMain.handle('kadr',async (e,key,...args)=>{
  if(e.senderFrame !== e.sender.mainFrame)throw Error('Недоступно.')
  if(e.sender===markup?.win?.webContents&&e.senderFrame.url===url('markup.html')){
    return markup.command(key,args[0])
  }
  const s=shots.get(e.sender.id)
  if(s && e.senderFrame.url===url('editor.html')){
    if(key==='shot')return {data:s.base,photo:s.photo}
    if(key==='end'){
      const [action,data]=args
      if(action==='copy' || action==='save'){
        const image=nativeImage.createFromDataURL(data)
        if(image.isEmpty())throw Error('Пустой снимок.')
        if(action==='copy')clipboard.writeImage(image)
        else {
          let suggestion
          try{suggestion=fileFor('photo','png')}
          catch{suggestion=path.join(app.getPath('pictures'),'Kadr '+stamp()+'.png')}
          if(!await savePNG(dialog,s.win,image,suggestion))return
        }
      }
      if(!s.win.isDestroyed())s.win.close()
    }
    return
  }
  if(e.sender!==panel.webContents || e.senderFrame.url!==url('index.html') || !Object.hasOwn(actions,key))throw Error('Недоступно.')
  return actions[key](...args)
})
function boot(){
  app.setAppUserModelId('com.creatyvin.Kadr')
  load()
  panel=onceWindow({width:860,height:710,minWidth:720,minHeight:580,title:'Kadr',autoHideMenuBar:true})
  Menu.setApplicationMenu(null)
  panel.on('close',e=>{if(!exiting){e.preventDefault();if(!recording)panel.hide();else panel.minimize()}})
  panel.webContents.on('render-process-gone',()=>{
    if(recording)void finishMovie(false,false).catch(()=>{})
    if(!exiting)panel.reload()
  })
  const local=(wc)=>wc===panel.webContents && wc.getURL()===url('index.html')
  const ses=session.defaultSession
  ses.setPermissionRequestHandler((wc,p,cb)=>cb(local(wc)&&['media','display-capture'].includes(p)))
  ses.setPermissionCheckHandler((wc,p)=>local(wc)&&['media','display-capture'].includes(p))
  ses.setDisplayMediaRequestHandler(async (request,cb)=>{
    try{
      if(request.frame!==panel.webContents.mainFrame || !local(panel.webContents))return cb({})
      const screens=await desktopCapturer.getSources({types:['screen'],thumbnailSize:{width:0,height:0}})
      const screen=screens.find(s=>s.display_id===selectedDisplay) || (screens.length===1 && screens[0])
      if(!screen)return cb({})
      capturedDisplay=screen.display_id||selectedDisplay
      cb({video:screen})
    }catch{cb({})}
  })
  tray=new Tray(here('Kadr.ico'))
  tray.setToolTip('Kadr')
  tray.on('click',()=>focus())
  const capture=()=>snap().catch(e=>{focus();alertUser(e.message)})
  if(!globalShortcut.register(hotkey,capture))hotkey=''
  if(!globalShortcut.register(videoKey,toggleDrawing))videoKey=''
  if(!globalShortcut.register(cameraKey,()=>focus('photo')))cameraKey=''
  tray.setContextMenu(Menu.buildFromTemplate([
    {label:'Снимок экрана   '+hotkey,click:capture},
    {label:'Запись   '+videoKey,click:()=>focus('record')},
    {label:'Фото   '+cameraKey,click:()=>focus('photo')},
    {label:'YouTube и Zoom',click:()=>focus('youtube')},
    {label:'Настройки',click:()=>focus('settings')},{type:'separator'},
    {label:'Выйти',click:()=>app.quit()}]))
  panel.once('ready-to-show',()=>{if(!process.argv.includes('--tray'))focus()})
  panel.loadFile(here('index.html'))
  updater.schedule(state,save)
  setInterval(scan,12000)
  screen.on('display-added',update)
  screen.on('display-removed',(_,display)=>{
    if(markup?.display.id===display.id)stopMarkup()
    update()
  })
  screen.on('display-metrics-changed',(_,display,changes)=>{
    if(markup?.display.id===display.id&&changes.some(k=>['bounds','scaleFactor','rotation'].includes(k))){
      stopMarkup()
      alertUser('Параметры дисплея изменились. Для рисования начните новую запись.')
    }
  })
}
if(!app.requestSingleInstanceLock())app.quit()
else{
  app.on('second-instance',()=>focus())
  app.on('before-quit',e=>{
    if(recording){e.preventDefault();focus();alertUser('Остановите запись перед выходом.');return}
    if(updater.ready && (restartForUpdate || state.autoUpdate!==false) && !busyForUpdate() && !exiting){
      if(!updater.install(restartForUpdate) && restartForUpdate){
        restartForUpdate=false
        e.preventDefault()
        alertUser('Установите обновление вручную из выпуска Kadr на GitHub.')
        return
      }
    }
    exiting=true
    signing?.abort()
    uploading?.ctrl.abort()
    globalShortcut.unregisterAll()
  })
  app.whenReady().then(boot).catch(e=>{dialog.showErrorBox('Kadr',e.message);app.exit(1)})
}
