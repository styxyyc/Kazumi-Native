// Optional parity suite. Only reads rule files and locally generated markup.
// Pass a KazumiRules checkout and an Edge/Chromium executable. No site traffic.
const fs = require('node:fs')
const path = require('node:path')
const {pathToFileURL} = require('node:url')
const {spawnSync} = require('node:child_process')
const assert = require('node:assert/strict')
const {load} = require('./load.cjs')
const {Source,mapClips,locate,exactHit} = load('core/Sources')
const folder = path.resolve(process.argv[2])
const browser = process.argv[3]
const title = '星河纪行'
const keyword = '星 河+&'
const a = '<a href="/title/27">'+title+'</a>'
const eps = [1,2].map(n=>'<a href="/episode/'+n+'">'+n+'</a>').join('')
const li = [1,2].map(n=>'<li><a href="/episode/'+n+'">'+n+'</a></li>').join('')
const nest = (count,inner)=>'<div></div><div>'.repeat(count)+inner+'</div>'.repeat(count)
const api = {list:[{name:title,id:27}]}
const vod = {vod_play_from:'HD$$$SD',vod_play_url:'1$https://media.example.org/a.mp4#2$https://media.example.org/b.mp4$$$1$https://media.example.org/c.mp4#2$https://media.example.org/d.mp4'}
const named = {vod_name:title,vod_id:27}
const samples = {
  '7sefun':[nest(4,'<div><div>'+a+'</div><div>'+title+'</div></div>'),nest(3,'<div>'+nest(1,'<div><div>'+eps+'</div></div>')+'</div>')],
  AGE:[nest(1,'<div><section><div><div><div><div><div>'+nest(1,'<h5>'+a+'</h5>')+'</div></div></div></div></div></section></div>'),nest(1,'<div><section><div>'+nest(3,'<div><ul>'+li+'</ul></div>')+'</div></section></div>')],
  DM84:['<ul class="v_list"><li>'+a.replace('<a','<a class="title"')+'</li></ul>','<div id="play_list"><ul>'+li+'</ul></div>'],
  Fantuan:['<section><div class="ft-poster">'+a+'</div></section>','<div class="ft-ep-pane">'+eps+'</div>'],
  LMM:['<div id="mdym"><div><h6 class="title">'+a+'</h6></div></div>','<div class="module-player-list"><div class="scroll-content">'+eps+'</div></div>'],
  mifun:['<section class="hl-item-content"><div class="hl-item-title">'+a+'</div></section>','<div class="hl-tabs-box"><div class="hl-list-wrap">'+eps.replaceAll('/episode/','/vodplay/')+'</div></div>'],
  mutefun:['<section class="search-results-section"><a class="video-card" href="/title/27"><span class="video-card-title">'+title+'</span></a></section>','<div class="episode-panel"><div class="episode-list">'+eps+'</div></div>'],
  xzh:['<div class="uk-animation-slide-bottom-small"><a href="/title/27"><h3>'+title+'</h3></a></div>','<div class="episode-grid">'+eps+'</div>'],
  dalvdm:[api,'<div class="lists-box" id="playlist27">'+eps.replaceAll('/episode/','/index.php/vod/play/')+'</div>'],
  moonci:[api,'<div class="hl-play-source"><ul class="hl-plays-list">'+li.replaceAll('/episode/','/play/')+'</ul></div>'],
  cyfz:[api,{data:vod}],
  giriGiriLove:[{info:{rows:[named]}},{info:vod}],
  lzizy:[{list:[named]},{list:[vod]}],
  zakoway:[{data:[{name_cn:title,id:27}]},{data:[{sort:1},{sort:2}]}]
}
const todo = new Map()
const configs = Object.keys(samples).map(name=>{
  const file=path.join(folder,name+'.json')
  const raw=fs.readFileSync(file,'utf8')
  const cfg=JSON.parse(raw)
  const [search,detail]=samples[name]
  assert.equal(cfg.name,name)
  if(typeof search==='string') todo.set(JSON.stringify({html:search,list:cfg.searchList,title:cfg.searchName,link:cfg.searchResult}),todo.size)
  if(typeof detail==='string') todo.set(JSON.stringify({html:detail,list:cfg.chapterRoads,title:'',link:cfg.chapterResult}),todo.size)
  return {name,raw,search,detail}
})
const work = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'kazumi-dom-'))
const page = path.join(work,'sample.html')
const program=fs.readFileSync('entry/src/main/resources/rawfile/parser.html','utf8')
const data=Array.from(todo.keys()).map(s=>encodeURIComponent(s))
fs.writeFileSync(page,program+'<body><pre id="result"></pre><script>document.querySelector("#result").textContent=JSON.stringify('+JSON.stringify(data)+'.map(parseRows))</script>')
const child=spawnSync(browser,['--headless','--disable-background-networking','--no-first-run','--no-default-browser-check','--disable-extensions','--disable-gpu','--user-data-dir='+path.join(work,'profile'),'--dump-dom',pathToFileURL(page).href],{encoding:'utf8',timeout:35000,windowsHide:true})
const output=child.stdout?.match(/<pre id="result">([^<]+)<\/pre>/)
if(!output)throw Error(child.error?.message||child.stderr?.slice(-450)||'DOM output unavailable')
const rows=JSON.parse(output[1]).map(s=>JSON.parse(decodeURIComponent(s)))
async function verify({name,raw,search,detail}){
  const source=new Source(raw)
  let step=0
  const http={
    async parseRows(input){return rows[todo.get(JSON.stringify(input))]},
    async get(url){
      assert.equal(new URL(url).protocol,'https:')
      if(!step)assert.ok(url.includes(encodeURIComponent(keyword)),url)
      const value=step++?detail:search
      return typeof value==='string'?value:JSON.stringify(value)
    },
    async post(url,body){
      assert.equal(name,'zakoway')
      assert.equal(JSON.parse(body).keyword,keyword)
      step++
      return JSON.stringify(search)
    },
    async playbackPage(url){
      assert.equal(new URL(url).protocol,'https:')
      return 'https://media.example.org/mock.mp4'
    }
  }
  const hit=exactHit({title,original:'',id:27},await source.search(keyword,http))
  assert.ok(hit,name+' missing hit')
  const clips=await source.clips(hit.key,http)
  const roads=[...new Set(clips.map(c=>c.road))]
  assert.equal(roads.length,['cyfz','giriGiriLove','lzizy'].includes(name)?2:1,name)
  for(const road of roads){
    const line=clips.filter(c=>c.road===road)
    assert.deepEqual(line.map(c=>c.number),[1,2],name)
    const saved=mapClips({id:7,name},hit,clips,line[1],2,2,false)
    const clip=locate(saved.find(b=>b.number===2),clips)
    assert.equal(clip.number,2)
    assert.equal(new URL(clip.url).protocol,'https:')
    assert.ok((await source.media(clip,http)).url.endsWith('.mp4'))
  }
  if(name==='cyfz')assert.ok(clips[2].page.endsWith('/27-1-2.html'))
  if(name==='zakoway')assert.ok(clips[1].page.endsWith('/27?ep=2'))
  if(name==='giriGiriLove')assert.equal(new URL(clips[0].page).searchParams.get('url'),'https://media.example.org/a.mp4')
  console.log(name,roads.length,'roads OK')
}
Promise.all(configs.map(verify)).then(()=>console.log('Verified', configs.length,'rules on synthetic responses')).catch(e=>{console.error(e);process.exitCode=1})
