import { Binding, RuleItem, Show } from './Model'

export interface Hit {
  title: string
  key: string
}

export interface Clip {
  page?: string
  road: string
  label: string
  url: string
  number: number
}

interface LocalTitle {
  title: string
  roads?: string
  episodes: string
}

interface SearchBody {
  keyword: string
  sort: string
  filter: SearchFilter
}

interface SearchFilter {
  type: number[]
}

interface RequestSpec {
  bodyType?: string
  body?: SearchBody
  method?: string
  url: string
  query?: Record<string, string | number>
  headers?: Record<string, string>
}

interface SearchSpec {
  sourceTemplate?: string
  request: RequestSpec
  listPath: string
  namePath: string
  sourcePath: string
}

interface PageSpec {
  query?: Record<string, string>
  url: string
}

interface ChapterSpec {
  episodePage?: PageSpec
  request: RequestSpec
  format?: string
  roadNamesPath?: string
  roadEpisodesPath?: string
  roadSeparator?: string
  episodeSeparator?: string
  fieldSeparator?: string
  roadsPath?: string
  roadNamePath?: string
  episodesPath?: string
  episodeNamePath?: string
  episodeUrlPath?: string
}

interface Config {
  baseURL?: string
  searchURL?: string
  searchList?: string
  searchName?: string
  searchResult?: string
  chapterRoads?: string
  chapterResult?: string
  name: string
  api?: string
  library?: LocalTitle[]
  searchMode?: string
  chapterMode?: string
  useWebview?: boolean
  deprecated?: boolean
  searchApiConfig?: SearchSpec
  chapterApiConfig?: ChapterSpec
  referer?: string
}

export interface HtmlRows {
  html: string
  list: string
  title: string
  link: string
}

export interface RowValue {
  label: string
  value: string
  index: number
}

function selector(value: string = ''): string {
  if (!value || value.length > 512 || /[\x00-\x1f;$]/.test(value) ||
    value.split('|').length > 6 || !/^(?:\.|\/\/)/.test(value)) {
    throw new Error('网页选择器无效。')
  }
  return value
}

function sameSite(raw: string, base: string, host: string): string {
  let url = raw.trim()
  if (/^\/\//.test(url)) {
    url = 'https:' + url
  } else if (url.startsWith('/')) {
    url = 'https://' + host + url
  } else if (!url.includes(':')) {
    const path = base.split('?')[0]
    url = path.substring(0, path.lastIndexOf('/') + 1) + url
  }
  return hostOf(url) === host ? url : ''
}

