'use strict'
const fs = require('node:fs/promises')
const crypto = require('node:crypto')
const http = require('node:http')
const scopes = ['youtube.upload', 'youtube.readonly'].map(s => 'https://www.googleapis.com/auth/' + s)
const check = (v, msg) => { if (!v) throw new Error(msg) }
const channelError = 'Google не подтвердил доступ к этому каналу. Проверьте владельца и выберите канал заново.'
const b64 = b => b.toString('base64url')
const nonce = () => b64(crypto.randomBytes(32))

function desktopClient(raw, publicBuild=false) {
  let installed
  try { installed = JSON.parse(raw).installed } catch {}
  check((!publicBuild || installed?.project_id === 'kadr-public')
    && typeof installed?.client_id === 'string' && /^[a-z0-9_-]+\.apps\.googleusercontent\.com$/i.test(installed.client_id)
    && typeof installed.client_secret === 'string' && installed.client_secret.trim(),
    'Выберите JSON клиента Desktop app из Google Cloud.')
  return {client_id:installed.client_id,client_secret:installed.client_secret}
}

function matches(c, target) {
  const t = target.trim()
  return !t || t === c.id || (c.handle?.startsWith('@') && c.handle.toLowerCase() === ('@' + t.replace(/^@/, '')).toLowerCase())
}
function sessionURL(value) {
  const u = new URL(value)
  check(u.protocol === 'https:' && !u.port && !u.username && !u.password &&
    ['www.googleapis.com','youtube.googleapis.com','upload.youtube.googleapis.com','upload.googleapis.com'].includes(u.hostname)
    && u.pathname === '/upload/youtube/v3/videos', 'Недопустимый адрес загрузки.')
  return u
}
function login(client, openBrowser, signal) {
  const state = nonce(), verifier = nonce()
  const challenge = b64(crypto.createHash('sha256').update(verifier).digest())
  return new Promise((resolve, reject) => {
    let redirect, done = false
    const server = http.createServer({maxHeaderSize: 16384, requestTimeout: 10000}, (req,res) => {
      let u
      try { u = new URL(req.url, 'http://127.0.0.1') } catch { res.writeHead(400).end(); return }
      if (done || req.method !== 'GET' || u.pathname !== '/' || u.searchParams.get('state') !== state) {
        res.writeHead(400).end()
        return
      }
      const code = u.searchParams.get('code')
      res.writeHead(200, {'Content-Type':'text/plain; charset=utf-8','Cache-Control':'no-store','Connection':'close'})
      res.end('Вернитесь в Kadr для проверки канала. Эту вкладку можно закрыть.')
      finish(code ? null : Error('Google не предоставил доступ.'), code)
    })
    const cancel = () => finish(Error('Вход отменён.'))
    const timer = setTimeout(() => finish(Error('Время входа истекло. Попробуйте ещё раз.')), 300000)
    function finish(err,code) {
      if (done) return
      done = true
      clearTimeout(timer)
      signal.removeEventListener('abort',cancel)
      server.close()
      if (err) reject(err)
      else resolve({code, code_verifier:verifier, redirect_uri:redirect, grant_type:'authorization_code'})
    }
    server.on('error',finish)
    signal.addEventListener('abort',cancel,{once:true})
    server.listen(0,'127.0.0.1',() => {
      if (signal.aborted) return cancel()
      redirect = 'http://127.0.0.1:' + server.address().port + '/'
      const query = new URLSearchParams({client_id:client.client_id,redirect_uri:redirect,response_type:'code',
        scope:scopes.join(' '),state,code_challenge:challenge,code_challenge_method:'S256',access_type:'offline',prompt:'select_account consent'})
      Promise.resolve(openBrowser('https://accounts.google.com/o/oauth2/v2/auth?' + query)).catch(finish)
    })
  })
}

