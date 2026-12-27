const l = require('../../ledger')
const base = 'https://keepaccounts2.example.com/api/'
const aiBase = 'https://useai.example.com/api/'
const pad = n => ('0' + n).slice(-2)
function timestamp() {
  const d = new Date()
  return [d.getFullYear(), pad(d.getMonth() + 1), pad(d.getDate())].join('-') + ' ' +
    [pad(d.getHours()), pad(d.getMinutes()), pad(d.getSeconds())].join(':')
}
function nowText() { return timestamp() }
function monthNow() { return timestamp().slice(0, 7) }
function monthLabel(month) {
  if (!month) return '全部时间'
  const [y, m] = month.split('-')
  return y + '年' + Number(m) + '月'
}
function shiftMonth(month, step) {
  const [y, m] = month.split('-').map(Number)
  const d = new Date(y, m - 1 + step, 1)
  return d.getFullYear() + '-' + pad(d.getMonth() + 1)
}
function formatTime(ms) {
  const d = new Date(ms)
  return [d.getFullYear(), pad(d.getMonth() + 1), pad(d.getDate())].join('-') + ' ' +
    [pad(d.getHours()), pad(d.getMinutes())].join(':')
}
function identifier() {
  return new Promise((resolve, reject) => wx.getRandomValues({
    length: 16, success: res => {
      const b = new Uint8Array(res.randomValues)
      b[6] = b[6] & 15 | 64
      b[8] = b[8] & 63 | 128
      const h = Array.from(b, x => ('0' + x.toString(16)).slice(-2)).join('')
      resolve([h.slice(0, 8), h.slice(8, 12), h.slice(12, 16), h.slice(16, 20), h.slice(20)].join('-'))
    }, fail: reject
  }))
}
async function deviceKey() {
  let key = wx.getStorageSync('deviceKey')
  if (!key) {
    key = await identifier()
    wx.setStorageSync('deviceKey', key)
  }
  return key
}
function post(path, data, session) {
  return new Promise((resolve, reject) => wx.request({
    url: base + path, method: 'POST', data, timeout: 12000,
    header: session ? { Authorization: 'Bearer ' + session.token } : {},
    success: r => r.statusCode === 200 ? resolve(r.data) : reject(Object.assign(
      Error(typeof r.data.detail === 'string' ? r.data.detail : (r.data.detail && r.data.detail.message) || '同步失败'), { status: r.statusCode })),
    fail: () => reject(Error('网络未连接'))
  }))
}
function postAi(url, data, session, timeout = 120000) {
  return new Promise((resolve, reject) => wx.request({
    url, method: 'POST', data, timeout,
    header: session ? { Authorization: 'Bearer ' + session.token } : {},
    success: r => {
      if (r.statusCode === 200) return resolve(r.data)
      const d = r.data && r.data.detail
      reject(Object.assign(Error(typeof d === 'string' ? d : (d && d.message) || '识别失败'), { status: r.statusCode }))
    },
    fail: () => reject(Error('网络未连接'))
  }))
}
function readBase64(path) {
  return new Promise((resolve, reject) => {
    wx.getFileSystemManager().readFile({
      filePath: path, encoding: 'base64',
      success: r => resolve(r.data), fail: reject
    })
  })
}
function imageMime(b64) {
  if (b64.startsWith('/9j/')) return 'image/jpeg'
  if (b64.startsWith('iVBOR')) return 'image/png'
  return 'image/jpeg'
}
function toast(title) {
  if (wx.showToast) wx.showToast({ title, icon: 'none' })
}
function categoryIcon(book, category) {
  const icons = (book.prefs && book.prefs.icons) || {}
  if (typeof icons[category] === 'string') return icons[category]
  if (Object.prototype.hasOwnProperty.call(l.defaultIcons, category)) return l.defaultIcons[category]
  return Array.from(category || '未')[0]
}
function rawAmount(value) {
  try { return (l.cents(String(value == null ? '' : value)) / 100).toFixed(2) }
  catch (_) { return String(value == null ? '' : value) }
}