function pageUrl(page: PageSpec, key: string, raw: string, line: number, index: number): string {
  const path = page.url.replace(/@source/g, encodeURIComponent(key)).replace(/@roadNumber/g, line.toString())
    .replace(/@episodeNumber/g, index.toString())
  const args: string[] = []
  if (page.query) {
    for (const k of Object.keys(page.query)) {
      const v = page.query[k]
      if (!/^[a-zA-Z0-9_]+$/.test(k) || typeof v !== 'string' ||
        (v !== '@episodeUrl' && !/^\d+$/.test(v))) {
        throw new Error('播放页参数不受支持。')
      }
      args.push(k + '=' + encodeURIComponent(v === '@episodeUrl' ? raw : v))
    }
  }
  const url = path + (args.length ? '?' + args.join('&') : '')
  if (!hostOf(url) || hostOf(url) !== hostOf(page.url.split('@')[0]) || /[?#@]/.test(path)) {
    throw new Error('播放页模板无效。')
  }
  return url
}

export interface Reader {
  ready?(link: MediaLink): Promise<boolean>
  post?(url: string, data: string): Promise<string>
  parseRows?(input: HtmlRows): Promise<RowValue[]>
  playbackPage?(url: string): Promise<string>
  get(url: string, referer?: string): Promise<string>
}

export interface MediaLink {
  url: string
  referer: string
  local: boolean
}

export function hostOf(url: string): string {
  if (typeof url !== 'string' || url.length > 8192 || /[\x00-\x20\x7f\\]/.test(url)) {
    return ''
  }
  const parts = /^https:\/\/([a-z0-9.-]+)(?::443)?(?:[/?#]|$)/i.exec(url)
  if (!parts || parts[1].length > 253) {
    return ''
  }
  const host = parts[1].toLowerCase()
  const labels = host.split('.')
  if (labels.length < 2 || !/^[a-z]{2,63}$/.test(labels[labels.length - 1]) ||
    /\.(local|internal|lan|localhost|home|onion|arpa)$/.test(host)) {
    return ''
  }
  for (const label of labels) {
    if (!/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/.test(label)) {
      return ''
    }
  }
  return host
}

export function mediaUrl(value: string): boolean {
  return !!hostOf(value) && /\.(mp4|m4v|mov|m3u8|mkv|ts)$/i.test(value.split(/[?#]/)[0]) && !value.includes('#')
}

// Probe only the prefix. An HTTP success code alone can be an HTML challenge or error page.
export function mediaPrefix(url: string, data: ArrayBuffer): boolean {
  const bytes = new Uint8Array(data)
  let prefix = ''
  for (let i = 0; i < Math.min(64, bytes.length); i++) {
    prefix += String.fromCharCode(bytes[i])
  }
  if (/\.m3u8(?:\?|$)/i.test(url)) {
    return prefix.replace(/^\xEF\xBB\xBF/, '').trimStart().startsWith('#EXTM3U')
  }
  if (/\.ts(?:\?|$)/i.test(url)) {
    return bytes.length > 376 && bytes[0] === 0x47 && bytes[188] === 0x47 && bytes[376] === 0x47
  }
  if (/\.mkv(?:\?|$)/i.test(url)) {
    return prefix.startsWith('\x1A\x45\xDF\xA3')
  }
  return bytes.length >= 12 && /^(ftyp|moov|mdat|free|wide|skip)$/.test(prefix.slice(4, 8))
}

export function normalized(text: string): string {
  return text.normalize('NFKC').toLowerCase().replace(/\s/g, '')
}

export function exactHit(show: Show, hits: Hit[]): Hit | undefined {
  if (show.id <= 0) {
    return undefined
  }
  const names = [normalized(show.title), normalized(show.original)]
  let found: Hit | undefined = undefined
  for (const hit of hits) {
    const key = normalized(hit.title)
    if (key && names.includes(key)) {
      if (found && found.key !== hit.key) {
        return undefined
      }
      found = hit
    }
  }
  return found
}

export function explicitNumber(label: string): number {
  const text = label.normalize('NFKC').trim()
  if (/预告|預告|特典|片花|花絮|番外|先导|总集篇|總集篇|(?:^|\W)(?:PV|SP|OVA|OAD|OP|ED|TRAILER|PREVIEW)(?:\W|\d|$)/i.test(text)) {
    return 0
  }
  const v = /^(?:第\s*|EP(?:ISODE)?[ ._-]*|E)?0*([0-9]{1,5})(?:\s*[集话話回]|$|[ \-:：_](?!\d))/i.exec(text)
  return v ? Number(v[1]) : 0
}

export function uniqueClip(items: Clip[], n: number): Clip | undefined {
  if (n <= 0) {
    return undefined
  }
  const matches = items.filter((c: Clip) => c.number === n)
  return matches.length === 1 ? matches[0] : undefined
}

function link(rule: RuleItem, hit: Hit, c: Clip, n: number): Binding {
  return { kind: 'rule', number: n, ruleId: rule.id, value: hit.key, name: rule.name, road: c.road,
    sourceNumber: c.number, label: c.label }
}

export function mapClips(rule: RuleItem, hit: Hit, clips: Clip[], anchor: Clip, target: number,
  limit: number, single: boolean): Binding[] {
  if (!clips.includes(anchor) || !Number.isInteger(target) || target < 1 || target > limit) {
    throw new Error('请先选择要绑定的目标集。')
  }
  const road = clips.filter((c: Clip) => c.road === anchor.road)
  const unique = new Map<number, number>()
  road.forEach((c: Clip) => unique.set(c.number, (unique.get(c.number) ?? 0) + 1))
  if (!anchor.number || unique.get(anchor.number) !== 1 || single) {
    if (road.filter((c: Clip) => c.label === anchor.label).length !== 1) {
      throw new Error('线路内存在完全相同的集名，请改用直链或更正来源。')
    }
    return [link(rule, hit, anchor, target)]
  }
  const out: Binding[] = []
  for (const item of road) {
    const dest = item.number - anchor.number + target
    if (item.number > 0 && unique.get(item.number) === 1 && dest > 0 && dest <= limit) {
      out.push(link(rule, hit, item, dest))
    }
  }
  return out
}

export function locate(saved: Binding, clips: Clip[]): Clip {
  const road = clips.filter((c: Clip) => c.road === saved.road)
  const numbered = road.filter((c: Clip) => c.number === saved.sourceNumber)
  const byLabel = numbered.filter((c: Clip) => c.label === saved.label)
  if (byLabel.length === 1) {
    return byLabel[0]
  }
  throw new Error('线路、集名或集号发生变化，请重新选源。')
}

function plain(value: Object | undefined): string {
  if (typeof value === 'number' || typeof value === 'string') {
    return value.toString().trim()
  }
  return ''
}

function checkPath(path: string): void {
  if (typeof path !== 'string' || path.length > 180 ||
    !/^\$(?:\.[a-zA-Z0-9_-]+|\[\d{1,5}\])*(?:\[\*\])?$/.test(path) ||
    /(?:^|\.)(constructor|prototype|__proto__)(?:\.|\[|$)/.test(path)) {
    throw new Error('JSONPath 只允许属性、数字下标和结尾的 [*]。')
  }
}

function read(root: Object, path: string): Object | undefined {
  checkPath(path)
  let node: Object | undefined = root
  const names = path.replace(/\[\*\]$/, '').replace(/\[(\d+)\]/g, '.$1').split('.')
  for (let i = 1; i < names.length; i++) {
    if (!node || typeof node !== 'object') {
      return undefined
    }
    node = (node as Record<string, Object>)[names[i]]
  }
  return node
}

function rows(obj: Object, path: string, max: number): Object[] {
  const result = read(obj, path)
  if (!Array.isArray(result)) {
    throw new Error('来源返回的列表与规则不符，请检查字段。')
  }
  if (result.length > max) {
    throw new Error('来源返回内容过多，请缩小范围。')
  }
  return result as Object[]
}

function json(text: string): Object {
  try {
    const v = JSON.parse(text) as Object
    if (v && typeof v === 'object') {
      return v
    }
  } catch (_) {
  }
  throw new Error('需要有效的 JSON 数据，请检查规则或站点响应。')
}

function requestReferer(req: RequestSpec, fallback: string): string {
  const headers = req.headers
  let ref = fallback
  if (headers) {
    for (const key of Object.keys(headers)) {
      const value = headers[key]
      if (req.method === 'POST' && key.toLowerCase() === 'content-type' && value === 'application/json') {
        continue
      }
      if (key.toLowerCase() === 'accept' && value === 'application/json') {
        continue
      }
      if (key.toLowerCase() !== 'referer' || !value || hostOf(value) !== hostOf(req.url) || /[?#]/.test(value)) {
        throw new Error('请求头只支持 JSON Accept 和同站 Referer。')
      }
      ref = value
    }
  }
  return ref
}

function endpoint(req: RequestSpec, variable: string, value: string): string {
  const post = req?.method === 'POST' && variable === '@keyword'
  if (post && (req.bodyType !== 'json' || req.body?.keyword !== '@keyword' || req.body.sort !== 'match' ||
    req.body.filter?.type?.length !== 1 || req.body.filter.type[0] !== 2)) {
    throw new Error('只支持公开动画搜索的 JSON POST 模板。')
  }
  if (!req || (!post && (req.method ?? 'GET').toUpperCase() !== 'GET') || !hostOf(req.url) ||
    req.url.includes('#') || req.url.includes('@') || req.url.includes('?')) {
    throw new Error('仅支持 HTTPS GET 地址，查询参数请放到 query。')
  }
  const fields = req.query
  if (!fields || Object.keys(fields).length > 24) {
    throw new Error('规则缺少 query。')
  }
  const args: string[] = []
  let count = 0
  for (const key of Object.keys(fields)) {
    const field = fields[key]
    const word = typeof field === 'number' && Number.isFinite(field) ? field.toString() : field
    if (typeof word !== 'string' || !/^[a-zA-Z0-9_.-]+$/.test(key) || word.length > 512 ||
      /token|password|auth|cookie|secret|apikey|api_key/i.test(key)) {
      throw new Error('查询参数不受支持，请勿填写密钥或认证信息。')
    }
    let param = word
    if (word === variable || word === '"' + variable + '"') {
      count++
      param = word === variable ? value : '"' + value + '"'
    } else if (word.includes('@')) {
      throw new Error('查询变量须为独立参数值。')
    }
    args.push(encodeURIComponent(key) + '=' + encodeURIComponent(param))
  }
  if (count !== (post ? 0 : 1)) {
    throw new Error('query 需要一个 ' + variable + '。')
  }
  return req.url + '?' + args.join('&')
}

function absolute(value: string, origin: string): string {
  return value.startsWith('/') && !value.startsWith('//') && origin ? 'https://' + origin + value : value
}

function add(out: Clip[], road: string, label: string, value: string, host: string,
  page?: PageSpec, key: string = '', line: number = 1, ordinal: number = 1): void {
  const raw = value.trim()
  const url = absolute(raw, host)
  const specific = page && (page.url.includes('@episodeNumber') ||
    (page.query && Object.keys(page.query).some((k: string) => page.query?.[k] === '@episodeUrl')))
  const target = page && specific && raw && (mediaUrl(url) || /^\d+$/.test(raw) || hostOf(raw) === host && !!host) ?
    pageUrl(page, key, raw, line, ordinal) : ''
  if ((!mediaUrl(url) && !target) || !label.trim()) {
    return
  }
  if (out.length >= 3000 || label.length > 256 || road.length > 96) {
    throw new Error('线路太长，请减少分集或简化名称。')
  }
  out.push({ road: road, label: label.trim(), number: explicitNumber(label), url: mediaUrl(url) ? url : target })
  if (target) {
    out[out.length - 1].page = target
  }
}

function splitClips(names: string, data: string, host: string, roadSep: string = '$$$',
  episodeSep: string = '#', fieldSep: string = '$', page?: PageSpec, key: string = ''): Clip[] {
  const sep = [roadSep, episodeSep, fieldSep]
  if (new Set<string>(sep).size !== 3 || sep.some((s: string) => typeof s !== 'string' || !s || s.length > 12)) {
    throw new Error('分隔符不能为空或重复。')
  }
  const out: Clip[] = []
  const roads = names.split(roadSep, 51)
  const lines = data.split(roadSep, 51)
  if (lines.length > 50) {
    throw new Error('最多读取 50 条线路。')
  }
  for (let i = 0; i < lines.length; i++) {
    const name = (roads[i] ?? '').trim() || '线路 ' + (i + 1).toString()
    let ordinal = 0
    for (const segment of lines[i].split(episodeSep, 3001)) {
      ordinal++
      const index = segment.indexOf(fieldSep)
      if (index > 0) {
        add(out, name, segment.substring(0, index), segment.substring(index + fieldSep.length), host, page, key, i + 1, ordinal)
      }
    }
  }
  return out
}

// Convert a public MacCMS JSON endpoint into the same validated, persistable rule format.
export function ruleBody(input: string): string {
  const url = input.trim()
  if (!/^https?:/i.test(url)) {
    return url
  }
  const host = hostOf(url)
  if (!host || !/^https:\/\/[a-z0-9.-]+(?::443)?\/(?:[a-z0-9_-]+\/)*(?:api\.php\/provide\/vod|provide\/vod)\/?$/i.test(url)) {
    throw new Error('请粘贴 HTTPS 的 MacCMS 视频接口地址，不含参数或凭据。')
  }
  const searchQuery: Record<string, string> = { 'ac': 'list', 'wd': '@keyword' }
  const chapterQuery: Record<string, string> = { 'ac': 'detail', 'ids': '@source' }
  const spec: Config = {
    name: host.slice(0, 60), api: '10', useWebview: false, searchMode: 'api', chapterMode: 'api',
    searchApiConfig: { request: { url: url, query: searchQuery }, listPath: '$.list[*]',
      namePath: '$.vod_name', sourcePath: '$.vod_id' },
    chapterApiConfig: { request: { url: url, query: chapterQuery }, format: 'delimited',
      roadNamesPath: '$.list[0].vod_play_from', roadEpisodesPath: '$.list[0].vod_play_url' }
  }
  return JSON.stringify(spec)
}

export class Source {
  private cfg: Config
  private searchRef: string = ''
  private chapterRef: string = ''
  pageHost: string = ''
  host: string = ''
  name: string = ''

  constructor(body: string) {
    if (!body || body.length > 262144) {
      throw new Error('每次导入一条规则，最多 256 Ki 个字符。')
    }
    const config = json(body) as Config
    this.cfg = config
    if (typeof config.name !== 'string' || !config.name.trim() || config.name.length > 60 || config.deprecated) {
      throw new Error('规则需有名称，且不能标为弃用。')
    }
    this.name = config.name.trim()
    if (Array.isArray(config.library)) {
      const titles = config.library
      if (!titles.length || titles.length > 500) {
        throw new Error('索引需包含 1 到 500 部作品。')
      }
      for (const title of titles) {
        if (!title || typeof title.title !== 'string' || !title.title.trim() || title.title.length > 180 ||
          typeof title.episodes !== 'string' || typeof (title.roads ?? '') !== 'string') {
          throw new Error('索引缺少有效的片名或分集。')
        }
        const clips = splitClips(title.roads ?? '', title.episodes, '')
        if (!clips.length) {
          throw new Error('索引中没有可识别的 HTTPS 视频地址。')
        }
      }
      return
    }
    const search = config.searchApiConfig
    const chapter = config.chapterApiConfig
    const html = !config.chapterMode || config.chapterMode === 'xpath'
    if (html && config.useWebview === true && ['4','5','7','9','10'].includes(String(config.api))) {
      this.host = hostOf(config.baseURL ?? '')
      selector(config.chapterRoads)
      selector(config.chapterResult)
      if (!this.host) {
        throw new Error('站点地址不可用。')
      }
      if (search && config.searchMode === 'api') {
        if (hostOf(endpoint(search.request, '@keyword', 'a')) !== this.host ||
          hostOf(search.sourceTemplate ?? '') !== this.host || !search.sourceTemplate?.includes('@source')) {
          throw new Error('搜索模板必须同站。')
        }
        this.searchRef = requestReferer(search.request, '')
        checkPath(search.listPath)
        checkPath(search.namePath)
        checkPath(search.sourcePath)
      } else {
        if (search || hostOf(config.searchURL ?? '') !== this.host || !config.searchURL?.includes('@keyword')) {
          throw new Error('需要同站搜索模板。')
        }
        selector(config.searchList)
        selector(config.searchName)
        selector(config.searchResult)
      }
      return
    }
    if (!['9','10'].includes(String(config.api)) || config.searchMode !== 'api' || config.chapterMode !== 'api' ||
      !search || !chapter || (config.useWebview !== false && !(config.useWebview && chapter.episodePage))) {
      throw new Error('规则缺少支持的搜索或分集配置。')
    }
    if (chapter.episodePage && config.useWebview) {
      this.pageHost = hostOf(pageUrl(chapter.episodePage, '1', '1', 1, 1))
    }
    this.host = hostOf(endpoint(search.request, '@keyword', 'a'))
    if (!this.host || this.host !== hostOf(endpoint(chapter.request, '@source', 'a'))) {
      throw new Error('搜索和分集需使用同一 HTTPS 主机。')
    }
    if (config.referer && (hostOf(config.referer) !== this.host || /[?#]/.test(config.referer))) {
      throw new Error('仅支持规则同站的 Referer。')
    }
    this.searchRef = requestReferer(search.request, config.referer ?? '')
    this.chapterRef = requestReferer(chapter.request, config.referer ?? '')
    checkPath(search.listPath)
    checkPath(search.namePath)
    checkPath(search.sourcePath)
    if (chapter.format === 'delimited') {
      checkPath(chapter.roadEpisodesPath ?? '')
      if (chapter.roadNamesPath) {
        checkPath(chapter.roadNamesPath)
      }
    } else if (!chapter.format || chapter.format === 'nested') {
      checkPath(chapter.roadsPath || '$')
      checkPath(chapter.roadNamePath || '$.name')
      checkPath(chapter.episodesPath ?? '$.episodes[*]')
      checkPath(chapter.episodeNamePath ?? '$.name')
      checkPath(chapter.episodeUrlPath ?? '$.url')
    } else {
      throw new Error('不支持此分集格式。')
    }
  }

  targets(): string {
    return this.pageHost && this.pageHost !== this.host ? this.host + ' · ' + this.pageHost : this.host
  }

  referer(): string {
    return this.host ? (this.cfg.referer ?? '') : ''
  }

  async search(word: string, network: Reader): Promise<Hit[]> {
    const items: Hit[] = []
    if (!word.trim()) {
      return items
    }
    if (this.cfg.library) {
      this.cfg.library.forEach((row: LocalTitle, i: number) => {
        if (normalized(row.title).includes(normalized(word)) || normalized(word).includes(normalized(row.title))) {
          items.push({ title: row.title.trim(), key: i.toString() })
        }
      })
    } else if (this.cfg.searchApiConfig) {
      const config = this.cfg.searchApiConfig
      const address = endpoint(config.request, '@keyword', word.trim())
      let data: Object
      if (config.request.method === 'POST') {
        if (!network.post) {
          throw new Error('无法提交搜索。')
        }
        const filter: SearchFilter = { type: [2] }
        const body: SearchBody = { keyword: word.trim(), sort: 'match', filter: filter }
        data = json(await network.post(address, JSON.stringify(body)))
      } else {
        data = json(await network.get(address, this.searchRef))
      }
      for (const node of rows(data, config.listPath, 500)) {
        const title = plain(read(node, config.namePath))
        const key = plain(read(node, config.sourcePath))
        if (title && title.length <= 180 && key && key.length <= 1024) {
          items.push({ title: title, key: key })
        }
      }
    } else if (this.cfg.searchURL && network.parseRows) {
      const url = this.cfg.searchURL.replace('@keyword', encodeURIComponent(word.trim()))
      if (hostOf(url) !== this.host) {
        throw new Error('搜索地址无效。')
      }
      const parsed = await network.parseRows({ html: await network.get(url), list: selector(this.cfg.searchList),
        title: selector(this.cfg.searchName), link: selector(this.cfg.searchResult) })
      for (const row of parsed) {
        const key = sameSite(row.value, url, this.host)
        if (key && row.label) {
          items.push({ title: row.label, key: key })
        }
      }
    }
    return items
  }

  async media(clip: Clip, network: Reader): Promise<MediaLink> {
    if (mediaUrl(clip.url)) {
      return { url: clip.url, local: false, referer: this.referer() }
    }
    if (!network.playbackPage || !clip.page || ![this.host, this.pageHost].includes(hostOf(clip.page))) {
      throw new Error('没有可用的媒体地址。')
    }
    const url = await network.playbackPage(clip.page)
    if (!mediaUrl(url)) {
      throw new Error('网页未提供系统可播放的媒体。')
    }
    return { url: url, local: false, referer: 'https://' + hostOf(clip.page) + '/' }
  }

  async clips(key: string, network: Reader): Promise<Clip[]> {
    let out: Clip[] = []
    if (this.cfg.library) {
      const title = this.cfg.library[Number(key)]
      if (title) {
        out = splitClips(title.roads ?? '', title.episodes, '')
      }
    } else if (this.cfg.chapterRoads && network.parseRows) {
      const template = this.cfg.searchApiConfig?.sourceTemplate
      const url = template ? template.replace('@source', encodeURIComponent(key)) : key
      if (hostOf(url) !== this.host) {
        throw new Error('分集地址不属于当前来源。')
      }
      const parsed = await network.parseRows({ html: await network.get(url), list: selector(this.cfg.chapterRoads),
        title: '', link: selector(this.cfg.chapterResult) })
      for (const row of parsed) {
        const href = sameSite(row.value, url, this.host)
        if (href && row.label) {
          out.push({ road: '线路 ' + row.index.toString(), label: row.label, number: explicitNumber(row.label),
            url: href, page: href })
        }
      }
    } else if (this.cfg.chapterApiConfig) {
      const config = this.cfg.chapterApiConfig
      const data = json(await network.get(endpoint(config.request, '@source', key), this.chapterRef))
      if (config.format === 'delimited') {
        const names = config.roadNamesPath ? plain(read(data, config.roadNamesPath)) : ''
        out = splitClips(names, plain(read(data, config.roadEpisodesPath ?? '')), this.host,
          config.roadSeparator, config.episodeSeparator, config.fieldSeparator, this.pageHost ? config.episodePage : undefined, key)
      } else {
        const roads: Object[] = config.roadsPath === '' ? [data] : rows(data, config.roadsPath ?? '$.data.roads[*]', 50)
        for (let i = 0; i < roads.length; i++) {
          const name = plain(read(roads[i], config.roadNamePath || '$.name')) || '线路 ' + (i + 1).toString()
          for (const ep of rows(roads[i], config.episodesPath ?? '$.episodes[*]', 3000)) {
            add(out, name, plain(read(ep, config.episodeNamePath ?? '$.name')),
              plain(read(ep, config.episodeUrlPath ?? '$.url')), this.host, this.pageHost ? config.episodePage : undefined,
              key, i + 1, out.length + 1)
          }
        }
      }
    }
    if (!out.length && this.cfg.useWebview) {
      throw new Error('此来源没有可用直链或能区分集数的播放页，请换源。')
    }
    if (!out.length) {
      throw new Error('没有可播放的分集。请核对线路和 HTTPS 直链格式。')
    }
    return out
  }
}

export async function resolveLink(item: Binding, rules: RuleItem[], network: Reader): Promise<MediaLink> {
  if (item.kind === 'file' && item.value.startsWith('file://')) {
    return { url: item.value, local: true, referer: '' }
  }
  if (item.kind === 'https' && mediaUrl(item.value)) {
    return { url: item.value, local: false, referer: '' }
  }
  if (item.kind === 'rule') {
    const rule = rules.find((r: RuleItem) => r.id === item.ruleId && r.enabled)
    if (!rule) {
      throw new Error('视频源规则已停用，请启用或更换来源。')
    }
    const source = new Source(rule.body)
    const clip = locate(item, await source.clips(item.value, network))
    return source.media(clip, network)
  }
  throw new Error('来源地址无效，请重新选择。')
}
