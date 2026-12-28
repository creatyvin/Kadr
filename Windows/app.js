'use strict'
const $=id=>document.getElementById(id)
const call=window.kadr.call
let model,toastTimer,view='record'
function message(t){
  $('toast').textContent=String(t).replace(/^Error invoking remote method '[^']+': Error: /,'')
  $('toast').hidden=false
  clearTimeout(toastTimer)
  toastTimer=setTimeout(()=>$('toast').hidden=true,6500)
}
window.addEventListener('unhandledrejection',e=>{e.preventDefault();message(e.reason?.message||'Проверьте настройки.')})
function section(id) {
  if(document.body.classList.contains('compact'))return
  const takePhoto=id==='photo'
  if(takePhoto)id='record'
  view=id
  for(const s of document.querySelectorAll('section'))s.hidden=s.id!==id
  for(const b of document.querySelectorAll('nav button'))b.classList.toggle('selected',b.dataset.view===id)
  window.scrollTo(0,0)
  if(takePhoto)$('photo').click()
}
function node(tag,text,css) {
  const el=document.createElement(tag)
  if(text!=null)el.textContent=text
  if(css)el.className=css
  return el
}
function button(label,fn,css){const b=node('button',label,css);b.onclick=fn;return b}
function title(c) {
  return [c.name,c.handle,c.count===null?'Подписчики скрыты':'Подписчики: '+Number(c.count).toLocaleString('ru-RU'),'…'+c.id.slice(-6)].filter(Boolean).join(' · ')
}
function identity(c) {
  const box=node('div',null,'identity')
  const fallback=node('div',c.name[0],'avatar')
  if(c.avatar){
    const pic=node('img');pic.alt='';pic.referrerPolicy='no-referrer'
    pic.onerror=()=>pic.replaceWith(fallback)
    pic.src=c.avatar
    box.append(pic)
  }else box.append(fallback)
  const desc=node('div')
  desc.append(node('b',c.name+'   ·   …'+c.id.slice(-6)),node('small',[c.handle,c.count===null?'Подписчики скрыты':'Подписчики: '+Number(c.count).toLocaleString('ru-RU')].filter(Boolean).join('   ·   ')))
  box.append(desc);box.title=title(c)
  return box
}
function populate(select,list,current) {
  select.replaceChildren()
  if(!list.length)select.add(new Option('Подключите канал',''))
  for(const c of list)select.add(new Option(title(c),c.id))
  if(list.some(c=>c.id===current))select.value=current
  select.disabled=!list.length
}
const labelFor=id=>{const c=model.channels.find(c=>c.id===id);return c?title(c):'Нет канала'}
const approved=(channel,what)=>confirm(what+'\n\n'+labelFor(channel)+'\nДоступ закрытый. Оригинал останется на компьютере.\n\nПодтвердите, что у вас есть право на загрузку и видео соответствует условиям YouTube.')
let lastDetails=''
function render(data) {
  model=data
  const channels=data.channels
  const signature=JSON.stringify({...data,jobs:undefined})
  if(signature!==lastDetails){
    lastDetails=signature
    const keys=[data.hotkey||'Занято',data.videoKey||'Занято',data.cameraKey||'Занято']
    $('keys').textContent='Снимок экрана  ·  '+keys[0]
    $('allkeys').textContent='Снимок  '+keys[0]+'     /     Запись  '+keys[1]+'     /     Фото  '+keys[2]
    const prev=$('monitor').value
    $('monitor').replaceChildren()
    for(const d of data.displays)$('monitor').add(new Option(d.name,d.id))
    if(data.displays.some(d=>d.id===prev))$('monitor').value=prev
    $('startup').checked=data.startup
    $('ownClient').hidden=!data.needsClient
    const u=data.updates
    $('version').textContent='Kadr '+u.current+' · Windows x64 · Предварительная версия'
    $('updateCard').hidden=!u.supported
    $('autoUpdate').checked=data.autoUpdate!==false
    $('updateText').textContent=u.status
    $('checkUpdate').disabled=u.busy
    $('checkUpdate').hidden=!!u.ready
    $('restartUpdate').hidden=!u.ready
    for(const key of ['photo','movie','zoom']){
      $(key+'Path').textContent=data.folders[key]||'Папка не выбрана'
      $(key+'Path').title=data.folders[key]
    }
    $('channels').replaceChildren()
    if(!channels.length)$('channels').append(node('p','Войдите через Google, чтобы загружать записи на свой канал. Снимки и видео можно сохранять и без входа.'))
    for(const c of channels){
      const row=node('div',null,'line')
      row.append(identity(c),button('Проверить…',()=>{if(approved(c.id,'Отправить встроенную заставку Kadr длиной 3 секунды?'))return call('test',c.id)}),
        button('Отключить',()=>{if(confirm('Убрать доступ и очередь из Kadr? Файлы и ролики на YouTube останутся.\n'+title(c)))return call('drop',c.id)},'link'))
      $('channels').append(row)
    }
    $('refresh').disabled=!channels.length
    for(const id of ['manual','lastChannel'])populate($(id),channels,$(id).value||data.kadr.id)
    $('upload').disabled=$('sendLatest').disabled=!channels.length
    $('destination').textContent=data.kadr.auto?'Автозагрузка · Закрыто · '+labelFor(data.kadr.id):'Видео сохранится на компьютере. Загрузка на YouTube вручную.'
    $('rules').replaceChildren()
    for(const key of ['kadr','zoom']){
      const row=node('div',null,'line'),select=node('select'),label=node('label',null,'check'),box=node('input')
      const rule=data[key]
      populate(select,channels,rule.id)
      box.type='checkbox';box.checked=rule.auto;box.disabled=!channels.length
      const change=async()=>{
        try{await call('rule',key,select.value,box.checked)}
        finally{lastDetails='';render(await call('info'))}
      }
      box.onchange=change;select.onchange=change
      label.append(box,document.createTextNode('Автоматически'))
      row.append(node('b',key==='zoom'?'Zoom':'Kadr'),select,label)
      $('rules').append(row)
    }
    if(data.signing || data.proposals.length)$('login').hidden=false
    $('before').hidden=data.signing || !!data.proposals.length
    $('waiting').hidden=!data.signing
    $('choices').hidden=!data.proposals.length
    $('offered').replaceChildren()
    let found=false
    for(const c of data.proposals){
      const row=node('div',null,'line')
      const action=button(channels.some(p=>p.id===c.id)?'Обновить доступ':'Подключить',async()=>{
        action.disabled=true
        try{await call('confirm',c.id);$('login').hidden=true;message('Подключено · '+title(c))}
        finally{action.disabled=false}
      },'primary')
      action.disabled=!!data.target && c.id!==data.target && (!c.handle?.startsWith('@') || c.handle.toLowerCase()!=='@'+data.target.toLowerCase().replace(/^@/,''))
      found ||= !action.disabled
      row.append(identity(c),action);$('offered').append(row)
    }
    if(!found)$('offered').append(node('p','Google не вернул запрошенный канал. Доступ не изменён.'))
  }
  $('jobs').replaceChildren()
  for(const j of data.jobs){
    const row=node('div',null,'line'),desc=node('div')
    const status={queued:'В очереди',uploading:'Передача '+j.progress+'%',finished:'Загружено · Закрыто',stopped:'Остановлено'}[j.status]
    desc.append(node('b',j.name),node('small',labelFor(j.channel)),node('small',status+(j.error?' · '+j.error:'')))
    row.append(desc)
    if(j.link)row.append(button('Копировать ссылку',()=>call('copy',j.key)))
    if(j.status==='stopped')row.append(button('Повторить',()=>call('retry',j.key)))
    $('jobs').append(row)
  }
}
for(const b of document.querySelectorAll('[data-view]'))b.onclick=()=>section(b.dataset.view)
for(const b of document.querySelectorAll('[data-link]'))b.onclick=()=>call('open',b.dataset.link)
for(const b of document.querySelectorAll('[data-folder]'))b.onclick=()=>call('folder',b.dataset.folder)
for(const b of document.querySelectorAll('[data-show]'))b.onclick=()=>call('showFolder',b.dataset.show)
$('snap').onclick=()=>call('screenshot')
$('startup').onchange=()=>call('startup',$('startup').checked)
$('autoUpdate').onchange=()=>call('autoUpdate',$('autoUpdate').checked)
$('checkUpdate').onclick=()=>call('checkUpdate')
$('restartUpdate').onclick=()=>call('restartUpdate')
$('agree').onchange=()=>$('connect').disabled=!$('agree').checked
$('add').onclick=()=>{$('login').hidden=false;$('target').focus()}
$('mini').onclick=()=>call('minimize')
$('cancel').onclick=()=>{$('login').hidden=true;return call('cancel')}
$('retryLogin').onclick=()=>call('cancel')
$('connect').onclick=()=>{if($('agree').checked)return call('connect',$('target').value)}
$('refresh').onclick=()=>call('refresh')
$('upload').onclick=()=>{if(approved($('manual').value,'Выбрать видео и сразу загрузить на канал?'))return call('upload',$('manual').value)}
$('sendLatest').onclick=()=>{if(approved($('lastChannel').value,'Загрузить эту запись на канал?'))return call('latest',$('lastChannel').value)}
$('play').onclick=()=>call('play')
window.kadr.on('state',render)
window.kadr.on('message',message)
window.kadr.on('section',section)
call('info').then(render)