Page({
  data: {
    limit: 40, tab: 0, nav: ['账本', '统计', '分类', '我的'], navIcons: ['📒', '📊', '🗂️', '👤'],
    month: monthNow(), monthLabel: monthLabel(monthNow()),
    scope: '', kindFilter: '', query: '', sortField: 'time', sortAsc: false,
    kindChips: ['全部', '支出', '收入', '不计收支'],
    kinds: ['支出', '收入', '不计收支'], kind: 0, category: 0,
    categories: ['未分类'], categoryOptions: [{ label: '全部分类', value: '' }], categoryIndex: 0, categoryLabel: '全部分类',
    rows: [], rowCount: 0, expense: '0.00', income: '0.00',
    spend: '0.00', earned: '0.00', count: 0, ranking: [],
    categoryList: [], rulePage: 0, rulePages: [1], ruleCount: 0, rules: [],
    writing: false, editing: '', amount: '', note: '', dateValue: '', timeValue: '',
    busy: false, error: '', ready: false, hasSession: false, account: '', status: '',
    avatar: '', avatarText: '蓝', nickname: '', mine: false,
    settingsOpen: false, allowNew: false, checkAll: true,
    aiOpen: false, aiMode: 'form', aiImage: true, aiText: '', aiFiles: [],
    aiBusy: false, aiProgress: '', aiError: '', aiReason: '', aiRows: [], aiSelected: 0,
    aiNewLabels: [], aiHistory: [], aiDetail: null,
    aiEditKey: '', aiEditNote: '', aiEditAmount: '', aiEditKind: 0, aiEditCategory: 0, aiEditCategories: ['未分类'], aiEditDate: '', aiEditTime: '',
    apiOpen: false, keyBusy: false, keyReady: false, secret: '', expiry: '',
    name: '', password: ''
  },
  onLoad() {
    this.session = wx.getStorageSync('session') || null
    this.net = e => { if (e.isConnected) this.refresh() }
    wx.onNetworkStatusChange(this.net)
  },
  onShow() {
    if (this.data.apiOpen) this.keyAction('status')
    this.refresh()
    this.timer = setInterval(() => this.refresh(), 30000)
  },
  onHide() { clearInterval(this.timer); this.hideKey() },
  onUnload() { this.onHide(); wx.offNetworkStatusChange(this.net) },
  async onPullDownRefresh() { try { await this.refresh() } finally { wx.stopPullDownRefresh() } },
  input(e) { this.setData({ [e.currentTarget.dataset.key]: e.detail.value }) },
  aiInput(e) { this.setData({ aiText: e.detail.value }) },
  async login() {
    if (this.data.busy) return
    this.setData({ busy: true, error: '' })
    try {
      const session = await post('login', { name: this.data.name.trim(), password: this.data.password })
      wx.setStorageSync('session', session)
      this.session = session
      this.setData({ password: '' })
      await this.refresh()
    } catch (e) { this.setData({ error: e.message || '登录失败' }) }
    finally { this.setData({ busy: false }) }
  },
  hideKey() {
    this.keyRequest = null
    clearTimeout(this.hideTimer)
    this.setData({ secret: '', keyBusy: false })
  },
  switchTab(e) { this.go(Number(e.currentTarget.dataset.tab)) },
  go(tab) {
    if (this.data.writing || !this.book || tab < 0 || tab > 3) return
    this.hideKey()
    this.setData({
      tab, mine: tab === 3, keyReady: false, expiry: '',
      apiOpen: false, settingsOpen: false, aiOpen: false, aiMode: 'form'
    })
    wx.pageScrollTo({ scrollTop: 0, duration: 0 })
  },
  onReachBottom() {
    if (this.data.ready && this.data.tab === 0 && !this.data.writing && !this.data.aiOpen && this.data.limit < this.data.rowCount) {
      this.setData({ limit: this.data.limit + 40 })
      this.draw()
    }
  },
  loadMore() {
    if (this.data.limit < this.data.rowCount) {
      this.setData({ limit: this.data.limit + 40 })
      this.draw()
    }
  },
  touchStart(e) { this.start = e.touches[0] },
  touchEnd(e) {
    const p = e.changedTouches[0], s = this.start
    if (!s || !p || this.data.writing || this.data.aiOpen || this.data.apiOpen || this.data.settingsOpen || this.data.showRules) return
    const dx = p.clientX - s.clientX
    if (Math.abs(dx) > 85 && Math.abs(dx) > 2 * Math.abs(p.clientY - s.clientY)) this.go(this.data.tab + (dx < 0 ? 1 : -1))
  },
  confirmLogout() {
    const session = this.session
    wx.showModal({
      title: '退出登录？', content: '退出当前云账号，云端账本会保留。', success: r => {
        if (r.confirm && session === this.session) wx.showModal({
          title: '确认退出当前账号？', content: '再次查看账本需要重新登录。', success: x => { if (x.confirm && session === this.session) this.logout() }
        })
      }
    })
  },
  showBills(e) {
    const category = e.currentTarget.dataset.category || ''
    this.setData({ scope: category, kindFilter: this.data.tab === 1 ? '支出' : '', query: '' })
    this.go(0)
    this.draw()
  },
  changeMonth(e) { this.setData({ month: e.detail.value }); this.draw() },
  toggleMonth() { this.setData({ month: this.data.month ? '' : monthNow() }); this.draw() },
  stepMonth(step) {
    const month = this.data.month || monthNow()
    this.setData({ month: shiftMonth(month, step) })
    this.draw()
  },
  prevMonth() { this.stepMonth(-1) },
  nextMonth() { this.stepMonth(1) },
  search(e) { this.setData({ query: e.detail.value, limit: 40 }); this.draw() },
  filterKind(e) {
    const kind = e.currentTarget.dataset.kind
    this.setData({ kindFilter: kind === '全部' ? '' : kind, limit: 40 })
    this.draw()
  },
  pickCategory(e) {
    const index = Number(e.detail.value)
    const option = this.data.categoryOptions[index] || this.data.categoryOptions[0]
    this.setData({ categoryIndex: index, scope: option.value, limit: 40 })
    this.draw()
  },
  sortBy(e) {
    const field = e.currentTarget.dataset.field
    if (this.data.sortField === field) this.setData({ sortAsc: !this.data.sortAsc })
    else this.setData({ sortField: field, sortAsc: false })
    this.draw()
  },
  openRules() { this.setData({ showRules: !this.data.showRules, rulePage: 0 }); this.draw() },
  flipRules(e) { this.setData({ rulePage: Number(e.currentTarget.dataset.page) }); this.draw() },
  jumpRules(e) { this.setData({ rulePage: Number(e.detail.value) }); this.draw() },
  add() {
    const now = nowText()
    this.cancelEdit()
    this.setData({
      writing: true, kind: 0, category: 0, amount: '', note: '',
      dateValue: now.slice(0, 10), timeValue: now.slice(11, 16)
    })
    wx.pageScrollTo({ scrollTop: 0, duration: 0 })
  },
  draw() {
    const b = this.book
    if (!b || !b.prefs) return
    const { month, scope, kindFilter, query } = this.data
    const state = l.view(b, month, scope, kindFilter, query)
    const stats = l.view(b, month)
    const rules = b.prefs.rules || []
    const pages = Math.max(1, Math.ceil(rules.length / 10))
    const rulePage = Math.max(0, Math.min(pages - 1, this.data.rulePage))
    const asc = this.data.sortAsc ? 1 : -1
    const sorted = [...state.rows].sort((a, c) => {
      let diff = 0
      if (this.data.sortField === 'amount') diff = (a.cents - c.cents) * asc
      else diff = (a.time || '').localeCompare(c.time || '') * asc
      if (diff) return diff
      return (c.stamp || 0) - (a.stamp || 0)
    })
    const categories = b.prefs.categories || []
    const categoryOptions = [{ label: '全部分类', value: '' }, ...categories.map(name => ({ label: name, value: name })), { label: '未分类', value: '未分类' }]
    let categoryIndex = categoryOptions.findIndex(o => o.value === scope)
    if (categoryIndex < 0) categoryIndex = 0
    const marks = { ...l.defaultIcons, ...(b.prefs.icons || {}) }
    const nickname = l.nickname(b)
    const allowNew = b.prefs.allowNewCategory === true
    const checkAll = b.prefs.checkAll !== false
    const aiRows = this.data.aiRows.map(r => ({
      ...r,
      amount: r.amount || ((r.cents || 0) / 100).toFixed(2),
      sign: r.kind === '收入' ? '+' : r.kind === '支出' ? '-' : '',
      category: l.reviewCategory(r, b, allowNew)
    }))
    const newNames = allowNew ? [...new Set(aiRows.filter(r => r.selected).map(r => r.ai).filter(c => c && !categories.includes(c)))] : []
    this.setData({
      monthLabel: monthLabel(month),
      categoryOptions, categoryIndex, categoryLabel: categoryOptions[categoryIndex].label,
      rows: sorted.slice(0, this.data.limit).map(r => ({
        id: r.id, icon: r.icon, category: r.category, note: (r.note || '').slice(0, 90),
        time: r.time, kind: r.kind, amount: r.amount,
        sign: r.kind === '收入' ? '+' : r.kind === '支出' ? '-' : ''
      })),
      rowCount: state.rows.length, income: state.income, expense: state.expense,
      spend: stats.expense, earned: stats.income, count: stats.rows.length, ranking: stats.ranking,
      categories: ['未分类', ...categories],
      categoryList: categories.map(name => ({
        name, icon: typeof marks[name] === 'string' ? marks[name] : Array.from(name)[0]
      })),
      rulePage, rulePages: Array.from({ length: pages }, (_, i) => i + 1),
      ruleCount: rules.length, rules: rules.slice(rulePage * 10, rulePage * 10 + 10),
      avatar: b.prefs.avatar ? 'data:image/png;base64,' + b.prefs.avatar : '',
      avatarText: Array.from(nickname)[0] || '蓝', nickname, allowNew, checkAll,
      aiRows, aiSelected: aiRows.filter(r => r.selected).length,
      aiNewLabels: newNames.map(name => ({ name, mark: l.suggestMark(name) }))
    })
  },
  openApi() { this.setData({ apiOpen: true }); return this.keyAction('status') },
  closeApi() { this.hideKey(); this.setData({ apiOpen: false }) },
  showKey() { return this.keyAction('show') },
  retryKey() { return this.keyAction('status') },
  copyKey() {
    if (this.session && this.data.secret) wx.setClipboardData({ data: this.data.secret })
  },
  changeKey(e) {
    const action = e.currentTarget.dataset.action, s = this.session
    wx.showModal({
      title: action === 'revoke' ? '撤销操作密钥？' : '生成 7 天密钥？',
      content: '当前密钥将立即失效。新密钥只应交给可信工具。',
      success: r => { if (r.confirm && this.session === s && this.data.mine) this.keyAction(action) }
    })
  },
  async keyAction(action) {
    const s = this.session
    if (!s || !this.data.mine || this.data.keyBusy) return
    this.hideKey()
    const pending = this.keyRequest = {}
    this.setData({ keyBusy: true })
    try {
      const result = await post('key/' + action, {}, s)
      if (s !== this.session || this.keyRequest !== pending) return
      this.setData({
        secret: result.key || '', keyReady: true,
        expiry: result.expires ? new Date(result.expires * 1000).toLocaleString() : ''
      })
      if (result.key) this.hideTimer = setTimeout(() => this.hideKey(), Math.min(60, result.remaining) * 1000)
    } catch (e) {
      if (s !== this.session || this.keyRequest !== pending) return
      this.setData({ keyReady: false, expiry: '' })
      if ([401, 403, 410].includes(e.status)) this.logout()
      toast(e.message || '读取失败')
    } finally {
      if (this.keyRequest === pending) this.setData({ keyBusy: false })
    }
  },
  logout() {
    this.hideKey()
    this.setData({
      mine: false, apiOpen: false, settingsOpen: false, aiOpen: false, aiMode: 'form',
      avatar: '', nickname: '', limit: 40, rowCount: 0, tab: 0, scope: '', query: '',
      kindFilter: '', showRules: false, writing: false, month: monthNow(),
      monthLabel: monthLabel(monthNow()), rules: [], ranking: [], categoryList: [],
      keyReady: false, expiry: '', aiFiles: [], aiText: '', aiRows: [], aiReason: '', aiHistory: [], aiDetail: null
    })
    const session = this.session
    this.session = null
    this.book = null
    this.running = null
    wx.removeStorageSync('session')
    this.setData({
      ready: false, hasSession: false, account: '', editing: '', rows: [], categories: ['未分类'],
      name: '', password: '', error: '', category: 0, note: '', amount: '', status: '',
      income: '', expense: ''
    })
    if (session) post('logout', {}, session).catch(() => { })
  },
  persist(book) {
    // Write before exposing success. Never drop pending edits on storage failure.
    wx.setStorageSync('cloud:' + book.id, book)
    this.book = book
    this.draw()
    this.setData({ ready: true, account: this.session ? this.session.name : this.data.account })
  },
  async refresh() {
    const s = this.session
    if (!s || this.running === s) return
    this.running = s
    try {
      const identity = await post('me', {}, s)
      if (this.session !== s) return
      if (identity.id !== s.id) { this.logout(); return }
      const stored = wx.getStorageSync('cloud:' + s.id)
      const book = this.book || (stored && stored.id === s.id ? stored : l.empty(s.id))
      const sent = l.batch(book)
      const reply = await post('sync', sent, s)
      if (this.session !== s) return
      const updated = JSON.parse(JSON.stringify(this.book || book))
      l.accept(updated, sent, reply)
      this.persist(updated)
      this.setData({ status: Object.keys(updated.pending).length ? '有记录待同步' : '已同步' })
    } catch (e) {
      if (this.session !== s) return
      if (e.status === 410) { this.logout(); this.setData({ error: '原云账号已降级，请切换云账号' }); return }
      if (e.status === 401 || e.status === 403) { this.logout(); this.setData({ error: '请重新登录云账号' }); return }
      if (!this.book) this.setData({ error: e.message || '登录后需要联网同步', hasSession: true })
      else this.setData({ status: e.message === '网络未连接' ? '离线 · 恢复后自动同步' : '同步失败，请下拉重试' })
    } finally { if (this.running === s) this.running = null }
  },
  startEdit(e) {
    const row = this.book && this.book.rows[e.currentTarget.dataset.id]
    if (!row || row.deleted) return
    this.setData({
      writing: true, editing: row.id, amount: (row.cents / 100).toFixed(2), note: row.note || '',
      kind: Math.max(0, this.data.kinds.indexOf(row.kind)),
      category: Math.max(0, this.data.categories.indexOf(row.manual)),
      dateValue: row.time ? row.time.slice(0, 10) : '',
      timeValue: row.time ? row.time.slice(11, 16) : ''
    })
    wx.pageScrollTo({ scrollTop: 0, duration: 0 })
  },
  cancelEdit() { this.setData({ writing: false, editing: '', amount: '', note: '', dateValue: '', timeValue: '', category: 0, kind: 0 }) },
  pickDate(e) { this.setData({ dateValue: e.detail.value }) },
  pickTime(e) { this.setData({ timeValue: e.detail.value }) },
  clearTime() { this.setData({ dateValue: '', timeValue: '' }) },
  async save() {
    if (!this.book || this.data.busy) return
    const s = this.session
    this.setData({ busy: true })
    try {
      const n = l.cents(this.data.amount)
      if (!n) throw Error('金额需大于零')
      const id = await identifier()
      if (s !== this.session) return
      const book = JSON.parse(JSON.stringify(this.book))
      const key = this.data.editing
      if (key && (!book.rows[key] || book.rows[key].deleted)) throw Error('账单已删除')
      const time = this.data.dateValue && this.data.timeValue ? this.data.dateValue + ' ' + this.data.timeValue + ':00' : null
      const category = Number(this.data.category) ? this.data.categories[this.data.category] : null
      l.edit(book, {
        id: key || id, cents: n, kind: this.data.kinds[this.data.kind],
        time, note: (this.data.note || '').trim(),
        manual: category && category !== '未分类' ? category : null
      }, id)
      this.persist(book)
      this.cancelEdit()
      this.setData({ status: '待同步' })
      await this.refresh()
    } catch (e) { toast(e.message || '未保存，请检查存储空间') }
    finally { this.setData({ busy: false }) }
  },
  remove(e) {
    const id = e.currentTarget.dataset.id, s = this.session
    wx.showModal({
      title: '删除这笔账单？', content: '同步后其他设备也会删除这笔账单。', success: async r => {
        if (!r.confirm || s !== this.session) return
        try {
          const op = await identifier()
          if (s !== this.session) return
          const book = JSON.parse(JSON.stringify(this.book))
          l.edit(book, { id, deleted: true }, op)
          this.persist(book)
          this.setData({ status: '待同步' })
          await this.refresh()
        } catch (_) { toast('删除未保存') }
      }
    })
  },
  addCategory() {
    if (!this.book) return
    wx.showModal({
      title: '新建分类', editable: true, placeholderText: '输入分类名称', success: async res => {
        if (!res.confirm) return
        const name = String(res.content || '').trim()
        if (!name) return toast('请输入分类名称')
        if (name.length > 40) return toast('分类名称最多 40 个字')
        const s = this.session
        if (!s || !this.book) return
        if (this.book.prefs.categories.includes(name)) return toast('分类已存在')
        if (this.book.prefs.categories.length >= 500) return toast('分类数量过多')
        try {
          const book = JSON.parse(JSON.stringify(this.book))
          const op = await identifier()
          if (s !== this.session) return
          const icons = { ...(book.prefs.icons || {}), [name]: l.suggestMark(name) }
          l.setPrefs(book, { categories: [...book.prefs.categories, name], icons }, op)
          this.persist(book)
          this.setData({ status: '待同步' })
          this.refresh().catch(() => { })
        } catch (err) { toast(err.message || '保存失败') }
      }
    })
  },
  openSettings() {
    if (!this.book) return
    this.setData({ settingsOpen: true, allowNew: this.book.prefs.allowNewCategory === true, checkAll: this.book.prefs.checkAll !== false })
  },
  closeSettings() { this.setData({ settingsOpen: false }) },
  toggleAllowNew(e) { this.updatePref('allowNewCategory', !!e.detail.value) },
  toggleCheckAll(e) { this.updatePref('checkAll', !!e.detail.value) },
  async updatePref(key, value) {
    const s = this.session
    if (!s || !this.book) return
    try {
      const book = JSON.parse(JSON.stringify(this.book))
      const op = await identifier()
      if (s !== this.session) return
      l.setPrefs(book, { [key]: value }, op)
      this.persist(book)
      this.setData({ status: '待同步' })
      this.refresh().catch(() => { })
    } catch (err) { toast(err.message || '保存失败') }
  },
  openAi() {
    this.setData({
      aiOpen: true, aiMode: 'form', aiImage: true, aiText: '', aiFiles: [],
      aiBusy: false, aiProgress: '', aiError: '', aiReason: '', aiRows: [], aiSelected: 0,
      aiNewLabels: [], aiDetail: null
    })
  },
  aiBack() {
    if (this.data.aiBusy) return
    const mode = this.data.aiMode
    if (mode === 'edit') { this.setData({ aiMode: 'review', aiError: '' }); return }
    if (mode === 'detail') { this.setData({ aiMode: 'history' }); return }
    if (mode === 'history') { this.setData({ aiMode: 'form' }); return }
    this.setData({
      aiOpen: false, aiMode: 'form', aiFiles: [], aiText: '', aiError: '',
      aiRows: [], aiReason: '', aiSelected: 0, aiNewLabels: [], aiDetail: null
    })
  },
  setAiMode(e) {
    if (this.data.aiBusy) return
    this.setData({ aiImage: e.currentTarget.dataset.image === '1', aiError: '' })
  },
  chooseAiImages() {
    if (this.data.aiBusy) return
    const remain = 50 - this.data.aiFiles.length
    if (remain <= 0) return toast('最多 50 张')
    wx.chooseMedia({
      count: Math.min(9, remain), mediaType: ['image'], sourceType: ['album', 'camera'], sizeType: ['compressed'],
      success: res => {
        const files = (res.tempFiles || []).map(f => f.tempFilePath).filter(Boolean)
        this.setData({ aiFiles: [...this.data.aiFiles, ...files].slice(0, 50), aiError: '' })
      },
      fail: err => {
        if (!String(err && err.errMsg || '').includes('cancel')) toast('无法读取图片，请重新选择')
      }
    })
  },
  removeAiImage(e) {
    const index = Number(e.currentTarget.dataset.index)
    const files = this.data.aiFiles.slice()
    files.splice(index, 1)
    this.setData({ aiFiles: files })
  },
  saveRound(round) {
    if (!this.book) return
    const key = 'aiRounds:' + this.book.id
    const list = wx.getStorageSync(key) || []
    wx.setStorageSync(key, [round, ...list].slice(0, 20))
  },
  async aiSubmit() {
    if (this.data.aiBusy || !this.book || !this.session) return
    const s = this.session, b = this.book, image = this.data.aiImage
    const text = (this.data.aiText || '').trim()
    if (image && !this.data.aiFiles.length) return toast('请先选择账单图片')
    if (!image && !text) return toast('请先输入记账内容')
    if (image && this.data.aiFiles.length > 50) return toast('每轮最多 50 张')
    const consent = wx.getStorageSync('consent:' + b.id)
    if (consent !== s.id) {
      const ok = await new Promise(resolve => wx.showModal({
        title: '使用小蓝云端 AI？',
        content: '本轮图片或文字、分类和启用的关键词将发送给 AI 模型处理。识别资料最多保留 24 小时，到期自动删除。',
        confirmText: '同意并继续', cancelText: '取消',
        success: r => resolve(r.confirm), fail: () => resolve(false)
      }))
      if (!ok) return
      wx.setStorageSync('consent:' + b.id, s.id)
    }
    this.setData({ aiBusy: true, aiError: '', aiProgress: '正在准备…' })
    try {
      const round = await identifier()
      if (s !== this.session || b.id !== this.book.id) return
      const images = []
      if (image) {
        for (let i = 0; i < this.data.aiFiles.length; i++) {
          this.setData({ aiProgress: '正在读取图片 ' + (i + 1) + '/' + this.data.aiFiles.length })
          const b64 = await readBase64(this.data.aiFiles[i])
          if (!b64) throw Error('图片读取失败')
          images.push('data:' + imageMime(b64) + ';base64,' + b64)
        }
        if (images.join('').length > 22400000) throw Error('图片总量过大，请减少图片')
      }
      this.setData({ aiProgress: '上传并识别中…' })
      const device = await deviceKey()
      const body = {
        deviceKey: device, round, text: image ? '' : text, images,
        categories: b.prefs.categories || [],
        rules: (b.prefs.rules || []).filter(r => r.enabled),
        today: timestamp().slice(0, 10)
      }
      const reply = await postAi(aiBase + 'bills', body, s)
      if (s !== this.session || b.id !== this.book.id) return
      if (reply.round !== round) throw Error('识别轮次不匹配')
      const rawRows = reply.rows || []
      const found = l.candidates(b, rawRows, round, image)
      if (!found.length) throw Error('没有新账单，重复项已跳过')
      let reason = reply.reason || ('识别出 ' + rawRows.length + ' 笔候选账单。')
      if (found.length < rawRows.length) reason += ' 已跳过 ' + (rawRows.length - found.length) + ' 笔同秒同金额的重复项。'
      this.saveRound({ id: round, image, created: Date.now(), source: image ? null : text, reason, rows: rawRows })
      const rows = found.map((r, i) => ({ key: round + '-' + i, ...r, selected: true }))
      this.setData({ aiMode: 'review', aiRows: rows, aiSelected: rows.length, aiReason: reason, aiBusy: false, aiProgress: '', aiError: '' })
      this.draw()
    } catch (e) {
      if (s === this.session) this.setData({ aiBusy: false, aiProgress: '', aiError: e.message || '识别失败' })
    }
  },
  aiEdit(e) {
    if (this.data.aiBusy || !this.book) return
    const key = e.currentTarget.dataset.key
    const row = this.data.aiRows.find(r => r.key === key)
    if (!row) return
    const b = this.book
    const allowNew = b.prefs.allowNewCategory === true
    const initial = l.reviewCategory(row, b, allowNew)
    const cats = ['未分类', ...b.prefs.categories]
    if (row.ai && (allowNew || b.prefs.categories.includes(row.ai)) && !cats.includes(row.ai)) cats.push(row.ai)
    if (!cats.includes(initial)) cats.push(initial)
    this.setData({
      aiMode: 'edit', aiEditKey: key, aiEditNote: row.note || '',
      aiEditAmount: ((row.cents || 0) / 100).toFixed(2),
      aiEditKind: Math.max(0, this.data.kinds.indexOf(row.kind)),
      aiEditCategory: Math.max(0, cats.indexOf(initial)),
      aiEditCategories: cats,
      aiEditDate: row.time ? row.time.slice(0, 10) : '',
      aiEditTime: row.time ? row.time.slice(11, 16) : ''
    })
  },
  aiEditDateChange(e) { this.setData({ aiEditDate: e.detail.value }) },
  aiEditTimeChange(e) { this.setData({ aiEditTime: e.detail.value }) },
  aiEditClearTime() { this.setData({ aiEditDate: '', aiEditTime: '' }) },
  aiSaveEdit() {
    if (!this.book) return
    const row = this.data.aiRows.find(r => r.key === this.data.aiEditKey)
    if (!row) return
    try {
      const n = l.cents(this.data.aiEditAmount)
      if (!n) throw Error('金额需大于零')
      let time = null
      if (this.data.aiEditDate || this.data.aiEditTime) {
        if (!this.data.aiEditDate || !this.data.aiEditTime) throw Error('请补全交易日期和时间')
        time = l.validTime(this.data.aiEditDate + ' ' + this.data.aiEditTime + ':00')
        if (!time) throw Error('时间格式不正确')
      }
      const cat = this.data.aiEditCategories[this.data.aiEditCategory] || '未分类'
      const updated = {
        ...row, cents: n, kind: this.data.kinds[this.data.aiEditKind],
        note: (this.data.aiEditNote || '').trim(), time,
        manual: cat === '未分类' ? null : cat
      }
      if (cat === '未分类') updated.ai = null
      const next = l.classify(updated, this.book.prefs)
      const rows = this.data.aiRows.map(r => r.key === next.key ? next : r)
      this.setData({ aiRows: rows, aiMode: 'review', aiError: '' })
      this.draw()
    } catch (err) { toast(err.message || '未保存') }
  },
  aiToggle(e) {
    if (this.data.aiBusy) return
    const key = e.currentTarget.dataset.key
    const rows = this.data.aiRows.map(r => r.key === key ? { ...r, selected: !r.selected } : r)
    this.setData({ aiRows: rows })
    this.draw()
  },
  aiToggleAll() {
    if (this.data.aiBusy) return
    const all = this.data.aiSelected !== this.data.aiRows.length
    const rows = this.data.aiRows.map(r => ({ ...r, selected: all }))
    this.setData({ aiRows: rows })
    this.draw()
  },
  async aiConfirm() {
    if (this.data.aiBusy || !this.book || !this.session) return
    const selected = this.data.aiRows.filter(r => r.selected)
    if (!selected.length) return toast('请至少选择一笔')
    const s = this.session
    this.setData({ aiBusy: true, aiError: '' })
    try {
      const book = JSON.parse(JSON.stringify(this.book))
      const existing = new Set(book.prefs.categories)
      const allowNew = book.prefs.allowNewCategory === true
      const newLabels = allowNew ? [...new Set(selected.filter(r => r.ai && !existing.has(r.ai) && (r.manual || r.keyword || r.ai) === r.ai).map(r => r.ai))] : []
      if (newLabels.length) {
        const op = await identifier()
        if (s !== this.session) return
        const icons = { ...(book.prefs.icons || {}) }
        for (const label of newLabels) if (!icons[label]) icons[label] = l.suggestMark(label)
        l.setPrefs(book, { categories: [...book.prefs.categories, ...newLabels], icons }, op)
      }
      const labels = book.prefs.categories
      for (const r of selected) {
        const id = await identifier()
        const op = await identifier()
        if (s !== this.session) return
        const ai = r.ai && labels.includes(r.ai) ? r.ai : null
        const fields = {
          id, cents: r.cents, kind: r.kind, time: r.time || null, note: r.note || '',
          manual: r.manual || null, ai
        }
        if (r.imageRound) fields.imageRound = r.imageRound
        else if (r.textRound) fields.textRound = r.textRound
        l.edit(book, fields, op)
      }
      this.persist(book)
      this.setData({
        aiOpen: false, aiMode: 'form', aiFiles: [], aiText: '', aiRows: [], aiReason: '',
        aiSelected: 0, aiError: '', aiBusy: false, status: '待同步'
      })
      await this.refresh()
    } catch (e) {
      if (s === this.session) this.setData({ aiBusy: false, aiError: e.message || '未保存，请重试' })
    }
  },
  openAiHistory() {
    if (!this.book) return
    const rounds = wx.getStorageSync('aiRounds:' + this.book.id) || []
    const entries = Object.values(this.book.rows).filter(e => !e.deleted)
    const list = rounds.map(r => {
      const entered = entries.filter(e => e[r.image ? 'imageRound' : 'textRound'] === r.id).length
      const total = (r.rows || []).length
      const kind = r.image ? '图片识别' : '文字识别'
      return {
        id: r.id, image: r.image, created: r.created, source: r.source, reason: r.reason, rows: r.rows || [],
        title: total ? kind + ' · ' + total + ' 笔候选' : kind,
        when: formatTime(r.created),
        status: entered ? '已入账 ' + entered + ' 笔' : '未入账'
      }
    })
    this.setData({ aiMode: 'history', aiHistory: list })
  },
  openAiRound(e) {
    const index = Number(e.currentTarget.dataset.index)
    const round = this.data.aiHistory[index]
    if (!round || !this.book) return
    const b = this.book
    const entries = Object.values(b.rows)
      .filter(r => !r.deleted && r[round.image ? 'imageRound' : 'textRound'] === round.id)
      .map(r => {
        const row = l.classify(r, b.prefs)
        return {
          ...row, icon: categoryIcon(b, row.category),
          amount: (r.cents / 100).toFixed(2),
          sign: r.kind === '收入' ? '+' : r.kind === '支出' ? '-' : ''
        }
      })
    const raws = (round.rows || []).map(r => ({
      note: String(r.note == null ? '' : r.note),
      time: l.validTime(r.time) || '时间未定',
      kind: r.kind || '',
      category: String(r.category == null || r.category === '' ? '未分类' : r.category),
      amount: rawAmount(r.amount),
      sign: r.kind === '收入' ? '+' : r.kind === '支出' ? '-' : ''
    }))
    this.setData({
      aiMode: 'detail',
      aiDetail: {
        image: round.image, when: round.when, source: round.source || '',
        reason: round.reason || '', entries, raws
      }
    })
  }
})
