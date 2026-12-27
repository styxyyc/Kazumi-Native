// Optional host probe. The caller supplies an authorized URL, never a built-in media address.
const assert = require('node:assert/strict')
const { load } = require('./load.cjs')
const { Source, exactHit, mapClips, uniqueClip, resolveLink } = load('core/Sources')
const { blankShow } = load('core/Model')
const url = process.argv[2]
const title = process.argv[3]
async function run() {
  if (!url || !title) throw Error('Provide HTTPS MP4 and title')
  const reader = { get() { throw Error('Index search should be local') } }
  const body = JSON.stringify({ name: '授权索引', library: [{ title, roads: '原片', episodes: '1$' + url }] })
  const rule = { id: 1, host: '', name: '授权索引', enabled: true, body }
  const source = new Source(body)
  const hit = exactHit({ ...blankShow(), id: 1, title }, await source.search(title, reader))
  assert.ok(hit)
  const clips = await source.clips(hit.key, reader)
  const binding = mapClips(rule, hit, clips, uniqueClip(clips, 1), 1, 1, false)[0]
  const output = await resolveLink(binding, [rule], reader)
  assert.equal(output.url, url)
  process.stdout.write(output.url)
}
run().catch(err => { console.error(err.message); process.exitCode = 1 })
