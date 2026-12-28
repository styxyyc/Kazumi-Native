const { test, afterEach } = require('node:test')
const assert = require('node:assert/strict')
const { EventEmitter } = require('node:events')
const { load, mocks } = require('./load.cjs')

globalThis.canIUse = () => true
let players = []
class NativeStub extends EventEmitter {
  state = 'idle'
  duration = 125000
  calls = []
  deferredPrepare = false
  releaseCount = 0
  set url(url) { this.calls.push(['url', url]); this.update('initialized') }
  set fdSrc(file) { this.calls.push(['fd',file.fd]); this.update('initialized') }
  update(state) { this.state = state; this.emit('stateChange', state) }
  async setMediaSource(s) { this.calls.push(['referer', s.headers.Referer]); this.url = s.url }
  async prepare() {
    this.calls.push(['prepare', this.surfaceId])
    if (!this.deferredPrepare) this.update('prepared')
  }
  seek(ms, mode) { this.calls.push(['seek', ms, mode]) }
  setPlaybackRate(value) { this.calls.push(['rate',value]); this.emit('playbackRateDone',value) }
  async play() { this.calls.push(['play']); this.update('playing') }
  async pause() { this.calls.push(['pause']); this.update('paused') }
  async release() { this.releaseCount++; this.state = 'released' }
}
const media = {
  SeekMode: { SEEK_CLOSEST: 2 },
  createAVPlayer: async () => makePlayer(),
  createMediaSourceWithUrl: (url, headers) => ({ url, headers })
}
function makePlayer() {
  const native = new NativeStub()
  players.push(native)
  return native
}
let fileCloses = 0
mocks.set('@kit.MediaKit', { media })
mocks.set('@kit.AudioKit', { audio: { InterruptHint: { INTERRUPT_HINT_PAUSE: 2, INTERRUPT_HINT_STOP: 3, INTERRUPT_HINT_DUCK: 4 } } })
mocks.set('@kit.CoreFileKit', {
  fileShare: { OperationMode: { READ_MODE: 1 }, activatePermission: async () => {} },
  fileIo: { OpenMode: { READ_ONLY: 0 }, openSync: () => ({ fd: 42 }),
    statSync: () => ({ size: 1536 }), closeSync() { fileCloses++ } }
})
const { Playback } = load('platform/Playback')
const app = load('core/Model')
const active = new Set()
afterEach(() => {
  active.forEach(p => p.close())
  active.clear()
  players = []
  fileCloses = 0
  media.createAVPlayer = async () => makePlayer()
  globalThis.canIUse = () => true
})
const url = { url: 'https://v.example.org/a.mp4', local: false, referer: '' }
const setup = () => {
  const p = new Playback()
  active.add(p)
  const saves = [], frames = []
  p.onSave = (...args) => saves.push(args)
  p.onFrame = f => frames.push(f)
  return { p, saves, frames }
}
test('unsupported media capabilities expose a recoverable error before creating a player', async () => {
  const { p, frames } = setup()
  globalThis.canIUse = () => false
  await p.open(url,'test',1,0)
  assert.equal(players.length,0)
  assert.equal(frames.at(-1).state,'error')
  globalThis.canIUse = () => true
  await p.open(url,'test',1,0)
  assert.equal(players[0].state,'playing')
})
test('attach after initialization, seek before first play, preserve prior progress until first frame', async () => {
  const { p, saves, frames } = setup()
  await p.open(url, 'display', 2, 80000)
  const native = players[0]
  assert.deepEqual(native.calls, [['url', url.url], ['prepare','display'], ['seek',80000,2]])
  native.emit('timeUpdate', 1)
  native.emit('seekDone', 80000)
  assert.equal(native.state, 'playing')
  assert.equal(saves.length, 0)
  native.emit('startRenderFrame')
  native.emit('timeUpdate', 80500)
  p.toggle()
  assert.equal(frames.at(-1).state, 'paused')
  assert.deepEqual(saves.at(-1), [2,80500,125000,false])
  p.toggle()
  assert.equal(native.state, 'playing')
  p.close()
  p.close()
  assert.equal(native.releaseCount, 1)
})
test('pausing during a seek does not replace saved history with an old time update', async () => {
  const { p, saves } = setup()
  await p.open(url, 'display', 2, 0)
  const native = players[0]
  native.emit('startRenderFrame')
  native.emit('timeUpdate', 30000)
  p.seek(80000)
  native.emit('timeUpdate', 30100)
  p.pause()
  assert.equal(saves.at(-1)[1], 30000)
  native.emit('seekDone', 80000)
  p.close()
  assert.equal(saves.at(-1)[1], 80000)
})
test('late callbacks and old errors cannot overwrite the next episode', async () => {
  const { p, saves, frames } = setup()
  await p.open(url, 'display', 2, 0)
  const first = players[0]
  first.emit('startRenderFrame')
  first.emit('timeUpdate', 80100)
  await Promise.all([p.open(url, 'surface', 3, 0), p.open(url, 'surface', 1, 0)])
  first.emit('error', { code: 10 })
  first.emit('timeUpdate', 400)
  first.update('completed')
  assert.equal(first.releaseCount, 1)
  assert.equal(frames.at(-1).state, 'playing')
  const selected = players.at(-1)
  selected.emit('startRenderFrame')
  selected.emit('timeUpdate', 1400)
  p.close()
  assert.deepEqual([...new Set(saves.map(s => s[0]))], [2,1])
  assert.equal(saves.find(s => s[0] === 2)[1], 80100)
  assert.deepEqual(saves.at(-1).slice(0,2), [1,1400])
})
test('an outstanding player creation is released if its page was destroyed', async () => {
  const { p, saves } = setup()
  let finish
  media.createAVPlayer = () => new Promise(resolve => { finish = resolve })
  const opening = p.open(url, 'display', 2, 80000)
  await new Promise(resolve => setImmediate(resolve))
  p.close()
  const native = makePlayer()
  finish(native)
  await opening
  assert.equal(native.releaseCount, 1)
  assert.equal(native.calls.length, 0)
  assert.equal(saves.length, 0)
})
test('audio focus loss and background pause are explicit, foreground cannot force playback', async () => {
  const { p, saves } = setup()
  await p.open(url, 'display', 1, 0)
  const n = players[0]
  n.emit('startRenderFrame')
  n.emit('timeUpdate', 1200)
  n.emit('audioInterrupt', { hintType: 2 })
  assert.equal(n.state, 'paused')
  n.emit('audioInterrupt', { hintType: 1 })
  assert.equal(n.state, 'paused')
  p.toggle()
  p.background(true)
  assert.equal(n.state, 'paused')
  p.toggle()
  assert.equal(n.state, 'paused')
  p.background(false)
  assert.equal(n.state, 'paused')
  assert.equal(saves.at(-1)[1], 1200)
})
test('backgrounding while preparing or restoring never starts sound', async () => {
  const { p } = setup()
  media.createAVPlayer = async () => {
    const n = makePlayer()
    n.deferredPrepare = true
    return n
  }
  await p.open(url, 'display', 2, 80000)
  p.background(true)
  const n = players[0]
  n.update('prepared')
  n.emit('seekDone', 80000)
  p.background(false)
  assert.equal(n.state, 'prepared')
  p.toggle()
  assert.equal(n.state, 'playing')
})
test('expired and failed URLs cannot mark an episode as watched, retry attaches a fresh player', async () => {
  const { p, saves, frames } = setup()
  await p.open(url, 'display', 2, 80000)
  players[0].emit('error', { code: 5400103 })
  assert.equal(saves.length, 0)
  assert.equal(frames.at(-1).state, 'error')
  assert.ok(!frames.at(-1).message.includes(url.url))
  await p.open({ ...url, referer: 'https://v.example.org/' }, 'display', 2, 0)
  assert.deepEqual(players[1].calls[0], ['referer', 'https://v.example.org/'])
  assert.equal(players[1].state, 'playing')
})
test('local fd lives until AVPlayer release, completion stores a distinct end marker', async () => {
  const { p, saves } = setup()
  await p.open({ local: true, url: 'file://docs/a.mp4', referer: '' }, 'surface', 1, 0)
  const n = players[0]
  assert.deepEqual(n.calls.slice(0,2), [['fd',42],['prepare','surface']])
  assert.equal(fileCloses, 0)
  n.emit('startRenderFrame')
  n.update('completed')
  assert.deepEqual(saves.at(-1), [1,125000,125000,true])
  p.close()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(fileCloses, 1)
})
test('rotation recreates a paused surface at the actual playback position without restarting audio', async () => {
  const { p, saves, frames } = setup()
  await p.open(url, 'portrait', 2, 0)
  const first = players[0]
  first.emit('startRenderFrame')
  p.seek(80000)
  first.currentTime = 79990
  first.emit('seekDone', 80000)
  p.pause()
  p.detachSurface()
  await p.open(url, 'landscape', 2, 0)
  const next = players[1]
  assert.equal(first.releaseCount, 1)
  assert.deepEqual(next.calls.at(-1), ['seek',79990,2])
  next.emit('seekDone',79990)
  assert.equal(frames.at(-1).state,'paused')
  assert.equal(next.state,'prepared')
  assert.equal(saves.at(-1)[1],79990)
  p.toggle()
  assert.equal(next.state,'playing')
})
test('native rate acknowledgements only affect the active player and unsupported streams stay playable', async () => {
  const { p } = setup()
  const seen = []
  p.onRate = value => seen.push(value)
  assert.equal(p.setRate(1.25),false)
  await p.open(url,'primary',2,0,1.5)
  assert.deepEqual(seen,[1.5])
  assert.equal(p.setRate(2),true)
  assert.equal(p.setRate(1.5),true)
  assert.equal(p.setRate(0),false)
  assert.equal(p.setRate(Infinity),false)
  await p.open(url,'primary',1,0,1.5)
  players[0].emit('playbackRateDone',0.75)
  assert.deepEqual(seen,[1.5,2,1.5,1.5])
  players[1].setPlaybackRate = () => { throw Error('live') }
  assert.equal(p.setRate(1.25),false)
  assert.equal(players[1].state,'playing')
})
test('rotation keeps a pending seek but backgrounding during reattachment cancels autoplay', async () => {
  const { p } = setup()
  await p.open(url,'first',1,0)
  players[0].emit('startRenderFrame')
  p.seek(70000)
  p.detachSurface()
  await p.open(url,'second',1,0)
  assert.deepEqual(players[1].calls.at(-1), ['seek',70000,2])
  players[1].emit('seekDone',70000)
  assert.equal(players[1].state,'playing')
  players[1].emit('startRenderFrame')
  players[1].emit('timeUpdate',81000)
  p.detachSurface()
  p.background(true)
  p.background(false)
  await p.open(url,'third',1,0)
  assert.deepEqual(players[2].calls.at(-1),['seek',81000,2])
  players[2].emit('seekDone',81000)
  assert.equal(players[2].state,'prepared')
  p.detachSurface()
  p.close()
  await p.open(url,'other-title',1,1000)
  assert.deepEqual(players[3].calls.at(-1),['seek',1000,2])
})
test('record episode 2, terminate, restore 01:20, switch to episode 1 with independent progress', async () => {
  const db = app.emptyLibrary()
  const show = { ...app.blankShow(), id: 8, title: '湖畔', count: 2 }
  app.toggleFavorite(db, show, [])
  const e = app.entryFor(db, 8)
  const first = setup().p
  first.onSave = (...args) => app.record(e, ...args)
  await first.open(url, 'display', 2, 0)
  players[0].emit('startRenderFrame')
  first.seek(80000)
  players[0].emit('seekDone', 80000)
  first.pause()
  first.close()
  const restored = JSON.parse(JSON.stringify(db))
  const old = app.historyOf(restored, true)[0]
  const next = setup().p
  next.onSave = (...args) => app.record(old, ...args)
  const n = app.suggested(old, 2)
  await next.open(url, 'newSurface', n, app.resumeMs(app.progress(old, n), 125000))
  assert.deepEqual(players[1].calls.at(-1), ['seek',80000,2])
  players[1].emit('seekDone', 80000)
  players[1].emit('startRenderFrame')
  await next.open(url, 'newSurface', 1, 0)
  players[2].emit('startRenderFrame')
  players[2].emit('timeUpdate', 4500)
  next.close()
  assert.equal(app.progress(old, 2).position, 80000)
  assert.equal(app.progress(old, 1).position, 4500)
  assert.equal(old.favorite, true)
})

