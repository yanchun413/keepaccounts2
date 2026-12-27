'use strict'
const el=id=>document.getElementById(id)
const ai=document.querySelector('main').dataset.app==='ai'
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
function line(...children){
  const row=node('div','','line')
  row.append(...children)
  return row
}
function draw(){
  const q=el('filter').value.trim().toLowerCase()
  const rows=(ai?data.calls:data.users).filter(v=>(v.name+' '+(v.device||'')+' '+(v.round||'')).toLowerCase().includes(q))
  el('count').textContent=(ai?'调用记录':'云账号')+' · '+rows.length
  el('rows').replaceChildren(...rows.map(v=>{
    if(!ai)return line(node('strong',v.name),node('span',v.admin?'管理员':'普通用户'),node('span',v.active?'正常':'停用'),
      v.id===data.self?node('small','当前账号'):control('账号',!v.active,{id:v.id,active:!v.active}))
    const meta=node('div',v.name+' · '+(v.owner.startsWith('local:')?'本地':'云账号'))
    meta.append(node('small','设备 '+v.device))
    const date=t=>new Date(t*1000).toLocaleString('zh-CN',{hour12:false})
    const info=node('div',(v.images?v.images+' 张图片':'文字识别')+' · '+({running:'处理中',done:'已完成',failed:'失败'})[v.state])
    info.append(node('small',date(v.started)),node('small',v.round),node('small',v.expires?'清理时间 '+date(v.expires):'无留存资料'))
    const buttons=node('div','','actions')
    buttons.append(toggle('账号','account',v.owner),toggle('设备','device',v.device))
    return line(meta,info,buttons)
  }))
  if(!rows.length)el('rows').append(node('p','暂无匹配记录'))
}
async function refresh(){
  data=await post('overview')
  el('login').hidden=true
  el('exit').hidden=el('console').hidden=false
  el('status').textContent=''
  if(ai){
    renderAI();drawLogs()
    el('services').replaceChildren(line('平台总开关',toggle('全部服务','global','all')),
      ...data.services.map(k=>line(k==='image'?'图片识别':'文字识别',toggle('服务','service',k))))
    el('blocked').replaceChildren(...data.blocked.filter(v=>['device','account'].includes(v.scope))
      .map(v=>line(node('small',v.target),toggle(v.scope==='device'?'设备':'账号',v.scope,v.target))))
  }
  draw()
}
el('filter').oninput=draw
el('login').onsubmit=async e=>{
  e.preventDefault()
  try{await post('login',Object.fromEntries(new FormData(el('login'))));el('login').reset();await refresh()}catch(e){error(e)}
}
el('exit').onclick=async()=>{try{await post('logout');location.replace(ai?'/manage':'/user')}catch(e){error(e)}}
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
if(ai){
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
