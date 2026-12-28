const {test}=require('node:test')
const assert=require('node:assert/strict')
const {load}=require('./load.cjs')
const {Discovery,discover}=load('core/Discovery')
const {backup}=load('core/Match')
const {blankShow}=load('core/Model')
const show=id=>({id,name:'title'+id,type:2})
const page=(ids,total)=>JSON.stringify({data:ids.map(n=>({subject:show(n)})),total})

test('pagination suppresses repeated triggers, advances by raw offset and skips duplicate pages',async()=>{
  const feed=new Discovery()
  feed.reset([show(7)],24,[show(1)])
  const offsets=[]
  const client={get:async url=>{
    const n=Number(new URL(url).searchParams.get('offset'))
    offsets.push(n)
    return page(n===24?[1,7]:[8,9],28)
  }}
  await Promise.all(Array.from({length:12},()=>feed.load(client,0)))
  assert.deepEqual(offsets,[24,26])
  assert.deepEqual(feed.items.map(s=>s.id),[7,8,9])
  assert.equal(feed.cursor,-1)
})
test('refresh discards late pages, failure preserves the old grid until explicit retry',async()=>{
  const feed=new Discovery()
  let finish
  const pending=feed.load({get:()=>new Promise(resolve=>finish=resolve)},0)
  feed.reset([show(3)],24)
  finish(page([2],1))
  await pending
  let calls=0
  const client={get:async()=>{if(++calls===1)throw Error('offline');return page([7],25)}}
  await feed.load(client,0)
  await feed.load(client,0)
  assert.deepEqual([feed.cursor,feed.error,calls,feed.items[0].id],[24,true,1,3])
  await feed.load(client,0,true)
  assert.deepEqual(feed.items.map(s=>s.id),[3,7])
})
test('new premieres exclude future shows, missing dates and older months across year boundary',async()=>{
  const client={post:async(url,body)=>{
    const filter=JSON.parse(body).filter
    assert.deepEqual(filter.air_date,['>=2025-12-01','<2026-01-01'])
    return JSON.stringify({data:['2025-12-02','2025-12-31','2026-01-01',null,'2025-11-30'].map((date,i)=>({...show(i+1),date}))})
  }}
  const result=await discover(client,1,1,new Date(2026,0,7))
  assert.deepEqual(result.items.map(x=>x.id),[2,1])
})
test('failed or blocked first provider cannot prevent the next one winning',async()=>{
  const subject={...blankShow(),id:4,title:'海风',count:12}
  const rule=id=>({id,name:'provider'+id,enabled:true,body:JSON.stringify({
    name:'provider'+id,api:'10',useWebview:false,searchMode:'api',chapterMode:'api',
    searchApiConfig:{request:{url:'https://p'+id+'.example.org/find',query:{q:'@keyword'}},listPath:'$.list[*]',namePath:'$.name',sourcePath:'$.id'},
    chapterApiConfig:{request:{url:'https://p'+id+'.example.org/episodes',query:{id:'@source'}},format:'delimited',roadEpisodesPath:'$.clips'}
  })})
  const saved={number:2,kind:'rule',ruleId:1,sourceNumber:2}
  let release, pending=0, max=0
  const reader={async get(url){
    pending++
    max=Math.max(max,pending)
    try{
      if(url.includes('p2.'))await new Promise(r=>release=r)
      if(url.includes('p3.'))throw Error('503')
      return url.includes('find')?JSON.stringify({list:[{id:3,name:'海风'}]}):JSON.stringify({clips:'2$https://v.example.org/2.mp4'})
    }finally{pending--}
  }}
  const found=await backup(subject,saved,12,[1,2,3,4].map(rule),reader,()=>true,[],'old')
  assert.equal(max,2)
  assert.equal(found.bindings[0].ruleId,4)
  release()
  await new Promise(resolve=>setImmediate(resolve))
  assert.equal(pending,0)
})
test('media check rejects HTTP 200 error documents and accepts HLS, MP4, MKV and TS',()=>{
  const {mediaPrefix}=load('core/Sources')
  const data=value=>Uint8Array.from(Buffer.from(value,'latin1')).buffer
  assert.equal(mediaPrefix('a.mp4',data('<html>Not found</html>')),false)
  assert.equal(mediaPrefix('a.mp4',data('....ftypisom')),true)
  assert.equal(mediaPrefix('a.m3u8?t=1',data('#EXTM3U\n#EXTINF')),true)
  assert.equal(mediaPrefix('a.m3u8',data('<html>login</html>')),false)
  assert.equal(mediaPrefix('a.mkv',data('\x1a\x45\xdf\xa3')),true)
  const ts=new Uint8Array(564)
  ts[0]=ts[188]=ts[376]=71
  assert.equal(mediaPrefix('a.ts',ts.buffer),true)
})

test('loopback recovery rejects false successes, tolerates lag, aborts obsolete selections',async t=>{
  const {mediaPrefix}=load('core/Sources')
  const server=require('node:http').createServer((req,res)=>{
    const slow=req.url==='/2'
    const timer=setTimeout(()=>{
      res.writeHead(req.url==='/3'?200:206)
      res.end(req.url==='/3'?'<html>temporary error</html>':'#EXTM3U\n#EXTINF')
    },slow?300:6)
    res.on('close',()=>clearTimeout(timer))
  })
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve))
  t.after(()=>{server.close();server.closeAllConnections()})
  const root='http://127.0.0.1:'+server.address().port
  const subject={...blankShow(),title:'晚风',id:9}
  const rules=[1,2,3,4].map(id=>({id,name:'r'+id,enabled:true,body:JSON.stringify({
    name:'r'+id,library:[{title:subject.title,episodes:'2$https://v.example.org/'+id+'.m3u8'}]
  })}))
  const old={kind:'rule',ruleId:1,number:2,sourceNumber:2,road:'线路 1',value:'0',label:'2'}
  for(let i=0;i<30;i++){
    let live=true
    const abort=new AbortController()
    const client={async ready(link){
      const path=new URL(link.url).pathname.split('.')[0]
      const result=await fetch(root+path,{signal:abort.signal})
      return mediaPrefix(link.url,await result.arrayBuffer())
    }}
    const task=backup(subject,old,12,rules,client,()=>live,[], 'https://v.example.org/1.m3u8')
    if(i%3===0){
      await new Promise(resolve=>setTimeout(resolve,2))
      live=false
      abort.abort()
    }
    try{
      const found=await task
      if(live){
        assert.equal(found.bindings[0].ruleId,4)
        assert.equal(found.bindings[0].number,2)
      }else assert.equal(found,undefined)
    }finally{abort.abort()}
  }
})
