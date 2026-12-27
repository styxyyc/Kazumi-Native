// Optional, read-only metadata probe. No site, media or user-provided address is requested.
const { inspectRepository } = require('./load.cjs').load('core/Repository')
const base = 'https://raw.githubusercontent.com/Predidit/KazumiRules/main/'
const http = { async get(url) {
  if (!url.startsWith(base) || !/^[A-Za-z0-9_-]+\.json$/.test(url.slice(base.length))) throw Error('Invalid rule path')
  const res = await fetch(url, { redirect: 'error', signal: AbortSignal.timeout(15000) })
  if (!res.ok) throw Error('GitHub HTTP ' + res.status)
  return res.text()
} }
inspectRepository(http, () => true, () => {}).then(result => {
  console.log(JSON.stringify({ checked: result.checked, compatible: result.available.length, failed: result.failed }))
  if (result.failed || !result.checked) process.exitCode = 1
}).catch(error => { console.error(error.message); process.exitCode = 1 })
