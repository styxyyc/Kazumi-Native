const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const { spawnSync } = require('node:child_process')
const { io, Store, M } = require('./disk.cjs')
const tmp = t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kazumi-test-'))
  t.after(() => {
    for (const name of fs.readdirSync(dir)) fs.unlinkSync(path.join(dir, name))
    fs.rmdirSync(dir)
  })
  return dir
}
const title = { ...M.blankShow(), id: 88, title: '测试片 • しずく', count: 2 }
test('a second process restores the saved episode, then updates episode 1 without losing episode 2', t => {
  const dir = tmp(t)
  for (const mode of ['start', 'resume']) {
    const result = spawnSync(process.execPath, [require.resolve('./disk.cjs'), dir, mode], { encoding: 'utf8' })
    assert.equal(result.status,0,result.stderr)
  }
  const db = new Store().load(dir,dir)
  const e = M.entryFor(db,543)
  assert.equal(e.favorite,true)
  assert.equal(M.suggested(e,2),1)
  assert.equal(M.progress(e,1).position,2750)
  assert.equal(M.progress(e,2).position,80000)
  assert.equal(M.bindingAt(e,2).kind,'rule')
})
test('UTF-8 library files persist favorites, bindings, settings and exact per-episode times across stores', t => {
  const dir = tmp(t), store = new Store(), db = store.load(dir,dir)
  M.toggleFavorite(db, title, [])
  M.toggleFollow(db, title, [])
  db.auto = false
  db.recent.push('片名')
  const entry = M.entryFor(db, title.id)
  M.bind(entry, [M.direct(2,'file','file://docs/2.mp4','第 2 集')], 2)
  M.record(entry,2,80000,120000,false)
  assert.equal(store.save(db),true)
  M.record(entry,1,10300,120000,false)
  assert.equal(store.save(db),true)
  const fresh = new Store().load(dir,dir)
  assert.deepEqual(fresh, db)
  assert.equal(M.toggleFavorite(fresh,title,[]), false)
  assert.ok(M.entryFor(fresh,title.id).following)
  assert.equal(M.progress(M.entryFor(fresh,title.id),2).position,80000)
})
test('interrupted rotation restores the last complete snapshot; bad snapshots are not silently overwritten', t => {
  const dir = tmp(t), store = new Store(), db = store.load(dir,dir)
  M.toggleFavorite(db,title,[])
  assert.equal(store.save(db),true)
  M.toggleFollow(db,title,[])
  assert.equal(store.save(db),true)
  fs.writeFileSync(path.join(dir,'library.json'),'{')
  const next = new Store(), recovered = next.load(dir,dir)
  assert.ok(next.warning.includes('恢复'))
  assert.equal(recovered.entries[0].favorite,true)
  assert.equal(recovered.entries[0].following,false)
  assert.equal(next.save(recovered),true)
  for(const name of ['library.json','library.json.prev']) fs.writeFileSync(path.join(dir,name),'broken')
  const guarded = new Store(), empty = guarded.load(dir,dir)
  assert.equal(guarded.save(empty),false)
  assert.equal(fs.readFileSync(path.join(dir,'library.json'),'utf8'),'broken')
})
test('a short write cannot destroy the last good copy', t => {
  const dir=tmp(t), store=new Store(), db=store.load(dir,dir)
  M.toggleFavorite(db,title,[])
  store.save(db)
  M.toggleFavorite(db,title,[])
  const ok=io.writeSync
  io.writeSync=()=>0
  try { assert.equal(store.save(db),false) } finally { io.writeSync=ok }
  assert.equal(new Store().load(dir,dir).entries[0].favorite,true)
})
test('a corrupt feed cache has no effect on the library', t => {
  const dir = tmp(t), store = new Store(), db = store.load(dir,dir)
  store.cacheFeed({ days: [], ranked: [title], trending: [], saved: 1 })
  assert.equal(store.cachedFeed().ranked[0].id,88)
  fs.writeFileSync(path.join(dir,'discovery.json'),'!')
  assert.equal(store.cachedFeed(),undefined)
  assert.equal(store.save(db),true)
})
