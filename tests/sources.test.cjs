const { test } = require('node:test')
const assert = require('node:assert/strict')
const { load } = require('./load.cjs')
const S = load('core/Sources')
const M = load('core/Model')
const show = { ...M.blankShow(), id: 13, title: '晨 雾', original: 'MIST', count: 18 }
const stub = { get() { throw Error('unexpected network access') } }
const index = {
  name: '片架',
  library: [{ title: '晨雾', roads: '主线', episodes: ['1', 'EP03', '预告 4', '第 5 话', '5', '6.5']
    .map((label, i) => label + '$https://v.example.org/' + i + '.mp4').join('#') }]
}
const source = new S.Source(JSON.stringify(index))
const item = { id: 10, body: JSON.stringify(index), enabled: true, name: '片架', host: '' }
const hit = { title: '晨雾', key: '0' }
const api = {
  name: '目录', api: '10', useWebview: false, chapterMode: 'api', searchMode: 'api',
  searchApiConfig: { request: { url: 'https://v.example.org/find', query: { word: '@keyword' } },
    listPath: '$.data.items[*]', namePath: '$.name', sourcePath: '$.id' },
  chapterApiConfig: { request: { url: 'https://v.example.org/watch', query: { ref: '@source' } },
    format: 'delimited', roadNamesPath: '$.roads', roadEpisodesPath: '$.play' }
}
test('rejects credentials, private address literals, unsafe schemes and page links', () => {
  for (const url of ['http://v.example.org/a.mp4', 'https://user@v.example.org/a.mp4',
    'https://127.0.0.1/a.mp4', 'https://[::1]/a.mp4', 'https://svc.lan/a.mp4', 'https://localhost/a.mp4',
    'https://v.example.org/#a.mp4', 'https://v.example.org/x.html?name=a.mp4', 'https://v.example.org\\a.mp4',
    'https://bad host.com/x.mp4', 'file:///a.mp4', 'https://127.1/a.mp4']) {
    assert.equal(S.mediaUrl(url), false, url)
  }
  assert.equal(S.mediaUrl('https://video.example.org/s1/stream.m3u8?part=0'), true)
})
test('title matching is unique, width and case insensitive and skips private shows', () => {
  assert.deepEqual(S.exactHit(show, [hit, hit]), hit)
  assert.equal(S.exactHit(show, [hit, { title: 'Ｍｉｓｔ', key: '1' }]), undefined)
  assert.equal(S.exactHit(show, [{ title: '晨雾2', key: '0' }]), undefined)
  assert.equal(S.exactHit({ ...show, id: -1 }, [hit]), undefined)
})
test('recognizes explicit episode numbers only', () => {
  for (const label of ['EP03', 'E3', '第 ０３ 話', '第3集', 'Episode 003', '3 - 雾']) {
    assert.equal(S.explicitNumber(label), 3)
  }
  for (const label of ['3.5', 'SP 03', '3 预告', '花絮', 'S01E03', '3-4', '0', '3 PV1']) {
    assert.equal(S.explicitNumber(label), 0)
  }
})
test('local source never calls HTTP, maps 1→13, preserves holes, ignores duplicate numbers', async () => {
  assert.deepEqual(await source.search('晨 雾', stub), [hit])
  const clips = await source.clips(hit.key, stub)
  assert.equal(S.uniqueClip(clips, 5), undefined)
  assert.equal(S.uniqueClip(clips, 3).label, 'EP03')
  const out = S.mapClips(item, hit, clips, clips[0], 13, 18, false)
  assert.deepEqual(out.map(b => b.number), [13, 15])
  assert.equal((await S.resolveLink(out[1], [item], stub)).url, 'https://v.example.org/1.mp4')
  assert.equal(S.mapClips(item, hit, clips, clips[2], 2, 18, false).length, 1)
  await assert.rejects(S.resolveLink(out[0], [{ ...item, enabled: false }], stub), /停用/)
})
test('cannot silently bind a renamed episode, missing line or duplicate label', async () => {
  const clips = await source.clips('0', stub)
  const saved = S.mapClips(item, hit, clips, clips[0], 1, 10, true)[0]
  for (const broken of [[], [{ ...clips[0], road: '另一路' }], [{ ...clips[0], label: '01' }], [clips[0], clips[0]]]) {
    assert.throws(() => S.locate(saved, broken), /变化/)
  }
})
test('API 10 GET and delimited results handle query encoding, offset and signed URL refresh', async () => {
  const rule = new S.Source(JSON.stringify(api))
  const calls = []
  const reader = { get(url) {
    calls.push(url)
    return JSON.stringify(url.includes('find') ? { data: { items: [{ name: '晨雾', id: 'a=&b' }] } } :
      { roads: '源A$$$源B', play: '1$/a.mp4#2$/b.m3u8?q=' + calls.length + '$$$2$/c.mp4' })
  } }
  const hits = await rule.search('晨 A&', reader)
  assert.ok(calls[0].endsWith('?word=%E6%99%A8%20A%26'))
  const clips = await rule.clips(hits[0].key, reader)
  assert.ok(calls[1].endsWith('?ref=a%3D%26b'))
  assert.equal(S.uniqueClip(clips, 2), undefined)
  const saved = S.mapClips(item, hits[0], clips, clips[1], 2, 10, false)
  assert.deepEqual(saved.map(b => b.number), [1, 2])
  assert.ok(!JSON.stringify(saved).includes('m3u8'))
  const media = await S.resolveLink(saved[1], [{ ...item, body: JSON.stringify(api) }], reader)
  assert.equal(media.url, 'https://v.example.org/b.m3u8?q=3')
})
test('API 10 nested lists and relative paths', async () => {
  const spec = structuredClone(api)
  spec.chapterApiConfig.format = 'nested'
  const rule = new S.Source(JSON.stringify(spec))
  const episodes = [{ name: 'EP01', url: '/1.mp4' }, { name: '2', url: 'https://example.org/2.m3u8' }]
  const clips = await rule.clips('a', { get: () => JSON.stringify({ data: { roads: [{ name: 'A', episodes }] } }) })
  assert.deepEqual(clips.map(c => c.number), [1, 2])
  assert.equal(clips[0].url, 'https://v.example.org/1.mp4')
})
test('malformed, executable, cross-site and unsupported rules rejected before use', () => {
  for (const change of [r => r.useWebview = true, r => r.chapterApiConfig.request.url = 'https://evil.example.org/a',
    r => r.searchApiConfig.listPath = '$..foo', r => r.searchApiConfig.sourcePath = '$.__proto__',
    r => r.searchApiConfig.request.headers = { Cookie: 'x' }, r => r.searchApiConfig.request.method = 'POST',
    r => r.searchApiConfig.request.query = { t: 'a' }, r => r.deprecated = true]) {
    const config = structuredClone(api)
    change(config)
    assert.throws(() => new S.Source(JSON.stringify(config)))
  }
  assert.throws(() => new S.Source('{'))
  assert.throws(() => new S.Source('{}'))
})
test('configuration failures, invalid links and no matches remain distinguishable', async () => {
  const rule = new S.Source(JSON.stringify(api))
  await assert.rejects(rule.search('a', { get: () => 'page' }), /JSON/)
  await assert.rejects(rule.clips('a', { get: () => '{"play":"1$http://localhost/x.mp4"}' }), /没有可播放/)
  assert.deepEqual(await rule.search('a', { get: () => '{"data":{"items":[]}}' }), [])
  await assert.rejects(rule.search('a', { get: () => Promise.reject(Error('断网')) }), /断网/)
})
