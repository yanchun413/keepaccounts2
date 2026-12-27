// Exercise production page logic using a WeChat host adapter backed by local HTTP.
const assert=require('node:assert/strict')
const crypto=require('node:crypto')
const url=process.argv[2]
let screen,offline=false
const store=new Map()
global.Page=cfg=>{screen=cfg;screen.setData=changes=>Object.assign(screen.data,changes)}
global.wx={
  getStorageSync:k=>structuredClone(store.get(k)),
  setStorageSync:(k,v)=>store.set(k,structuredClone(v)),
  removeStorageSync:k=>store.delete(k),onNetworkStatusChange(){},
  getRandomValues:({success,length})=>success({randomValues:crypto.randomBytes(length)}),
  pageScrollTo(){},showToast:({title})=>assert.fail(title),
  request:async opt=>{
    if(offline)return opt.fail()
    const res=await fetch(url+new URL(opt.url).pathname,{method:opt.method,
      headers:{...opt.header,'Content-Type':'application/json'},body:JSON.stringify(opt.data)})
    opt.success({statusCode:res.status,data:await res.json()})
  }
}
require('../miniprogram/pages/book/index')
async function test(){
 screen.onLoad()
 await screen.refresh()
 assert.equal(screen.data.ready,false)
 screen.setData({name:'CloudTester',password:'local-test-only'})
 await screen.login()
 assert.equal(screen.data.ready,true,screen.data.error)
 screen.go(3)
 await screen.openApi()
 assert.equal(screen.data.keyReady,true)
 assert.equal(screen.data.secret,'')
 await screen.keyAction('rotate')
 const key=screen.data.secret
 assert.ok(key.startsWith('xl1_'))
 screen.onHide()
 assert.equal(screen.data.secret,'')
 await screen.showKey()
 assert.equal(screen.data.secret,key)
 await screen.keyAction('revoke')
 assert.equal(screen.data.secret,'')
 assert.equal(screen.data.expiry,'')
 screen.closeApi()
 screen.go(0)
 screen.add()
 const auth=store.get('session')
 const post=async(path,data)=> (await fetch(url+'/api/'+path,{method:'POST',
 headers:{'Content-Type':'application/json',Authorization:'Bearer '+auth.token},
 body:JSON.stringify(data)})).json()
 offline=true
 screen.setData({note:'早餐',amount:'12.70'})
 await screen.save()
 assert.equal(screen.data.expense,'12.70')
 assert.equal(Object.keys(screen.book.pending).length,1)
 offline=false
 await screen.refresh()
 const server=await post('sync',{})
 assert.equal(server.entries.length,1)
 const row=server.entries[0]
 const prefs={...server.prefs,op:crypto.randomUUID(),stamp:Date.now(),rules:[{word:'早餐',category:'餐饮',enabled:true}]}
 await post('sync',{prefs,entries:[{...row,id:crypto.randomUUID(),op:crypto.randomUUID()}]})
 await screen.refresh()
 assert.equal(screen.data.rows.length,2)
 assert.equal(screen.data.rows[0].category,'餐饮')
 screen.startEdit({currentTarget:{dataset:{id:row.id}}})
 screen.setData({amount:'10.00'})
 await screen.save()
 assert.equal(screen.data.expense,'22.70')
 await post('logout',{})
 await screen.refresh()
 assert.equal(screen.data.ready,false)
 assert.equal(screen.book,null)
 console.log('cloud login / offline / reconnect / rules / multi-device merge / edit / revocation passed')
}
test().catch(e=>{console.error(e);process.exitCode=1})
