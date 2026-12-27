// Capture a Stage page using Huawei SDK Previewer on a loopback-only frame channel.
// The emulator, physical display and audio settings are never touched.
import { spawn } from 'node:child_process'
import { createServer } from 'node:net'
import { join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { readFileSync, writeFileSync, mkdirSync, copyFileSync, appendFileSync, existsSync } from 'node:fs'

const [baseDir, name, width, height, density, device, mode = 'light', sequence = ''] = process.argv.slice(2)
if (!/^[a-z0-9_-]+$/i.test(name) || !['phone', 'tablet'].includes(device)) throw Error('Bad preview profile')
const base = resolve(baseDir, 'entry/build/default/intermediates')
const sdk = resolve(process.env.DEVECO_SDK_HOME, 'default/openharmony/previewer/common/bin')
const out = resolve('.local/frames')
const assets = join(out, name, 'ets')
mkdirSync(assets, { recursive: true })
const code = join(base, 'loader_out/default/ets')
for (const file of ['modules.abc', 'sourceMaps.map']) {
  if (existsSync(join(code, file))) copyFileSync(join(code, file), join(assets, file))
}
if (!existsSync(join(code, 'modules.abc'))) throw Error('Build the HAP before capturing a frame')
const pipes = [], clients = []
let command
const pipeName = 'Kazumi' + process.pid
const log = join(out, name + '.log')
const port = await new Promise(done => {
  const server = createServer()
  server.listen(0, '127.0.0.1', () => {
    const n = server.address().port
    server.close(() => done(n))
  })
})
for (const suffix of ['_commandPipe', '_imagePipe', 'Trace']) {
  const server = createServer(socket => {
    clients.push(socket)
    if (suffix === '_commandPipe') command = socket
    socket.on('error', () => {})
    socket.on('data', chunk => {
      if (suffix === '_commandPipe') appendFileSync(join(out, name + '.events'), chunk)
    })
  })
  await new Promise(done => server.listen('\\\\.\\pipe\\' + pipeName + suffix, done))
  pipes.push(server)
}
const forward = path => path.replaceAll('\\', '/')
const flags = ['-j', forward(assets), '-n', 'Kazumi', '-or', width, height, '-cr', width, height,
  '-device', device, '-shape', 'rect', '-url', 'pages/Index', '-refresh', 'full', '-pm', 'Stage', '-av', 'ACE_2_0',
  '-arp', forward(join(base, 'res/default')), '-pages', 'main_pages', '-lws', String(port), '-sd', density,
  '-cm', mode, '-sm', 'dynamic', '-l', 'zh_CN', '-o', +width > +height ? 'landscape' : 'portrait',
  '-s', pipeName, '-ts', pipeName + 'Trace', '-projectID', String(process.pid), '-card', 'false', '-cpm', 'false']
const loader = join(base, 'loader/default/loader.json')
if (existsSync(loader)) flags.push('-ljPath', forward(loader))
writeFileSync(log, '')
writeFileSync(join(out, name + '.events'), '')
const child = spawn(join(sdk, 'Previewer.exe'), flags, { cwd: sdk, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] })
let last, ws, ended = false, frames = 0
child.on('exit', () => { ended = true })
child.on('error', err => { ended = true; appendFileSync(log, err.message) })
for (const stream of [child.stdout, child.stderr]) stream.on('data', chunk => appendFileSync(log, chunk))
const connect = () => {
  if (ended) return
  ws = new WebSocket('ws://127.0.0.1:' + port + '/', 'ws')
  ws.binaryType = 'arraybuffer'
  ws.onerror = () => {}
  ws.onclose = () => { if (!ended) setTimeout(connect, 180) }
  ws.onmessage = e => {
    const data = Buffer.from(e.data)
    const begin = data.indexOf(Buffer.from([0xff, 0xd8, 0xff]))
    const end = data.lastIndexOf(Buffer.from([0xff, 0xd9]))
    if (begin >= 0 && end > begin) { frames++; last = data.subarray(begin, end + 2) }
  }
}
try {
  await delay(250)
  connect()
  const started = Date.now()
  while (!frames && !ended && Date.now() - started < 13500) await delay(100)
  if (!frames) throw Error('No Previewer frame. See ' + log)
  await delay(1750)
  writeFileSync(join(out, name + '.jpg'), last)
  if (sequence && !command) throw Error('No command channel')
  let i = 0
  for (const entry of sequence.split('/').filter(Boolean)) {
    const [x, y, x1 = x, y1 = y, wait = 820, hold = 70] = entry.split(',').map(Number)
    const send = (commandName, args) => command.write(JSON.stringify({ version: '1.0.1', type: 'action',
      command: commandName, args }) + '\0')
    send('MousePress', { x, y })
    if (x === x1 && y === y1) {
      await delay(hold)
      if (hold >= 550) writeFileSync(join(out, name + '-' + (i + 1) + '-held.jpg'), last)
    }
    else {
      for (let j = 1; j <= 10; j++) {
        await delay(30)
        send('MouseMove', { x: Math.round(x + (x1 - x) * j / 10), y: Math.round(y + (y1 - y) * j / 10) })
      }
    }
    send('MouseRelease', { x: x1, y: y1 })
    await delay(wait)
    writeFileSync(join(out, name + '-' + (++i) + '.jpg'), last)
  }
  console.log(name, frames + ' frames', i + ' gestures')
  if (/Error message:|Unhandled promise rejection|Uncaught (Type|Reference|Range)?Error/.test(readFileSync(log, 'utf8'))) {
    throw Error('Runtime error. See ' + log)
  }
} finally {
  ended = true
  ws?.close()
  child.kill()
  clients.forEach(client => client.destroy())
  pipes.forEach(pipe => pipe.close())
}
