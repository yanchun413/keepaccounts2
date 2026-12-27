'use strict'
const el=id=>document.getElementById(id),notice=document.querySelector('output')
const ticket=location.hash.slice(1)
history.replaceState(null,'',location.pathname)
let mode='login'
function select(key){
  mode=key
  el('nick').hidden=key!=='register'
  el('pwd').hidden=key==='login'
  el('submit').textContent={login:'验证并获取绑定码',register:'注册并获取绑定码',reset:'重设密码'}[key]
  for(const id of ['login','register','reset'])el(id).setAttribute('aria-pressed',String(id===key))
  for(const id of ['password','code'])el(id).value=''
  notice.textContent=''
}
for(const id of ['login','register','reset'])el(id).onclick=()=>select(id)
async function submit(send){
  if(!ticket)return notice.textContent='请回到微信发送「绑定」，重新打开链接。'
  const body={action:send?'code':mode,email:el('email').value.trim(),ticket,reset:mode==='reset'}
  if(!body.email||!el('email').checkValidity())return notice.textContent='请填写正确的邮箱地址。'
  if(!send){
    body.code=el('code').value.trim()
    if(!/^\d{6}$/.test(body.code))return notice.textContent='请输入 6 位邮箱验证码。'
    if(mode!=='login'){
      body.password=el('password').value
      if(body.password.length<8)return notice.textContent='密码至少 8 位。'
    }
    if(mode==='register'){
      body.name=el('name').value.trim()
      if(!/^[a-zA-Z][a-zA-Z0-9]{3,19}$/.test(body.name))return notice.textContent='用户名需 4–20 位字母或数字，以字母开头。'
    }
  }
  const buttons=document.querySelectorAll('button')
  buttons.forEach(b=>b.disabled=true)
  try{
    const res=await fetch('/wechat/account',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)})
    const data=await res.json()
    if(!res.ok)return notice.textContent=typeof data.detail==='string'?data.detail:'信息有误，请检查输入。'
    if(send)return notice.textContent='验证码已发送，5 分钟内有效。'
    el('fields').replaceChildren()
    notice.textContent=body.reset?'密码已重设，请回微信重新绑定。':
      '已验证 '+data.name+'。请在 5 分钟内回到原微信客服会话，发送下面一行完成绑定。\n绑定 '+data.pin
  }catch{notice.textContent='连接失败，请检查网络后重试。'}
  finally{buttons.forEach(b=>b.disabled=false)}
}
el('send').onclick=()=>submit(true)
el('submit').onclick=()=>submit(false)
select(mode)
