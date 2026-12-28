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

test('MacCMS endpoint builds a direct-only JSON rule and quotes the keyword',async()=>{
  const endpoint='https://feed.example.org/api.php/provide/vod/'
  const provider=new S.Source(S.ruleBody(endpoint))
  const http={async get(url){
    if(url===endpoint+'?ac=list&wd=A%26B') return JSON.stringify({list:[{vod_id:7,vod_name:'A&B'}]})
    assert.equal(url,endpoint+'?ac=detail&ids=7')
    return JSON.stringify({list:[{vod_play_from:'HD',vod_play_url:'1$https://v.example.org/1.mp4#2$https://v.example.org/2.m3u8'}]})
  }}
  assert.equal((await provider.search('A&B',http))[0].key,'7')
  assert.deepEqual((await provider.clips('7',http)).map(c=>c.number),[1,2])
  for(const bad of [endpoint+'?token=x',endpoint.replace('https','http'),endpoint.replace('feed.example.org','localhost')]){
    assert.throws(()=>S.ruleBody(bad))
  }
})
test('API 9 and 10 page-assisted feeds use only direct URLs and never request episode pages',async()=>{
  for(const version of ['9','10']){
    const cfg=structuredClone(api)
    cfg.api=version
    cfg.useWebview=true
    cfg.chapterApiConfig.episodePage={url:'https://web.example.org/player/@source'}
    cfg.chapterApiConfig.request.query.limit=30
    const provider=new S.Source(JSON.stringify(cfg))
    const response=play=>({get:async url=>{
      assert.equal(url,'https://v.example.org/watch?ref=4&limit=30')
      return JSON.stringify({roads:'main',play})
    }})
    const list=await provider.clips('4',response('1$https://v.example.org/1.mp4#2$https://v.example.org/player.html'))
    assert.equal(list.length,1)
    await assert.rejects(provider.clips('4',response('1$opaque')),/直链/)
  }
})
test('recovery preserves episode offsets and ignores duplicate mirrors or cancelled requests',async()=>{
  const {backup}=load('core/Match')
  const rules=[{...item,body:JSON.stringify({name:'test',library:[{title:show.title,roads:'A$$$B',episodes:'13$https://v.example.org/a.mp4$$$13$https://v.example.org/b.mp4'}]})}]
  const old={kind:'rule',number:1,value:'0',ruleId:10,road:'A',sourceNumber:13,label:'13'}
  const args=[show,old,12,rules,stub]
  const found=await backup(...args,()=>true,[],'https://v.example.org/a.mp4')
  assert.equal(found.bindings[0].number,1)
  assert.equal(found.bindings[0].road,'B')
  assert.equal(await backup(...args,()=>false,[],'a'),undefined)
  assert.equal(await backup(...args,()=>true,[],'https://v.example.org/b.mp4'),undefined)
})

test('backup skips a failed provider, preserves selected episode and stops after cancellation',async()=>{
  const {backup}=load('core/Match')
  const old={kind:'rule',number:1,value:'0',ruleId:10,road:'主线',sourceNumber:1,label:'1'}
  const custom=(id,file)=>({...item,id,body:JSON.stringify({name:'backup',library:[
    {title:show.title,roads:'HD',episodes:'1$https://v.example.org/'+file+'.mp4'}]})})
  const providers=[item,custom(11,'old'),custom(12,'bad'),custom(13,'good')]
  const found=await backup(show,old,12,providers,stub,()=>true,[12],'https://v.example.org/old.mp4')
  assert.equal(found.bindings[0].ruleId,13)
  assert.equal(found.bindings[0].number,1)
  assert.equal(found.link.url,'https://v.example.org/good.mp4')
  let valid=true
  const network={async get(){valid=false;return JSON.stringify({data:{items:[{name:show.title,id:3}]}})}}
  const rules=[item,{...item,id:11,body:JSON.stringify(api)},custom(13,'good')]
  assert.equal(await backup(show,old,12,rules,network,()=>valid,[],'old'),undefined)
  assert.equal(await backup(show,{...old,kind:'file'},12,providers,stub,()=>true,[],'old'),undefined)
})
