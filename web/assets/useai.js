'use strict'
const el=id=>document.getElementById(id)

let data
async function post(path,body={}){
  const r=await fetch('/manage/'+path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)})
  const value=await r.json()
  if(!r.ok){
    if([401,403,410].includes(r.status)){
      el('console').hidden=el('exit').hidden=true
      el('login').hidden=false
      el('rows').replaceChildren()
    }
    throw Error(value.detail||'操作失败')
  }
  return value
}
function error(e){el('status').textContent=e.message}
function node(tag,text,cls=''){
  const n=document.createElement(tag)
  n.textContent=text
  n.className=cls
  return n
}
function control(label,disabled,change){
  const b=node('button',(disabled?'启用':'停用')+label,disabled?'':'danger')
  b.onclick=async()=>{
    if(!confirm('确认'+b.textContent+'？'))return
    b.disabled=true
    try{await post('state',change);await refresh()}catch(e){error(e)}finally{b.disabled=false}
  }
  return b
}
function toggle(label,scope,target){
  const disabled=data.blocked.some(v=>v.scope===scope&&v.target===target)
  return control(label,disabled,{scope,target,disabled:!disabled})
}

let product, owner='', page=0, version=0
const rows=el('rows')
const fmt=t=>new Date(t*1000).toLocaleString('zh-CN',{hour12:false})
const enabled=(scope,target)=>!data.blocked.some(b=>b.scope===scope&&b.target===target)
function box(cls,...nodes){
  const v=node('div','',cls)
  v.append(...nodes)
  return v
}
function btn(title,action,cls=''){
  const v=node('button',title,cls)
  v.onclick=action
  return v
}
function badge(on){
  return node('span',on?'已启用':'已停用',on?'badge':'badge off')
}
function code(value){
  const v=node('details','', 'code')
  v.append(node('summary',value.slice(0,7)+'…'+value.slice(-5)),node('code',value))
  return v
}
function catalog(){
  rows.append(box('lead',node('p','选择服务，查看账号和调用情况。'),toggle('全部服务','global','all')))
  const grid=box('catalog')
  for(const p of data.products){
    const tile=node('a','','product')
    tile.href='#/'+p.id
    const icon=node('img','')
    icon.src='/assets/mark.svg';icon.alt=''
    tile.append(box('pair',icon,badge(enabled('global','all')&&enabled('product',p.id))),node('h2',p.name),node('p',p.features.join('   ·   ')),node('code',p.path),
      box('metrics',...[[p.accounts,'使用账号'],[p.calls,'调用次数'],[p.images,'识别图片']].map(([n,t])=>box('',node('b',String(n)),node('small',t)))),
      node('strong','进入账号管理  →'))
    grid.append(tile)
  }
  rows.append(grid)
}
function accounts(){
  const input=node('input','')
  input.type='search';input.placeholder='搜索账号名或设备 ID'
  const kind=node('select','');kind.setAttribute('aria-label','筛选账号')
  for(const k of ['全部账号','云账号','本地账号','已停用'])kind.add(new Option(k,k))
  const list=box('records')
  const count=node('h3','')
  rows.append(box('lead',count,box('actions',kind,input)),list,
    node('p','统计最近 30 天的使用账号。每天 30 轮、100 张图片，每轮最多 50 张。本地账号共享设备额度。'))
  function draw(){
    list.replaceChildren()
    const q=input.value.trim().toLowerCase()
    const matches=data.accounts.filter(a=>{
      const cloud=a.owner.startsWith('cloud:')
      return [a.name,...a.devices].join(' ').toLowerCase().includes(q)&&[true,cloud,!cloud,!enabled('account',a.owner)][kind.selectedIndex]
    })
    count.textContent='账号管理 · '+matches.length
    for(const a of matches){
      const open=()=>{location.hash='/'+product.id+'/'+encodeURIComponent(a.owner)}
      list.append(box('account',box('identity',btn(a.name,open,'link'),node('small',(a.owner.startsWith('cloud:')?'云账号':'本地账号')+' · '+a.devices.length+' 台设备')),
        box('metric',node('b',a.today[0]+' 轮 · '+a.today[1]+' 张'),node('small','今日额度已用')),
        box('metric',node('b',a.calls+' 次调用'),node('small',fmt(a.latest))),
        box('actions',toggle('账号','account',a.owner),btn('调用明细 →',open,'go'))))
    }
    if(!matches.length)list.append(node('p','暂无匹配账号'))
  }
  input.oninput=kind.onchange=draw;draw()
  el('settings').hidden=false
  const controls=el('switches')
  controls.replaceChildren()
  for(const [title,scope,key] of [[product.name,'product',product.id],['图片识别','service','image'],['文字识别','service','text']])
    controls.append(box('pair',node('b',title),toggle('服务',scope,key)))
  for(const b of data.blocked.filter(b=>['account','device'].includes(b.scope)))
    controls.append(box('pair',node('code',data.accounts.find(a=>a.owner===b.target)?.name||b.target),toggle(b.scope==='device'?'设备':'账号',b.scope,b.target)))
  renderAI()
}
function detail(a){
  rows.append(box('lead',box('',node('h3',a.name),node('p',(owner.startsWith('cloud:')?'云账号':'本地账号')+' · '+a.calls+' 次调用 · '+a.images+' 张图片')),toggle('账号','account',owner)))
  const devices=box('records')
  for(const d of a.devices)devices.append(box('pair',box('actions',node('b','设备'),code(d)),toggle('设备','device',d)))
  rows.append(devices,node('h3','调用明细'),node('p','识别资料最多保留 24 小时，用户可提前删除。'))
  const list=box('records')
  for(const r of data.calls){
    list.append(box('call',box('metric',node('b',r.service==='image'?'图片识别 · '+r.images+' 张':'文字识别'),node('small',fmt(r.started))),
      box('metric',node('small','设备 ID'),code(r.device)),box('metric',node('small','追踪编号'),code(r.round)),
      box('metric',node('b',({done:'已完成',failed:'失败',running:'识别中'})[r.state]||r.state),node('small',r.expires?'清理于 '+fmt(r.expires):'无留存资料'))))
  }
  if(!data.calls.length)list.append(node('p','暂无调用记录'))
  rows.append(list)
  const nav=box('actions')
  const move=n=>{page+=n;refresh().catch(error)}
  if(page)nav.append(btn('上一页',()=>move(-1)))
  if(data.more)nav.append(btn('下一页',()=>move(1)))
  rows.append(nav)
  el('logs').hidden=false;drawLogs()
}
async function refresh(){
  const tick=++version
  const [,id,key]=location.hash.split('/')
  const all=await post('products')
  const selected=all.products.find(p=>p.id===id)
  const next=selected?await post(selected.id+'/accounts'):all
  const target=selected&&key?next.accounts.find(a=>encodeURIComponent(a.owner)===key):null
  if(target)Object.assign(next,await post(selected.id+'/details',{owner:target.owner,page}))
  if(tick!==version)return
  product=selected;data=next;owner=target?.owner||''
  el('exit').hidden=el('console').hidden=false
  el('login').hidden=el('settings').hidden=el('logs').hidden=true
  el('status').textContent=''
  el('diagnostics').replaceChildren()
  rows.replaceChildren()
  const trail=el('trail')
  trail.replaceChildren()
  function crumb(text,href){
    if(trail.childElementCount)trail.append(node('span',' / '))
    if(href){const link=node('a',text);link.href=href;trail.append(link)}
    else trail.append(node('strong',text))
  }
  crumb('服务板块',product?'#/':'')
  if(product)crumb(product.name,target?'#/'+product.id:'')
  if(target)crumb('调用明细')
  if(target)detail(target);else if(product)accounts();else catalog()
}
window.onhashchange=()=>{
  page=0;el('logSearch').value=el('logDay').value=''
  for(const d of document.querySelectorAll('.tools'))d.open=false
  refresh().catch(error)
}
el('login').onsubmit=async e=>{
  e.preventDefault()
  try{await post('login',Object.fromEntries(new FormData(el('login'))));el('login').reset();await refresh()}catch(e){error(e)}
}
el('exit').onclick=async()=>{try{await post('logout');location.replace('/manage')}catch(e){error(e)}}
el('reload').onclick=()=>refresh().catch(error)
refresh().catch(e=>{if(el('login').hidden)error(e)})
function renderAI(){
  const panel=el('promptEditor'),kind=el('promptType').value
  panel.replaceChildren()
  for(const [title,value] of Object.entries(data.prompts[kind])){
    const label=node('label',title),box=node('textarea','')
    box.name=title;box.maxLength=2000;box.required=true;box.rows=3;box.value=value
    label.append(box);panel.append(label)
  }
  el('format').textContent=data.format
  el('saveInfo').textContent=''
}
function drawLogs(){
  const q=el('logSearch').value.trim().toLowerCase(),date=el('logDay').value
  const out=el('diagnostics')
  out.replaceChildren()
  for(const row of data.logs){
    const at=new Date(row.created*1000)
    const day=new Date(+at-at.getTimezoneOffset()*60000).toISOString().slice(0,10)
    if(date&&day!==date)continue
    if(el('errorsOnly').checked&&row.code==='ok')continue
    if(![row.name,row.device,row.round,row.stage,row.code,row.model].join(' ').toLowerCase().includes(q))continue
    const info=node('details','')
    const summary=node('summary',at.toLocaleString('zh-CN',{hour12:false})+' · '+row.name+' · '+row.stage+' / '+row.code+' · '+row.elapsed+' ms')
    info.append(summary,node('p','追踪编号　'+row.round),node('p','设备　'+row.device+' · '+row.images+' 张图片 · '+(row.model||'客户端')),node('small',row.frames||'无堆栈'))
    out.append(info)
  }
  if(!out.childElementCount)out.append(node('p','没有符合条件的记录'))
}
{
  el('promptType').onchange=renderAI
  for(const id of ['logSearch','logDay','errorsOnly'])el(id).oninput=drawLogs
  el('promptForm').onsubmit=async e=>{
    e.preventDefault()
    const service=el('promptType').value,blocks=Object.fromEntries(new FormData(e.target))
    try{
      await post('prompts',{service,blocks})
      data.prompts[service]=blocks
      el('saveInfo').textContent='已保存，下次识别生效'
    }catch(e){el('saveInfo').textContent=e.message}
  }
}
