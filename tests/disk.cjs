// Desktop file adapter. The subprocess path runs the same Store, matcher and progress code as the app.
const fs = require('node:fs')
const assert = require('node:assert/strict')
const { mocks, load } = require('./load.cjs')
const io = {
  OpenMode: { CREATE: 1, TRUNC: 2, WRITE_ONLY: 4 },
  accessSync: fs.existsSync,
  renameSync: fs.renameSync,
  readTextSync: name => fs.readFileSync(name, 'utf8'),
  openSync: name => ({ fd: fs.openSync(name, 'w') }),
  closeSync: file => fs.closeSync(file.fd),
  fsyncSync: fs.fsyncSync,
  writeSync: (fd, buf) => fs.writeSync(fd, Buffer.from(buf))
}
mocks.set('@kit.CoreFileKit', { fileIo: io })
mocks.set('@kit.ArkTS', { util: { TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text) } } } })
mocks.set('@kit.MediaKit', {})
mocks.set('@kit.AudioKit', {})
const { Store } = load('platform/Store')
const M = load('core/Model')
module.exports = { io, Store, M }

async function run(dir, mode) {
  const { match } = load('core/Match')
  const { resolveLink } = load('core/Sources')
  const store = new Store()
  const db = store.load(dir,dir)
  const local = { get() { throw Error('unexpected network call') } }
  if (mode === 'start') {
    const show = { ...M.blankShow(), id: 543, title: '湖畔', count: 2 }
    assert.equal(db.entries.length,0)
    const body = JSON.stringify({ name: '本地', library: [{ title: show.title,
      episodes: '01$https://v.example.org/a.mp4#02$https://v.example.org/b.mp4' }] })
    db.rules.push({ id: 8, enabled:true, name:'本地', host:'', body })
    M.toggleFavorite(db,show,[])
    const e = M.entryFor(db,show.id)
    const resolved = await match(show,2,2,db.rules,local,() => true)
    M.bind(e,resolved.bindings,2)
    M.record(e,2,80000,120000,false,100)
  } else if (mode === 'resume') {
    const e = M.historyOf(db,true)[0]
    const episode = M.suggested(e,2)
    assert.equal(episode,2)
    const link = await resolveLink(M.bindingAt(e,episode),db.rules,local)
    assert.equal(link.url,'https://v.example.org/b.mp4')
    assert.equal(M.timeText(M.resumeMs(M.progress(e,episode),120000)),'01:20')
    M.record(e,1,2750,120000,false,200)
  } else throw Error('Unknown disk test step')
  assert.equal(store.save(db),true)
}
if (require.main === module) run(process.argv[2],process.argv[3]).catch(e => { console.error(e); process.exitCode = 1 })
