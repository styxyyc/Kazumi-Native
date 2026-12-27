const { test } = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const path = require('node:path')
const { load } = require('./load.cjs')
const { Source, uniqueClip } = load('core/Sources')
const text = readFileSync(path.join(__dirname,'../docs/SOURCES.md'),'utf8')
const examples = Array.from(text.matchAll(/```json\s*([\s\S]+?)```/g), match => match[1])

test('the documented local index and API examples produce the advertised episodes', async () => {
  assert.equal(examples.length,2)
  const index = new Source(examples[0])
  const [title] = await index.search('示例作品',{})
  const clips = await index.clips(title.key,{})
  assert.equal(uniqueClip(clips,2).url,'https://media.example.org/02.mp4')
  const api = new Source(examples[1])
  const reader = { get(url) {
    if (url.includes('search?q=')) return '{"items":[{"title":"示例作品","id":7}]}'
    assert.equal(url,'https://media.example.org/episodes?id=7')
    return '{"roads":[{"name":"原片","episodes":[{"name":"第1集","url":"/01.mp4"}]}]}'
  } }
  const [hit] = await api.search('示例作品',reader)
  assert.equal(uniqueClip(await api.clips(hit.key,reader),1).url,'https://media.example.org/01.mp4')
})