test('only foreground startup failure requests recovery once, never after a frame',async()=>{
  const {p}=setup()
  const failures=[]
  p.onStartupFailure=n=>failures.push(n)
  await p.open(url,'screen',2,0)
  players[0].emit('error',{code:10})
  players[0].emit('error',{code:10})
  assert.deepEqual(failures,[2])
  await p.open(url,'screen',3,0)
  players[1].emit('startRenderFrame')
  players[1].emit('error',{code:10})
  await p.open(url,'screen',4,0)
  p.background(true)
  players[2].emit('error',{code:10})
  assert.deepEqual(failures,[2])
})

test('stall waits five seconds, keeps exact position and cancels on renewed movement',async t=>{
  t.mock.timers.enable({apis:['setTimeout']})
  const {p}=setup(), calls=[]
  p.onStall=(n,ms,valid)=>calls.push({n,ms,valid})
  await p.open(url,'screen',3,0)
  const native=players[0]
  native.emit('startRenderFrame')
  native.emit('timeUpdate',81347)
  t.mock.timers.tick(4999)
  native.emit('timeUpdate',81347)
  assert.equal(calls.length,0)
  t.mock.timers.tick(1)
  assert.deepEqual([calls[0].n,calls[0].ms,calls[0].valid()],[3,81347,true])
  native.emit('timeUpdate',82000)
  assert.equal(calls[0].valid(),false)
  p.scrub(true)
  t.mock.timers.tick(5500)
  assert.equal(calls.length,1)
  p.scrub(false)
  t.mock.timers.tick(5000)
  assert.equal(calls.length,2)
  p.seek(90000)
  assert.equal(calls[1].valid(),false)
})
test('pending recovery is invalidated by background, pause, end and close',async t=>{
  t.mock.timers.enable({apis:['setTimeout']})
  for(const action of ['pause','background','end','close']){
    const {p}=setup()
    let live
    p.onStall=(n,ms,valid)=>live=valid
    await p.open(url,'screen',2,0)
    const native=players.at(-1)
    native.emit('startRenderFrame')
    native.emit('timeUpdate',13000)
    t.mock.timers.tick(5100)
    assert.ok(live())
    if(action==='end') native.update('completed')
    else if(action==='background') p.background(true)
    else p[action]()
    assert.equal(live(),false)
    p.close()
  }
})
