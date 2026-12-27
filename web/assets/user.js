const el=id=>document.getElementById(id)
let session,book
async function post(path,data){
  const res=await fetch('/api/'+path,{method:'POST',headers:{'Content-Type':'application/json',
    ...(session?{Authorization:'Bearer '+session.token}:{})},body:JSON.stringify(data)})
  const value=await res.json()
  if(!res.ok){
    if(session&&[401,403,410].includes(res.status)){
      session=book=null
      for(const id of ['rows','total','category','rank','title','page'])el(id).replaceChildren()
      el('query').value=el('kind').value=''
      el('book').hidden=el('exit').hidden=true
      el('welcome').hidden=false
    }
    throw Error(value.detail||'无法完成请求')
  }
  return value
}
async function refresh(){
  const current=session
  const sent=ledger.batch(book)
  const reply=await post('sync',sent)
  if(current!==session)return
  ledger.accept(book,sent,reply)
  el('admin').hidden=!reply.admin
  el('title').textContent=ledger.nickname(book)+' 的账本'
  const select=el('category'), prior=select.value
  select.replaceChildren(new Option('全部分类',''),...[...book.prefs.categories,'未分类'].map(c=>new Option(c,c)))
  select.value=prior
  if(select.selectedIndex<0)select.selectedIndex=0
  render()
  el('welcome').hidden=true
  el('exit').hidden=el('book').hidden=false
  el('status').textContent=''
}
let page=1
const thisMonth=()=>{const d=new Date();return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')}
el('month').value=thisMonth()
function node(tag,text){const n=document.createElement(tag);n.textContent=text;return n}
function resetPage(){page=1;render()}
function render(){
  if(!book||!book.prefs)return
  const state=ledger.view(book,el('month').value,el('category').value,el('kind').value,el('query').value)
  const pages=Math.max(1,Math.ceil(state.rows.length/20))
  page=Math.max(1,Math.min(page,pages))
  el('page').textContent=page+' / '+pages
  el('prev').disabled=page===1
  el('next').disabled=page===pages
  el('total').replaceChildren(...[['支出','−¥ '+state.expense],['收入','¥ '+state.income],['笔数',state.rows.length]].map(([k,v])=>{const n=node('span',k);n.append(node('b',v));return n}))
  el('rows').replaceChildren(...state.rows.slice((page-1)*20,page*20).map(r=>{
    const row=node('div',''),title=node('div',r.note||r.category),amount=node('b',({'支出':'− ','收入':'+ ','不计收支':'不计 '})[r.kind]+r.amount)
    row.className='line'
    if(r.kind==='收入')amount.className='green'
    title.append(node('small',r.category+' · '+(r.time||'未定义时间')))
    row.append(node('i',r.icon),title,amount)
    return row
  }))
  if(!state.rows.length)el('rows').textContent='当前筛选下没有账单'
  el('rank').replaceChildren(...state.ranking.map(c=>{
    const btn=node('button',c.name+'  ·  '+c.percent+'%'),bar=node('span','')
    btn.append(node('b','¥'+c.amount),bar)
    bar.style.width=c.percent+'%'
    btn.onclick=()=>{el('category').value=c.name;el('kind').value='支出';resetPage()}
    return btn
  }))
  if(!state.ranking.length)el('rank').textContent='暂无支出'
}
for(const id of ['month','query','kind','category'])el(id).oninput=resetPage
el('all').onclick=()=>{el('month').value='';resetPage()}
el('clear').onclick=()=>{el('month').value=thisMonth();el('kind').value='';el('category').value='';el('query').value='';resetPage()}
el('prev').onclick=()=>{page--;render()}
el('next').onclick=()=>{page++;render()}
const show=e=>{el('status').textContent=e.message}
const form=el('login')
let mode
function choose(next){
  mode=next
  form.reset()
  el('status').textContent=''
  const fields={password:['name','password'],email:['email','code'],register:['email','code','name','password'],reset:['email','code','password']}
  for(const input of form.querySelectorAll('input')){
    input.closest('label').hidden=input.disabled=!fields[next].includes(input.name)
  }
  form.elements.password.autocomplete=['reset','register'].includes(mode)?'new-password':'current-password'
  form.elements.name.placeholder=mode==='register'?'字母开头，4–20 位字母或数字':'输入用户名'
  form.elements.password.placeholder=mode==='password'?'请输入密码':'至少 8 位新密码'
  for(const button of form.querySelectorAll('[data-mode]'))button.setAttribute('aria-pressed',button.dataset.mode===mode)
  el('submit').textContent=mode==='register'?'注册并查看账本':mode==='reset'?'设置新密码':'登录并查看账本'
  form.querySelector('h2').textContent=mode==='register'?'创建云账号':mode==='reset'?'设置新密码':'登录云账号'
}
for(const button of form.querySelectorAll('[data-mode]'))button.onclick=()=>choose(button.dataset.mode)
choose('password')
el('send').onclick=async()=>{
  if(!form.elements.email.reportValidity())return
  el('send').disabled=true
  try{
    await post('code',{email:form.elements.email.value,purpose:mode==='reset'?'password':'login'})
    el('status').textContent='验证码已发送，5 分钟内有效'
  }catch(e){show(e)}finally{el('send').disabled=false}
}
el('login').onsubmit=async e=>{
  e.preventDefault()
  try{
    const form=e.currentTarget
    const body=Object.fromEntries(new FormData(form))
    if(mode==='reset'){
      await post('password',body)
      choose('password')
      el('status').textContent='请使用新密码登录'
      return
    }
    session=await post(mode==='password'?'web-login':'web-verify',body)
    form.reset()
    book=ledger.empty(session.id)
    await refresh()
  }catch(err){show(err)}
}
el('refresh').onclick=()=>refresh().catch(show)
el('exit').onclick=async()=>{if(!confirm('退出当前云账本？')||!confirm('确认退出登录？云端数据将保留。'))return;try{await post('logout',{})}finally{location.replace('/user')}}


// A downgrade on another device must also close an open web ledger.
setInterval(()=>{if(session&&book&&!el('book').hidden)refresh().catch(show)},30000)
