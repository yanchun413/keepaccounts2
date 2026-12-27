const cacheName='xiaolan-pwa-109'
const files=['./','index.html','style.css','app.js','180.png','192.png','512.png','manifest.webmanifest','/assets/ledger.js?v=108']
const urls=files.map(file=>new URL(file,self.location).href)
self.addEventListener('install',e=>e.waitUntil(caches.open(cacheName).then(c=>c.addAll(files))))
self.addEventListener('activate',e=>e.waitUntil((async()=>{
  for(const key of await caches.keys()) if(key.startsWith('xiaolan-pwa-')&&key!==cacheName) await caches.delete(key)
  await self.clients.claim()
})()))
self.addEventListener('fetch',e=>{
  if(e.request.method==='GET'&&urls.includes(e.request.url))
    e.respondWith(caches.open(cacheName).then(async c=>(await c.match(e.request))||fetch(e.request)))
})