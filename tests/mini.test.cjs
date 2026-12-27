const {test}=require('node:test')
const assert=require('node:assert/strict')
const l=require('../miniprogram/ledger')
test('不同ID保留、同ID取最新、未定义时间不统计',()=>{
 const b=l.empty('A')
 const prefs={op:'a',stamp:1,rules:[],categories:[]}
 const row={id:'1',op:'a',stamp:5,time:'2026-12-24 10:00:00',kind:'收入',cents:101,note:'早餐'}
 l.accept(b,l.batch(b),{id:'A',cursor:1,prefs,entries:[row,{...row,id:'2'},{...row,id:'3',time:null}]})
 assert.equal(l.view(b).income,'2.02')
 l.edit(b,{id:'1',deleted:true},'new',10)
 l.accept(b,{entries:[row]}, {id:'A',cursor:2,prefs,entries:[row]})
 assert.equal(l.view(b).income,'1.01')
 assert.equal(l.batch(b).entries.length,1)
 assert.throws(()=>l.accept(b,l.batch(b),{id:'B'}))
})
test('优先用户指定，全量重新匹配规则',()=>{
 const r={note:'美团外卖',ai:'购物'}
 const p={rules:[{word:'面包,外卖,咖啡',category:'餐饮',enabled:true},{word:'美团',category:'生活',enabled:true}]}
 assert.equal(l.classify(r,p).category,'餐饮')
 p.rules.reverse()
 assert.equal(l.classify(r,p).category,'生活')
 assert.equal(l.classify({...r,manual:'其他'},p).category,'其他')
})
test('未登录的小程序不能创建本地账本或发起同步',async()=>{
 let page,requests=0
 global.Page=p=>page=p
 global.wx={getStorageSync:()=>null,onNetworkStatusChange(){},request(){requests++}}
 require('../miniprogram/pages/book/index')
 page.onLoad()
 await page.refresh()
 await page.save()
 assert.equal(requests,0)
 assert.equal(page.data.ready,false)
})

test('月度明细、分类图标和排行独立于其他月份',()=>{
 const b=l.empty('a')
 b.prefs={rules:[],icons:{餐饮:'🍜'}}
 const r={note:'午餐',time:'2026-12-24 10:00:00',manual:'餐饮',cents:1250,kind:'支出'}
 b.rows={a:r,b:{...r,time:'2026-11-11 11:11:11'},c:{...r,kind:'收入'}}
 const v=l.view(b,'2026-12','餐饮','支出','午')
 assert.equal(v.rows.length,1)
 assert.equal(v.ranking[0].icon,'🍜')
 assert.equal(v.ranking[0].percent,'100.0')
 assert.equal(v.expense,'12.50')
})

test('小程序切换月份、支出详情和规则分页',()=>{
 let page
 global.Page=p=>page=p
 global.wx={pageScrollTo(){}}
 delete require.cache[require.resolve('../miniprogram/pages/book/index')]
 require('../miniprogram/pages/book/index')
 page.setData=d=>Object.assign(page.data,d)
 page.book=l.empty('a')
 page.book.prefs={categories:['餐饮'],rules:Array.from({length:11},(_,i)=>({enabled:true,category:'餐饮',word:'餐'+i}))}
 page.book.rows={a:{id:'a',time:'2026-12-25 12:30:00',cents:1200,note:'餐1',kind:'支出'}}
 page.changeMonth({detail:{value:'2026-12'}})
 assert.equal(page.data.expense,'12.00')
 page.go(1)
 page.showBills({currentTarget:{dataset:{category:'餐饮'}}})
 assert.equal(page.data.rows.length,1)
 page.go(2)
 page.openRules()
 assert.equal(page.data.rules.length,10)
 page.flipRules({currentTarget:{dataset:{page:1}}})
 assert.equal(page.data.rules[0].word,'餐10')
 page.changeMonth({detail:{value:'2026-11'}})
 assert.equal(page.data.rows.length,0)
})

test('AI 候选按同秒同金额去重，默认不采纳新分类',()=>{
 const b=l.empty('a')
 b.prefs={rules:[{word:'早餐',category:'餐饮',enabled:true}],categories:['餐饮'],icons:{},checkAll:true}
 const raw=[
  {amount:'12.50',kind:'支出',note:'早餐',category:'餐饮',time:'2026-12-27 08:15:20'},
  {amount:'12.50',kind:'支出',note:'早餐',category:'餐饮',time:'2026-12-27 08:15:20'},
  {amount:'16.90',kind:'支出',note:'淘宝',category:'网购',time:'2026-12-27 14:25:00'},
  {amount:'8.00',kind:'支出',note:'未知',category:'',time:'2026-12-27 9:00'}
 ]
 const rows=l.candidates(b,raw,'r1',true)
 assert.equal(rows.length,3)
 assert.equal(rows[0].category,'餐饮')
 assert.equal(rows[1].imageRound,'r1')
 assert.equal(rows[1].ai,'网购')
 assert.equal(l.reviewCategory(rows[1],b,false),'未分类')
 assert.equal(l.reviewCategory(rows[1],b,true),'网购')
 rows[1].manual='生活'
 assert.equal(l.reviewCategory(rows[1],b,false),'生活')
 assert.equal(rows[2].time,null)
 assert.throws(()=>l.candidates(b,[{amount:'bad',kind:'支出'}],'r2',true))
})

test('允许新增分类偏好随设置保存',()=>{
 const b=l.empty('a')
 b.prefs={categories:['餐饮'],rules:[],icons:{},stamp:1,op:'o'}
 l.setPrefs(b,{allowNewCategory:true},'o2',10)
 assert.equal(b.prefs.allowNewCategory,true)
 assert.equal(b.prefsPending,true)
})
