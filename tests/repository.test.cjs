const { test } = require('node:test')
const assert = require('node:assert/strict')
const { load } = require('./load.cjs')
const { inspectRepository } = load('core/Repository')
const { Source } = load('core/Sources')
const origin = 'https://media.example.org'
const request = query => ({ url:origin+'/api', method:'GET', query,
  headers:{ Accept:'application/json', Referer:origin+'/' } })
const spec = { name:'test', api:'10', useWebview:false, searchMode:'api', chapterMode:'api',
  searchApiConfig:{ request:request({ac:'list',wd:'"@keyword"'}), listPath:'$.list[*]',
    namePath:'$.title', sourcePath:'$.key' },
  chapterApiConfig:{ request:request({ac:'detail',ids:'@source'}), format:'delimited',
    roadNamesPath:'$.list[0].roads', roadEpisodesPath:'$.list[0].videos' } }
test('quoted keyword and per-request JSON headers remain isolated from media requests', async () => {
  const parsed = new Source(JSON.stringify(spec))
  const log = []
  const http = { get(url,ref) {
    log.push([url,ref])
    return JSON.stringify({ list:[{ title:'晨雾', key:33, roads:'A', videos:'第1集$https://cdn.example.org/a.m3u8' }] })
  } }
  const items = await parsed.search('湛蓝 & 晨雾',http)
  assert.equal(items[0].key,'33')
  assert.equal((await parsed.clips(items[0].key,http))[0].number,1)
  assert.deepEqual(log,[[origin+'/api?ac=list&wd='+encodeURIComponent('"湛蓝 & 晨雾"'),origin+'/'],
    [origin+'/api?ac=detail&ids=33',origin+'/']])
  assert.equal(parsed.referer(),'')
  for(const headers of [{Referer:'https://other.example.org/'},{Accept:'text/html'},
    {Referer:origin+'/?token=a'}, {Authorization:'x'}, {Cookie:'a'}]) {
    const bad = structuredClone(spec)
    bad.searchApiConfig.request.headers = headers
    assert.throws(() => new Source(JSON.stringify(bad)))
  }
})
test('repository only inspects named public JSON files and distinguishes incompatible rules from network errors', async () => {
  const list = ['test','../escape','test','web','missing','old','different'].map(name => ({name,version:'1.2'}))
  list.find(x => x.name === 'old').deprecated = true
  const fetched = []
  const http = { async get(url) {
    assert.match(url,/^https:\/\/raw\.githubusercontent\.com\/Predidit\/KazumiRules\/main\/[a-z]+\.json$/)
    const file = url.split('/').pop()
    fetched.push(file)
    if (file === 'index.json') return JSON.stringify(list)
    if (file === 'missing.json') throw Error('network error')
    return JSON.stringify(file === 'web.json' ? {...spec,useWebview:true} : spec)
  } }
  const result = await inspectRepository(http,() => true,() => {})
  assert.equal(result.checked,4)
  assert.equal(result.failed,1)
  assert.deepEqual(result.available.map(v => [v.name,v.version,v.host]), [['test','1.2','media.example.org']])
  assert.deepEqual(fetched,['index.json','test.json','web.json','missing.json','different.json'])
})
test('repository stops before another batch, rejects oversized or malformed indexes and permits retry', async () => {
  let active = true
  const sources = new Array(8).fill(0).map((_,i) => ({name:'rule'+i}))
  const http = { get(url) {
    if (url.endsWith('index.json')) return JSON.stringify(sources)
    active = false
    return '{}'
  } }
  const result = await inspectRepository(http,() => active,() => {})
  assert.equal(result.checked,3)
  for (const bad of ['<html>', '{}', JSON.stringify(new Array(65).fill({}))]) {
    await assert.rejects(inspectRepository({get:() => bad},() => true,() => {}))
  }
  await assert.rejects(inspectRepository({get:() => Promise.reject(Error('offline'))},() => true,() => {}),/offline/)
  assert.equal((await inspectRepository({get:() => '[]'},() => true,() => {})).checked,0)
})
