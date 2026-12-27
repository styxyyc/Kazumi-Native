const { test } = require('node:test')
const assert = require('node:assert/strict')
const { load } = require('./load.cjs')
const C = load('core/Catalog')
const M = load('core/Model')
const { match } = load('core/Match')
const base = { id: 80, type: 2, name: 'Original', name_cn: '群山', eps: 12, total_episodes: 14,
  images: { common: 'http://lain.bgm.tv/foo.jpg' }, rating: { score:8.45, total:10 } }
const show = C.parseDetail(JSON.stringify(base),80)
test('catalog prefers Chinese title, regular episodes and HTTPS, rejects non-animation and hidden subjects', () => {
  const list = [base,base,{ ...base,id:81,nsfw:true },{ ...base, id:82,type:3 }]
  const page = C.parsePage(JSON.stringify({ data:list,total:5 }),0,20)
  assert.equal(page.items.length,1)
  assert.equal(page.next,4)
  assert.equal(show.title,'群山')
  assert.equal(show.count,12)
  assert.equal(show.cover,'https://lain.bgm.tv/foo.jpg')
  assert.equal(C.parseDetail(JSON.stringify({ ...base,images:{ common:'https://bad.example.org/foo.jpg' } }),80).cover,'')
  assert.throws(()=>C.parseDetail(JSON.stringify(base),81))
})
test('calendar and trending use their respective formats', () => {
  const result=C.parseDays(JSON.stringify([{weekday:{id:6},items:[base]}]))
  assert.equal(C.onDay({days:result},6)[0].title,show.title)
  assert.deepEqual(C.onDay({days:result},1),[])
  const trending=C.parseTrending(JSON.stringify({data:[{subject:{id:80,nameCN:'峰',platform:{typeCN:'TV'},info:'12话 / 2026年10月'}}]}))
  assert.deepEqual([trending[0].title,trending[0].year,trending[0].count,trending[0].kind],['峰','2026',12,'TV'])
})
test('search request filters, fallback, nonduplicate pagination and failure', async () => {
  const req=[]
  const client={post:(url,body)=>{req.push(JSON.parse(body));throw Error('offline')},
    get:(url)=>{req.push(url);return JSON.stringify({list:[base],results:1})}}
  const page=await C.search(client,'群山 & 月',0)
  assert.deepEqual(req[0].filter,{type:[2],nsfw:false})
  assert.ok(req[1].includes('%26'))
  assert.equal(page.next,-1)
  await assert.rejects(C.search(client,'',0))
  await assert.rejects(C.search({post:()=>{throw Error('请求过于频繁')}},'片名',0),/频繁/)
})
test('separate season and public numbering, paginated duplicates, extras and foreign IDs', async () => {
  const p=(id,sort)=>({id,sort,type:0,subject_id:80,name_cn:'标题 '+id})
  const data=[[p(1,13),p(2,14),{...p(3,15),type:1}], [p(2,14),p(4,16),{...p(5,15),subject_id:79}]]
  let calls=0
  const episodes=await C.episodes({get:url=>{
    assert.ok(url.endsWith('offset='+3*calls))
    return JSON.stringify({data:data[calls++],total:6})
  }},80)
  assert.deepEqual(episodes.map(e=>[e.number,e.label]),[[1,'13'],[2,'14'],[3,'16']])
  assert.equal(calls,2)
})
test('artwork requires exact title and approved image host', async () => {
  const read=(native,bannerImage)=>({post:()=>JSON.stringify({data:{Media:{title:{native},bannerImage}}})})
  const image='https://s4.anilist.co/banner.jpg'
  assert.equal(await C.artwork(read('Original',image),show),image)
  assert.equal(await C.artwork(read('別名',image),show),'')
  assert.equal(await C.artwork(read('Original','https://other.example.org/x.jpg'),show),'')
})
test('enabled and last-successful source priority, title uniqueness and cancellation', async () => {
  const rule=(id,enabled=true,roads='1$https://v.example.org/a.mp4#2$https://v.example.org/b.mp4')=>({
    id,enabled,name:'规则'+id,body:JSON.stringify({name:'规则'+id,library:[{title:show.title,episodes:roads}]})
  })
  const list=[rule(1),rule(2),rule(3,false)]
  const found=await match(show,2,12,list,{},()=>true,2)
  assert.equal(found.bindings[0].ruleId,2)
  assert.equal(found.link.url,'https://v.example.org/b.mp4')
  assert.equal((await match(show,1,12,list,{},()=>true,3)).bindings[0].ruleId,1)
  assert.equal(await match(show,2,12,list,{},()=>false),undefined)
  assert.equal(await match({...show,id:-1},2,12,list,{},()=>true),undefined)
  await assert.rejects(match(show,2,12,[rule(2,true,'2$https://v.example.org/2.mp4$$$2$https://v.example.org/c.mp4')],{},()=>true),/多条/)
})
test('automatic continuation stops at gaps, disabled sources and season end', () => {
  const db=M.emptyLibrary(), entry=M.keep(db,show)
  assert.equal(db.auto,true)
  assert.equal(db.autoNext,true)
  M.bind(entry,[M.direct(3,'https','https://v.example.org/c.mp4','c')],3)
  assert.equal(M.canAdvance(db,80,1,3),false)
  assert.equal(M.canAdvance(db,80,2,3),true)
  assert.equal(M.canAdvance(db,80,3,3),false)
  M.bind(entry,[{...M.direct(2,'rule','x','b'),ruleId:1}],2)
  assert.equal(M.canAdvance(db,80,1,3),false)
  db.rules=[{id:1,enabled:true}]
  assert.equal(M.canAdvance(db,80,1,3),true)
  db.autoNext=false
  assert.equal(M.canAdvance(db,80,1,3),false)
})
