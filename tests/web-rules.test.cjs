const {test} = require('node:test')
const assert = require('node:assert/strict')
const {load} = require('./load.cjs')
const {Source} = load('core/Sources')

const cfg={name:'fiction',api:'9',useWebview:true,baseURL:'https://a.example.org/',
  searchURL:'https://a.example.org/search?q=@keyword',searchList:'//article',searchName:'//a',
  searchResult:'//a',chapterRoads:'//ul',chapterResult:'//li/a'}
test('HTML result filtering, direct media priority and temporary page resolution',async()=>{
  const provider=new Source(JSON.stringify(cfg))
  const network={
    get:async url=>url,
    parseRows:async input=>input.title ?
      [{label:'foreign',value:'https://b.example.org/details',index:1},
       {label:'ok',value:'/details',index:2}] :
      [{label:'1',value:'/1.mp4',index:1},{label:'2',value:'/player/2',index:1}],
    playbackPage:async url=>{
      assert.equal(url,'https://a.example.org/player/2')
      return 'https://media.example.org/2.m3u8'
    }
  }
  const hits=await provider.search('ok',network)
  assert.deepEqual(hits,[{key:'https://a.example.org/details',title:'ok'}])
  const clips=await provider.clips(hits[0].key,network)
  assert.equal((await provider.media(clips[0],network)).url,'https://a.example.org/1.mp4')
  assert.equal((await provider.media(clips[1],network)).url,'https://media.example.org/2.m3u8')
  await assert.rejects(provider.clips('https://b.example.org/details',network))
  await assert.rejects(provider.media(clips[1],{...network,playbackPage:async()=> 'file:///private.mp4'}))
})
test('rules reject unrelated search hosts and invalid selectors',()=>{
  for(const edit of [{searchName:''},{chapterResult:'invalid'},{searchURL:'https://other.example.org/?q=@keyword'}]){
    assert.throws(()=>new Source(JSON.stringify({...cfg,...edit})))
  }
})
test('JSON search body carries the keyword as data, and episode query preserves numeric sort',async()=>{
  const root='https://api.example.org'
  const input={name:'library',api:'10',useWebview:true,searchMode:'api',chapterMode:'api',
    searchApiConfig:{request:{url:root+'/search',query:{limit:30},method:'POST',bodyType:'json',
      body:{keyword:'@keyword',filter:{type:[2]},sort:'match'}},listPath:'$.data[*]',namePath:'$.name',sourcePath:'$.id'},
    chapterApiConfig:{request:{url:root+'/eps',query:{id:'@source'}},roadsPath:'',episodesPath:'$.data[*]',
      episodeNamePath:'$.sort',episodeUrlPath:'$.sort',episodePage:{url:'https://site.example.org/show/@source',query:{ep:'@episodeUrl'}}}}
  const provider=new Source(JSON.stringify(input))
  const keyword='alpha "文" +&'
  const network={
    post:async (url,body)=>{
      assert.equal(url,root+'/search?limit=30')
      assert.equal(JSON.parse(body).keyword,keyword)
      return JSON.stringify({data:[{name:keyword,id:8}]})
    },
    get:async()=>JSON.stringify({data:[{sort:2}]})
  }
  const [hit]=await provider.search(keyword,network)
  const [clip]=await provider.clips(hit.key,network)
  assert.equal(clip.page,'https://site.example.org/show/8?ep=2')
  assert.equal(provider.targets(),'api.example.org · site.example.org')
})
