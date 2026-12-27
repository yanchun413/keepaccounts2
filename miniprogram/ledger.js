// Pure ledger operations shared by the mini program and the web client.
function empty(id) {
  return { id, cursor: 0, rows: {}, prefs: null, pending: {}, prefsPending: false }
}
function later(a, b) {
  return !b || a.stamp > b.stamp || (a.stamp === b.stamp && a.op > b.op)
}
function classify(row, prefs) {
  const text = row.note.toLowerCase()
  const hit = prefs.rules.find(r => r.enabled && r.word.toLowerCase().split(/[,，]/).some(w => w.trim() && text.includes(w.trim())))
  const keyword = hit ? hit.category : null
  return { ...row, keyword, category: row.manual || keyword || row.ai || '未分类' }
}
const marks=['🍜','🥐','☕','🧋','🍎','🍰','🥗','🍺','🚇','🚌','🚕','🚗','✈️','🏠','🛍️','👗','💊','🏥','🎮','🎬','📚','💰','🎁','🏃','🧾','🐾','🏷️']
const markGroups=[
  [/餐|饭|吃|面/,'🍜'],[/茶/,'🧋'],[/咖啡/,'☕'],[/宠物|狗|猫/,'🐾'],[/旅游|旅行|飞机/,'✈️'],
  [/交通|地铁/,'🚇'],[/车/,'🚗'],[/房|住/,'🏠'],[/衣|服饰/,'👗'],[/购物|超市/,'🛍️'],
  [/医疗|医院/,'🏥'],[/娱乐/,'🎮'],[/电影/,'🎬'],[/书|学习/,'📚'],[/收入|工资/,'💰'],
  [/礼/,'🎁'],[/运动/,'🏃'],[/生活|日用/,'🧾'],[/其他/,'🏷️'],[/零食/,'🍰'],[/公交/,'🚌'],
]
function suggestMark(name) {
  for (const [pattern, mark] of markGroups) if (pattern.test(name)) return mark
  return '🏷️'
}
function validTime(value) {
  if (typeof value !== 'string') return null
  const s = value.trim()
  if (!/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(s)) return null
  const [date, time] = s.split(' ')
  const [y, m, d] = date.split('-').map(Number)
  const [hh, mm, ss] = time.split(':').map(Number)
  const t = new Date(y, m - 1, d, hh, mm, ss)
  if (t.getFullYear() !== y || t.getMonth() !== m - 1 || t.getDate() !== d ||
    t.getHours() !== hh || t.getMinutes() !== mm || t.getSeconds() !== ss) return null
  return s
}
function candidates(book, raw, round, image) {
  const prefs = book.prefs || {}
  const seen = new Set()
  for (const r of Object.values(book.rows || {})) {
    if (r.deleted) continue
    if (r.time != null &&
      (prefs.checkAll !== false || r.imageRound != null || r.textRound != null))
      seen.add(r.time + '|' + r.cents)
  }
  if (!Array.isArray(raw)) throw Error('识别格式不完整，未写入账单')
  const result = []
  for (const v of raw) {
    if (!v || typeof v !== 'object') throw Error('识别格式不完整，未写入账单')
    let n = 0
    try { n = cents(String(v.amount ?? '')) } catch (_) { throw Error('存在无效金额或类型，请重新识别') }
    if (!n || n <= 0 || !['支出', '收入', '不计收支'].includes(v.kind))
      throw Error('存在无效金额或类型，请重新识别')
    const time = validTime(v.time)
    if (time && seen.has(time + '|' + n)) continue
    if (time) seen.add(time + '|' + n)
    const note = String(v.note ?? '').trim()
    const cat = String(v.category ?? '').trim()
    if (note.length > 500 || cat.length > 40) throw Error('识别结果过长')
    const row = {
      note, kind: v.kind, time, cents: n,
      ai: cat === '' || cat === '未分类' || cat === '自动分类' ? null : cat,
    }
    if (image) row.imageRound = round
    else row.textRound = round
    result.push(classify(row, prefs))
  }
  return result
}
function reviewCategory(row, book, allowNew) {
  if (row.manual) return row.manual
  if (row.ai && !book.prefs.categories.includes(row.ai) && !allowNew)
    return row.keyword || '未分类'
  return row.keyword || row.ai || '未分类'
}
function view(book, month='', category='', kind='', query='') {
  const icons=book.prefs && book.prefs.icons || {}
  const needle=query.trim().toLowerCase()
  const rows = Object.values(book.rows).filter(e => !e.deleted)
    .filter(e=>(!month||(e.time||'').startsWith(month))&&(!kind||e.kind===kind))
    .map(e => classify(e, book.prefs))
    .filter(e=>(!category||e.category===category)&&(!needle||(e.note+' '+e.category).toLowerCase().includes(needle)))
    .sort((a,b) => (b.time || '').localeCompare(a.time || '') || b.stamp-a.stamp)
  const amounts=new Map()
  let income=0, expense=0
  for (const r of rows) {
    if (!r.time) continue
    if (r.kind === '收入') income += r.cents
    if (r.kind === '支出') {expense += r.cents; amounts.set(r.category,(amounts.get(r.category)||0)+r.cents)}
  }
  const money = n => (n / 100).toFixed(2)
  const mark=c=>typeof icons[c]==='string'?icons[c]:Object.prototype.hasOwnProperty.call(defaultIcons,c)?defaultIcons[c]:Array.from(c)[0]
  const ranking=Array.from(amounts,([name,n])=>({name,n,icon:mark(name),amount:money(n),percent:expense?(100*n/expense).toFixed(1):'0'})).sort((a,b)=>b.n-a.n)
  return { ranking,rows: rows.map(e => ({...e,icon:mark(e.category),amount:money(e.cents)})),
    income:money(income), expense:money(expense), balance:money(income-expense) }
}
function edit(book, fields, op, now=Date.now()) {
  const prev = book.rows[fields.id]
  const id = fields.id || op
  const row = { ...prev, ...fields, id, op, stamp:Math.max(now, prev ? prev.stamp+1 : 0) }
  book.rows[id]=row
  book.pending[id]=op
}
function setPrefs(book, fields, op, now=Date.now()) {
  book.prefs = { ...book.prefs, ...fields, op, stamp: Math.max(now, book.prefs.stamp+1) }
  book.prefsPending = true
}
function batch(book) {
  return { grouped:true, cursor:book.cursor, entries:Object.keys(book.pending).slice(0,500).map(id=>book.rows[id]),
    prefs:book.prefsPending ? book.prefs : null }
}
function accept(book, sent, reply) {
  if (reply.id !== book.id) throw Error('云账号已切换')
  if(reply.reset)Object.assign(book,empty(book.id))
  for (const r of reply.entries) {
    if (later(r,book.rows[r.id])) book.rows[r.id]=r
  }
  if (later(reply.prefs, book.prefs) || reply.prefs.op===book.prefs.op) book.prefs=reply.prefs
  for (const r of sent.entries) {
    if (book.pending[r.id] === r.op) delete book.pending[r.id]
  }
  if (sent.prefs && sent.prefs.op===book.prefs.op || reply.prefs.op===book.prefs.op)
    book.prefsPending=false
  book.cursor = Math.max(book.cursor,reply.cursor)
}
function cents(s) {
  if (!/^\d{1,10}(\.\d{1,2})?$/.test(s)) throw Error('请输入最多两位小数的金额')
  const parts=s.split('.')
  const n=Number(parts[0])*100+Number(((parts[1]||'')+'00').slice(0,2))
  if (n>999999999999) throw Error('金额过大')
  return n
}
function nickname(book) {
  if(book.prefs.nickname) return book.prefs.nickname
  let n=0
  for(const c of book.id) n=(n*31+c.charCodeAt(0))%1000000
  return ['晴空','薄荷','星光','海风','暖阳','月光'][n%6]+
    ['海豚','小熊','白鲸','小鹿','松鼠'][Math.floor(n/6)%5]+Math.floor(n/30)%1000
}
const defaultIcons={餐饮:'🍜',交通:'🚆',购物:'🛍️',住房:'🏠',生活:'🧺',医疗:'💊',娱乐:'🎮',工资:'💰',其他:'🏷️'}
const ledger = {nickname,defaultIcons,marks,suggestMark,validTime,candidates,reviewCategory,empty, view, classify, edit, batch, accept, cents, setPrefs}
if (typeof module !== 'undefined') module.exports=ledger
