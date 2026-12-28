'use strict'
let recorder=null, sources=[], frameTimer, counter, elapsed, since, output=Promise.resolve(),failure='',started=false
const preview=$('preview')
let annotation
function drawingState(state){
  $('clicks').hidden=$('draw').hidden=!state
  if(!state){annotation=null;return}
  if(!annotation)annotation=new KadrInk.Scene(state.width,state.height)
  $('draw').title='Рисовать на экране'+(model?.videoKey?' · '+model.videoKey:'')
  $('draw').disabled=state.paused
  $('clicks').disabled=!state.available
  $('clicks').setAttribute('aria-pressed',String(state.clicks))
  $('draw').setAttribute('aria-pressed',String(state.drawing))
}
window.kadr.on('drawing',drawingState)
window.kadr.on('ink',command=>annotation?.apply(command))
$('clicks').onclick=()=>call('clicks')
$('draw').onclick=()=>call('draw')
window.addEventListener('keydown',e=>{
  if(e.code==='Escape'&&$('draw').getAttribute('aria-pressed')==='true'&&annotation)call('endDrawing')
})
function camera(audio=false){return navigator.mediaDevices.getUserMedia({video:{width:{ideal:1920},height:{ideal:1080}},audio})}
function controls(busy){
  for(const id of ['start','photo','mode','monitor','mic'])$(id).disabled=busy
  document.querySelectorAll('nav button').forEach(b=>b.disabled=busy)
}
function release(){
  drawingState(null)
  sources.forEach(s=>s.getTracks().forEach(t=>t.stop()))
  sources=[]
  clearInterval(frameTimer)
  clearInterval(counter)
  preview.srcObject=null
  preview.hidden=true
  $('intro').hidden=false
  $('pause').hidden=$('stop').hidden=true
  document.body.classList.remove('compact')
  controls(false)
  started=false
}
async function video(stream){
  const element=document.createElement('video')
  element.muted=true
  element.srcObject=stream
  await element.play()
  return element
}
$('mode').onchange=()=>$('monitorRow').hidden=$('mode').value==='camera'
$('photo').onclick=async()=>{
  controls(true)
  try {
    const source=await camera()
    sources.push(source)
    preview.hidden=false
    $('intro').hidden=true
    preview.srcObject=source
    await preview.play()
    for(let i=3;i>0;i--){
      $('photo').textContent='Фото через '+i
      await new Promise(resolve=>setTimeout(resolve,1000))
    }
    const canvas=document.createElement('canvas')
    canvas.width=preview.videoWidth;canvas.height=preview.videoHeight
    canvas.getContext('2d').drawImage(preview,0,0)
    await call('photo',canvas.toDataURL())
  }catch(e){message('Проверьте доступ к камере. '+e.message)}
  finally{$('photo').textContent='Сделать фото';release()}
}
function tick(){
  const time=Math.floor((elapsed+(recorder?.state==='recording'?Date.now()-since:0))/1000)
  $('clock').textContent=String(Math.floor(time/60)).padStart(2,'0')+':'+String(time%60).padStart(2,'0')
}
async function startMovie(){
  controls(true)
  output=Promise.resolve()
  failure=''
  try{
    const mode=$('mode').value
    let desktop,cam,voice
    if(mode!=='camera'){
      await call('display',$('monitor').value)
      desktop=await navigator.mediaDevices.getDisplayMedia({video:{frameRate:30},audio:false})
      sources.push(desktop)
    }
    if(mode!=='screen'){cam=await camera();sources.push(cam)}
    if($('mic').checked){voice=await navigator.mediaDevices.getUserMedia({audio:true});sources.push(voice)}
    const base=await video(desktop||cam)
    const inset=desktop && cam?await video(cam):null
    const scale=Math.min(1,1920/Math.max(base.videoWidth,base.videoHeight))
    const canvas=document.createElement('canvas')
    const w=canvas.width=2*Math.round(base.videoWidth*scale/2)
    const h=canvas.height=2*Math.round(base.videoHeight*scale/2)
    if(!w||!h)throw Error('Источник изображения недоступен.')
    const ctx=canvas.getContext('2d',{alpha:false})
    function draw(){
      if(recorder?.state==='paused')return
      ctx.drawImage(base,0,0,w,h)
      if(desktop)annotation?.draw(ctx,w,h)
      if(!inset)return
      const r=Math.min(w,h)*.115,d=Math.min(inset.videoWidth,inset.videoHeight)
      ctx.save()
      ctx.beginPath();ctx.arc(w-r-22,h-r-22,r,0,Math.PI*2);ctx.clip()
      ctx.drawImage(inset,(inset.videoWidth-d)/2,(inset.videoHeight-d)/2,d,d,w-2*r-22,h-2*r-22,2*r,2*r)
      ctx.restore()
    }
    draw()
    frameTimer=setInterval(draw,1000/30)
    const stream=canvas.captureStream(30)
    sources.push(stream)
    if(voice)stream.addTrack(voice.getAudioTracks()[0])
    const types=voice?['video/mp4;codecs=avc1.42001f,mp4a.40.2','video/webm;codecs=vp8,opus','video/webm']:
      ['video/mp4;codecs=avc1.42001f','video/webm;codecs=vp8','video/webm']
    const mimeType=types.find(type=>MediaRecorder.isTypeSupported(type))
    if(!mimeType)throw Error('Нет подходящего видеокодека.')
    recorder=new MediaRecorder(stream,{mimeType,videoBitsPerSecond:5600000})
    recorder.ondataavailable=({data})=>{
      if(!data.size)return
      output=output.then(async()=>{
        if(!failure)await call('chunk',new Uint8Array(await data.arrayBuffer()))
      }).catch(e=>{failure=e.message;stopMovie()})
    }
    recorder.onerror=e=>{failure=e.error.message;stopMovie()}
    recorder.onstop=async()=>{
      clearInterval(frameTimer)
      await output
      try {
        const name=await call('finish',false,!failure)
        if(name){$('filename').textContent=name;$('recent').hidden=false}
        if(failure)message('Запись прервалась. Проверьте файл. '+failure)
        else message('Видео сохранено на компьютере.')
      }catch(e){message(e.message)}
      finally{release();recorder=null}
    }
    for(const s of sources)for(const track of s.getTracks())track.onended=()=>{
      if(recorder && recorder.state!=='inactive'){failure='Источник был отключён.';stopMovie()}
    }
    await call('start',mimeType.startsWith('video/mp4')?'mp4':'webm',!!desktop)
    started=true
    $('recent').hidden=true
    document.body.classList.add('compact')
    $('pause').hidden=$('stop').hidden=false
    $('pause').disabled=$('stop').disabled=false
    $('pause').textContent='Пауза'
    elapsed=0;since=Date.now()
    recorder.start(1000)
    tick();counter=setInterval(tick,250)
  }catch(e){
    if(started)await call('finish',true,false).catch(()=>{})
    recorder=null;release()
    message('Не удалось начать запись. '+e.message)
  }
}
function stopMovie(){
  if(!recorder || recorder.state==='inactive')return
  $('pause').disabled=$('stop').disabled=true
  if(recorder.state==='recording')elapsed+=Date.now()-since
  recorder.stop()
  call('stopDrawing')
}
$('pause').onclick=()=>{
  if(recorder?.state==='recording'){
    elapsed+=Date.now()-since;recorder.pause();call('pauseDrawing',true);$('pause').textContent='Продолжить'
  }else if(recorder?.state==='paused'){
    since=Date.now();recorder.resume();call('pauseDrawing',false);$('pause').textContent='Пауза'
  }
}
$('start').onclick=startMovie
$('stop').onclick=stopMovie
