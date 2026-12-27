'use strict'
const page=document.querySelector('main'),nav=document.querySelector('nav'),notice=document.querySelector('output')
const clock=()=>{const d=new Date();return new Date(+d-d.getTimezoneOffset()*60000).toISOString().slice(0,19)}
const uid=()=>crypto.randomUUID(), fresh=()=>clock().slice(0,7)
let retry=false,user,book,tab=0,month=fresh(),category='',query='',sort='时间 ↓',busy=false,screen='login',timer
const themes={sky:['天蓝','#066fa7'],mint:['薄荷','#08796b'],pink:['樱粉','#a74066'],purple:['浅紫','#7750ad'],orange:['暖橙','#af5316'],dark:['夜间','#aadeff'],system:['跟随系统','#066fa7']}
function el(tag,text,css){
  const n=document.createElement(tag)
  if(text!=null)n.textContent=text
  if(css)n.className=css
  return n
}
function group(...nodes){const n=el('div',null,'flex');n.append(...nodes);return n}
function btn(label,action,css){
  const n=el('button',label,css)
  n.onclick=async()=>{if(n.disabled)return;n.disabled=true;try{await action()}catch(e){toast(e.message)}finally{n.disabled=false}}
  return n
}
function field(name,value='',type='text'){
  const n=el('input');n.type=type;n.placeholder=name;n.value=value;n.setAttribute('aria-label',name);return n
}
function label(text,item){const n=el('label',text);n.append(item);return n}
function select(options,value){
  const n=el('select')
  for(const [v,k] of options)n.add(new Option(k,v))
  n.value=value;return n
}
function toast(msg){clearTimeout(timer);notice.textContent=msg;notice.hidden=false;timer=setTimeout(()=>notice.hidden=true,4000)}
async function post(path,data,owner){
  const r=await fetch('/api/'+path,{method:'POST',headers:{'Content-Type':'application/json','X-Book':owner||''},body:JSON.stringify(data),cache:'no-store',signal:AbortSignal.timeout(18000)})
  const res=await r.json()
  if(!r.ok)throw Object.assign(Error(typeof res.detail==='string'?res.detail:'请检查填写内容和格式'),{status:r.status})
  return res
}
// Only a cloud identity can create an offline copy. No bearer token is persisted in JS.
const db=new Promise((resolve,reject)=>{
  const r=indexedDB.open('xiaolan-cloud',1)
  r.onupgradeneeded=()=>r.result.createObjectStore('books')
  r.onsuccess=()=>resolve(r.result)
  r.onerror=()=>reject(Error('请允许浏览器保存离线账本'))
})
async function cache(id,value){
  const database=await db
  return new Promise((resolve,reject)=>{
    const tx=database.transaction('books',value===undefined?'readonly':'readwrite'),s=tx.objectStore('books')
    const op=value===undefined?s.get(id):value===null?s.delete(id):s.put(value,id)
    tx.oncomplete=()=>resolve(op.result)
    tx.onabort=()=>reject(Error('本机存储失败，请检查剩余空间'))
  })
}
function login(mode=0){
  screen='login';user=book=null;tab=0;category=query='';month=fresh()
  nav.replaceChildren();page.replaceChildren()
  const logo=el('img',null,'logo');logo.src='180.png';logo.alt=''
  const name=field('用户名'),pass=field('密码','','password'),email=field('邮箱','','email'),code=field('6 位验证码')
  code.inputMode='numeric'
  page.append(logo,el('h1','小蓝记账'),el('p','登录云账号，随时接着记。账本以云端为主，本机保留离线副本。'),
    group(...['密码登录','邮箱登录','注册'].map((s,i)=>btn(s,()=>login(i),mode===i?'on':''))))
  if(mode!==1)page.append(name,pass)
  if(mode===2)page.append(el('small','用户名为 4–20 位字母或数字，首位为字母。密码至少 8 位。'))
  if(mode)page.append(email,group(code,btn('发送验证码',async()=>{await post('code',{email:email.value.trim(),purpose:'login'});toast('验证码已发送，5 分钟内有效')})))
  page.append(btn(mode===2?'注册并打开账本':'登录云账号',async()=>{
    const data=mode===1?{}:{name:name.value.trim(),password:pass.value}
    if(mode)Object.assign(data,{email:email.value.trim(),code:code.value.trim()})
    const account=await post('pwa/'+(mode?'verify':'login'),data)
    account.expiry=Date.now()+14*86400000
    const saved=await cache(account.id)
    book=saved||ledger.empty(account.id);user=account
    localStorage.setItem('xl-current',JSON.stringify(account))
    page.replaceChildren(el('p','正在打开云账本…'))
    await sync()
    if(user&&book.prefs)home()
    else if(user){login();toast('首次打开需要联网，请重试')}
  },'primary'),el('p','在 Safari 点分享，再选「添加到主屏幕」。共用设备请在使用后退出。'))
}
function state(msg){const n=document.getElementById('sync');if(n)n.textContent=msg}
const dirty=()=>book.prefsPending||Object.keys(book.pending).length>0
async function sync(){
  if(!user)return
  if(busy){retry=true;return}
  const owner=user
  if(owner.expiry<=Date.now()){login();toast('请重新登录云账号');return}
  busy=true
  try{
    do{
      const sent={...ledger.batch(book),profileVersion:true}
      const reply=await post('pwa/sync',sent,owner.id)
      if(user!==owner)return
      const changed=reply.cursor!==book.cursor||reply.reset||reply.prefs.op!==book.prefs?.op
      ledger.accept(book,sent,reply)
      await cache(owner.id,book)
      if(changed&&screen==='home'&&!page.contains(document.activeElement))home()
    }while(user===owner&&dirty())
    state('☁ ✓')
  }catch(e){
    if(user!==owner)return
    if([401,403,410].includes(e.status)){
      localStorage.removeItem('xl-current');login();toast('登录已失效，请重新登录。离线修改仍保存在本机。')
    }else{
      state(dirty()?'待同步':'离线')
      if(e.status)toast(e.message)
    }
  }finally{busy=false;if(retry){retry=false;void sync()}}
}
async function save(){
  await cache(book.id,book)
  home();void sync()
}
function subpage(title,back=home){
  screen='detail';nav.replaceChildren()
  page.replaceChildren(group(el('h1',title),btn('返回',back)))
  scrollTo(0,0)
}
function edit(id){
  const r=book.rows[id]||{},owner=book.id
  subpage(id?'编辑账单':'记一笔')
  const money=field('0.00',id?(r.cents/100).toFixed(2):'');money.inputMode='decimal'
  const note=field('备注',r.note),time=field('交易时间',id?(r.time||'').replace(' ','T'):clock(),'datetime-local')
  time.step=1;note.maxLength=500
  const kind=select(['支出','收入','不计收支'].map(k=>[k,k]),r.kind||'支出')
  const cat=select([['','未分类'],...book.prefs.categories.map(k=>[k,k])],r.manual||'')
  let reset=false;cat.onchange=()=>reset=true
  page.append(kind,label('金额（元）',money),note,label('交易时间',time),group(btn('现在',()=>time.value=clock()),btn('清空时间',()=>time.value='')),label('分类',cat),
    btn('保存',async()=>{
      if(book.id!==owner||book.rows[id]?.op!==r.op)throw Error('账单已更新，请返回重试')
      const cents=ledger.cents(money.value.trim())
      if(!cents)throw Error('金额须大于 0 元')
      const t=time.value.replace('T',' ')
      ledger.edit(book,{id,kind:kind.value,cents,note:note.value,time:t?t.slice(0,19)+(t.length===16?':00':''):null,manual:cat.value||null,...(reset&&!cat.value?{ai:null}:{})},uid())
      await save()
    },'primary'))
  if(id)page.append(btn('删除这笔账单',async()=>{
    if(confirm('删除后会同步到其他设备，确定删除？')){ledger.edit(book,{id,deleted:true},uid());await save()}
  },'danger'))
}
function categoryEdit(name){
  const p=book.prefs
  subpage(name?'分类图标':'新建分类')
  const input=field('分类名称',name)
  input.disabled=!!name
  const icons=el('div',null,'grid')
  let mark=p.icons?.[name]||ledger.defaultIcons[name]||'🏷️'
  function draw(){
    icons.replaceChildren(...Array.from(new Set([mark,...Object.values(ledger.defaultIcons),'☕','🥐','🍓','🏀','🚗','✈️','📚','💻','🎁','👕','🎵','🐾','🌿','💡','📱','🛒'])).map(icon=>
      btn(icon,()=>{mark=icon;draw()},mark===icon?'on':'')))
  }
  draw()
  page.append(input,icons,btn('保存',async()=>{
    const c=input.value.trim()
    if(book.prefs.op!==p.op)throw Error('分类已更新，请返回后重试')
    if(!c||Array.from(c).length>40||c==='未分类')throw Error('请输入有效分类名，最多 40 个字')
    if(!name&&(p.categories.includes(c)||p.categories.length>=500))throw Error('分类重名或已达 500 个分类上限')
    ledger.setPrefs(book,{categories:name?p.categories:[...p.categories,c],icons:{...p.icons,[c]:mark}},uid())
    await save()
  },'primary'))
}
function profile(){
  subpage('个人信息与主题')
  const nick=field('昵称',ledger.nickname(book)),theme=select(Object.entries(themes).map(([k,[name]])=>[k,name]),book.prefs.theme||'sky')
  let avatar=book.prefs.avatar||''
  const photo=field('头像','','file');photo.accept='image/jpeg,image/png,image/webp'
  const pic=el('img',null,'face');pic.hidden=!avatar
  if(avatar)pic.src='data:image/png;base64,'+avatar
  photo.onchange=async()=>{
    const file=photo.files[0];if(!file)return
    try{
      const bitmap=await createImageBitmap(file)
      const c=el('canvas');c.width=c.height=160
      const size=Math.min(bitmap.width,bitmap.height)
      c.getContext('2d').drawImage(bitmap,(bitmap.width-size)/2,(bitmap.height-size)/2,size,size,0,0,160,160)
      bitmap.close();pic.src=c.toDataURL('image/png');pic.hidden=false;avatar=pic.src.split(',')[1]
    }catch{toast('无法读取图片，请选择其他照片')}
  }
  page.append(pic,label('更换头像',photo),btn('恢复默认头像',()=>{avatar='';pic.hidden=true;photo.value=''}))
  page.append(label('昵称 · 最多 40 个字符',nick),label('主题',theme),btn('保存',async()=>{
    if(!nick.value||Array.from(nick.value).length>40)throw Error('昵称长度为 1–40 个字符')
    ledger.setPrefs(book,{nickname:nick.value,theme:theme.value,avatar},uid())
    await save()
  },'primary'))
}
function rules(start=0){
  subpage('关键词匹配')
  const all=book.prefs.rules
  for(const r of all.slice(start,start+10)){
    const card=el('button',r.category+(r.enabled?'':' · 已停用'))
    card.append(el('small',r.word.split(',').join(' · ')))
    card.onclick=()=>ruleEdit(all.indexOf(r))
    page.append(card)
  }
  page.append(btn('＋ 新增规则',()=>ruleEdit(-1)),btn('如何匹配？',()=>{
    subpage('如何匹配？',()=>rules(start))
    page.append(el('h2','1. 写上关键词'),el('p','🍜 餐饮　←　面包,咖啡,牛奶'),el('h2','2. 从上往下匹配'),el('p','☕ 早餐咖啡 → 命中「咖啡」→ 餐饮。只用第一条命中的规则。'),el('h2','3. 保存后重新分类'),el('p','全部账单一起更新。手动指定的分类优先，其次是关键词，最后是 AI 推荐。'))
  }))
  if(all.length>10)page.append(group(btn('上一页',()=>rules(Math.max(0,start-10))),el('small',(start/10+1)+' / '+Math.ceil(all.length/10)),btn('下一页',()=>rules(start+10<all.length?start+10:start))))
}
function ruleEdit(i){
  subpage(i<0?'新增规则':'修改规则',()=>rules())
  const p=book.prefs,r=p.rules[i]
  const word=el('textarea');word.rows=5;word.value=r?.word||''
  const cat=select(p.categories.map(c=>[c,c]),r?.category||p.categories[0])
  const enabled=select([['yes','启用'],['no','停用']],r?.enabled===false?'no':'yes')
  page.append(cat,label('关键词 · 用英文逗号分隔',word),enabled,btn('保存',async()=>{
    if(book.prefs.op!==p.op)throw Error('其他设备已更新分类，请返回重试')
    const words=word.value.split(/[,，]/).map(s=>s.trim()).filter(Boolean)
    if(words.length>300)throw Error('最多 300 个关键词，请删减 '+(words.length-300)+' 个或分成两条规则')
    if(!words.length||words.some(w=>Array.from(w).length>40))throw Error('请填写关键词，每个最多 40 字')
    const list=p.rules.slice()
    list[i<0?list.length:i]={category:cat.value,enabled:enabled.value==='yes',word:words.join(',')}
    if(list.reduce((n,r)=>n+r.word.split(',').length,0)>1000)throw Error('全部规则合计最多 1000 个关键词，请删减后保存')
    ledger.setPrefs(book,{rules:list},uid());await save();rules()
  },'primary'))
}
function home(){
  if(!user||!book.prefs)return
  const p=book.prefs,theme=p.theme||'sky',nick=ledger.nickname(book)
  const dark=theme==='dark'||theme==='system'&&matchMedia('(prefers-color-scheme:dark)').matches
  document.body.classList.toggle('dark',dark)
  document.body.style.setProperty('--accent',themes[dark?'dark':theme][1])
  const labels=['账本','统计','分类','我的']
  screen='home'
  nav.replaceChildren(...labels.map((s,i)=>btn(s,()=>{tab=i;category=query='';home();scrollTo(0,0)},tab===i?'on':'')))
  const status=el('small',dirty()?'待同步':navigator.onLine?'☁ ✓':'离线');status.id='sync'
  const header=group(el('h1',tab?labels[tab]:'小蓝记账'))
  if(!tab)header.append(btn('＋ 记一笔',()=>edit(),'primary'))
  page.replaceChildren(header,status)
  if(tab===3){
    if(p.avatar){const img=el('img',null,'face');img.alt='头像';img.src='data:image/png;base64,'+p.avatar;page.append(img)}
    page.append(btn(nick+'　☁　›',profile),el('p','云账号 · '+user.name),btn('主题与外观　›',profile),
      btn('退出登录',async()=>{
        if(busy||dirty())throw Error('请等待同步完成后再退出')
        if(!confirm('退出后将清除本机副本，云账本仍保留。'))return
        await post('pwa/logout',{},user.id)
        await cache(user.id,null);localStorage.removeItem('xl-current');login()
      },'danger'))
    return
  }
  if(tab===2){
    page.append(group(btn('关键词匹配　›',()=>rules()),btn('＋ 新建分类',()=>categoryEdit(''))))
    for(const name of p.categories)page.append(group(btn((p.icons?.[name]||ledger.defaultIcons[name]||'🏷️')+'　'+name,()=>{
      category=name;tab=0;home()
    }),btn('更换图标',()=>categoryEdit(name))))
    return
  }
  const date=field('月份',month,'month')
  date.onchange=()=>{month=date.value;home()}
  page.append(group(date,btn(month?'全部时间':'回到本月',()=>{month=month?'':fresh();home()})))
  const v=ledger.view(book,month,category,tab&&category?'支出':'',query)
  const summary=el('div',null,'summary')
  for(const [s,n] of [['支出','−'+v.expense],['收入',v.income],['笔数',v.rows.length]]){
    const item=el('div');item.append(el('small',s),el('b',n));summary.append(item)
  }
  page.append(summary)
  function bar(name,amount,percent,action){
    const line=btn(name+'　¥'+amount,action),m=el('meter')
    m.max=100;m.value=percent;line.append(m);page.append(line)
  }
  if(category)page.append(btn(category+'　×',()=>{category='';home()}))
  if(tab&&!category){
    page.append(el('h2','支出排行'))
    if(!v.ranking.length)page.append(el('p','这段时间没有支出'))
    for(const r of v.ranking)bar(r.icon+' '+r.name,r.amount,r.percent,()=>{category=r.name;home()})
    return
  }
  if(tab){
    const days=new Map()
    for(const row of v.rows)if(row.time){const d=row.time.slice(0,10);days.set(d,(days.get(d)||0)+row.cents)}
    for(const [d,n] of days)bar(d,(n/100).toFixed(2),n/Number(v.expense),()=>{month=d.slice(0,7);home()})
  }
  const search=field('搜索备注或分类',query,'search')
  search.oninput=()=>{query=search.value;home();const n=page.querySelector('[type=search]');n.focus();n.setSelectionRange(query.length,query.length)}
  const ordering=select(['时间 ↓','时间 ↑','金额 ↓','金额 ↑'].map(s=>[s,s]),sort)
  ordering.onchange=()=>{sort=ordering.value;home()}
  page.append(group(search,ordering))
  if(sort.startsWith('金额'))v.rows.sort((a,b)=>b.cents-a.cents)
  if(sort.endsWith('↑'))v.rows.reverse()
  if(!v.rows.length)page.append(el('p','没有找到明细，试试其他时间或分类。'))
  function more(start){
    for(const r of v.rows.slice(start,start+50)){
      const item=btn('',()=>edit(r.id),'entry'),text=el('div',r.note||r.category)
      text.append(el('small',r.category+' · '+(r.time||'未定义时间')))
      item.append(el('i',r.icon),text,el('b',({'支出':'−','收入':'+','不计收支':''})[r.kind]+r.amount));page.append(item)
    }
    if(v.rows.length>start+50){const next=btn('更多明细',()=>{next.remove();more(start+50)});page.append(next)}
  }
  more(0)
}
async function boot(){
  if('serviceWorker' in navigator)navigator.serviceWorker.register('sw.js').catch(()=>toast('离线模式暂不可用'))
  const saved=JSON.parse(localStorage.getItem('xl-current')||'null')
  if(!saved||saved.expiry<=Date.now())return login()
  user=saved;book=await cache(user.id)||ledger.empty(user.id)
  if(navigator.onLine)await sync()
  if(user&&book.prefs)home()
  else login()
}
window.addEventListener('online',sync)
window.addEventListener('storage',e=>{if(e.key==='xl-current')login()})
document.addEventListener('visibilitychange',()=>{if(!document.hidden)sync()})
setInterval(()=>{if(!document.hidden)sync()},30000)
boot().catch(e=>{login();toast(e.message)})