class YouTube {
  constructor(client, fetcher = fetch) { this.client = client; this.fetcher = fetcher }
  async request(url, options = {}, access, allowed = []) {
    const headers = {...options.headers}
    if (access) headers.Authorization = 'Bearer ' + access
    const r = await this.fetcher(url, {...options,headers,redirect:'manual',signal:options.signal || AbortSignal.timeout(120000)})
    if (!r.ok && !allowed.includes(r.status)) {
      if (r.status === 401) throw Error(channelError)
      const detail = await r.json().catch(() => ({}))
      const reason = detail.error?.errors?.[0]?.reason
      if (['quotaExceeded','dailyLimitExceeded','uploadLimitExceeded'].includes(reason)) throw Error('Достигнут лимит YouTube. Повторите позже.')
      if (detail.error === 'invalid_grant') throw Error(channelError)
      throw Error('Google отклонил запрос (HTTP ' + r.status + '). Проверьте права канала.')
    }
    return r
  }
  async token(fields) {
    const body = new URLSearchParams({client_id:this.client.client_id,client_secret:this.client.client_secret,...fields})
    const t = await (await this.request('https://oauth2.googleapis.com/token',{method:'POST',body})).json()
    check(t.access_token && (!t.scope || scopes.every(s => t.scope.split(' ').includes(s))),channelError)
    return t
  }
  async profiles(access) {
    const result = new Map(), pages = new Set()
    const q = new URLSearchParams({mine:'true',part:'snippet,statistics',maxResults:'50',
      fields:'nextPageToken,items(id,snippet(title,customUrl,thumbnails),statistics(subscriberCount,hiddenSubscriberCount))'})
    for (;;) {
      const data = await (await this.request('https://www.googleapis.com/youtube/v3/channels?' + q,{},access)).json()
      for (const {id,snippet,statistics} of data.items || []) {
        check(id && snippet?.title,channelError)
        const photo = snippet.thumbnails?.default?.url || snippet.thumbnails?.medium?.url || ''
        result.set(id, {id,name:snippet.title,handle:snippet.customUrl || '',
          avatar:/^https:\/\/[\w.-]+\.(googleusercontent\.com|ggpht\.com|ytimg\.com)\//i.test(photo)?photo:'',
          count:statistics?.hiddenSubscriberCount ? null : statistics?.subscriberCount ?? null})
      }
      const next = data.nextPageToken
      if (!next) break
      check(!pages.has(next) && pages.size < 20, channelError)
      pages.add(next)
      q.set('pageToken',next)
    }
    check(result.size,'Google не вернул каналов YouTube для этой почты.')
    return [...result.values()]
  }
  async authorize(id,refreshToken) {
    const t = await this.token({grant_type:'refresh_token',refresh_token:refreshToken})
    const channels = await this.profiles(t.access_token)
    check(channels.length === 1 && channels[0].id === id,channelError)
    return {access:t.access_token,channel:channels[0]}
  }
  async upload(file, id, refreshToken, title, progress, signal) {
    const handle = await fs.open(file,'r')
    try {
      const {size} = await handle.stat()
      check(size>0,'Видеофайл пуст.')
      const {access} = await this.authorize(id,refreshToken)
      const type = file.toLowerCase().endsWith('.webm') ? 'video/webm' : 'video/mp4'
      const body = JSON.stringify({snippet:{title:title.replace(/[<>]/g,'').slice(0,95)}, status:{privacyStatus:'private'}})
      signal.throwIfAborted()
      const start = await this.request('https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status&notifySubscribers=false',
        {method:'POST',headers:{'Content-Type':'application/json','X-Upload-Content-Length':String(size),'X-Upload-Content-Type':type},body,signal},access)
      const url = sessionURL(start.headers.get('location'))
      let offset=0, failures=0, probe=false, stalls=0
      while (offset<size) {
        signal.throwIfAborted()
        const chunk = Buffer.alloc(probe?0:Math.min(size-offset,8*1024*1024))
        if (!probe) check((await handle.read(chunk,0,chunk.length,offset)).bytesRead === chunk.length,'Видеофайл изменился.')
        const range = probe ? 'bytes */'+size : 'bytes '+offset+'-'+(offset+chunk.length-1)+'/'+size
        let r
        try {
          r=await this.request(url,{method:'PUT',body:chunk,headers:{'Content-Type':type,'Content-Range':range},
            signal:AbortSignal.any([signal,AbortSignal.timeout(300000)])},null,[308,500,502,503,504])
          if (r.status >= 500) throw new TypeError('Сервис YouTube временно недоступен.')
        } catch(e) {
          if (signal.aborted || (!(e instanceof TypeError) && e.name!=='TimeoutError') || ++failures>4) throw e
          probe=true
          await new Promise(resolve=>setTimeout(resolve,2**failures*500))
          continue
        }
        if (r.status!==308) {
          const video=await r.json()
          check(/^[\w-]{11}$/.test(video.id) && video.snippet?.channelId===id && video.status?.privacyStatus==='private',
            'Проверьте канал и доступ в YouTube Studio.')
          return 'https://youtu.be/'+video.id
        }
        const accepted=r.headers.get('range')
        const next=accepted ? Number(/^bytes=0-(\d+)$/.exec(accepted)?.[1])+1 : 0
        check(next>=offset && next<size && (probe || next<=offset+chunk.length),'Проверьте статус видео в YouTube Studio.')
        if (next>offset) { failures=0; stalls=0 }
        else check(++stalls<=5,'Передача остановлена. Проверьте соединение.')
        probe=false
        offset=next
        progress(Math.floor(100*offset/size))
      }
    } finally { await handle.close() }
  }
}

module.exports={YouTube,login,matches,sessionURL,desktopClient}
