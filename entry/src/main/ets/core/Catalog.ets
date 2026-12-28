import { Episode, Show } from './Model'
import { hostOf, normalized } from './Sources'

export const BGM: string = 'https://api.bgm.tv'
export const HOT: string = 'https://next.bgm.tv/p1/trending/subjects?type=2&limit=24'
export const RANK: string = BGM + '/v0/subjects?type=2&sort=rank&limit=24'
export const ART: string = 'https://graphql.anilist.co/'

interface Pictures {
  large?: string
  common?: string
  medium?: string
}

interface Score {
  score?: number
  total?: number
}

interface Platform {
  typeCN?: string
  type?: string
}

interface RawTag {
  name?: string
}

interface Subject {
  type?: number
  id: number
  name_cn?: string
  nameCN?: string
  name?: string
  date?: string
  air_date?: string
  rating?: Score
  nsfw?: boolean
  images?: Pictures
  summary?: string
  eps?: number
  total_episodes?: number
  platform?: string | Platform
  info?: string
  metaTags?: string[]
  tags?: RawTag[]
}

interface Trend {
  subject?: Subject
}

interface TrendPage {
  data: Trend[]
}

interface SubjectPage {
  data?: Subject[]
  list?: Subject[]
  results?: number
  total?: number
}

interface DayNumber {
  id: number
}

interface RawDay {
  weekday: DayNumber
  items: Subject[]
}

interface RawEpisode {
  name?: string
  name_cn?: string
  sort: number
  id: number
  type: number
  subject_id?: number
  airdate?: string
  desc?: string
}

interface RawSeason {
  data: RawEpisode[]
  total: number
}

interface MediaTitle {
  native?: string
}

interface Artwork {
  title?: MediaTitle
  bannerImage?: string
}

interface ArtData {
  Media?: Artwork
}

interface ArtResponse {
  data?: ArtData
}

export interface Day {
  id: number
  items: Show[]
}

export interface Feed {
  trending: Show[]
  ranked: Show[]
  days: Day[]
  saved: number
}

export interface SearchPage {
  items: Show[]
  next: number
}

export interface CatalogHttp {
  get(url: string): Promise<string>
  post(url: string, body: string): Promise<string>
}

export function blankFeed(): Feed {
  return { trending: [], ranked: [], days: [], saved: 0 }
}

export function todayId(): number {
  return new Date().getDay() || 7
}

export function onDay(feed: Feed, id: number): Show[] {
  return feed.days.find((day: Day) => day.id === id)?.items ?? []
}

function text(value: string | undefined, limit: number = 180): string {
  return typeof value === 'string' ? value.trim().substring(0, limit) : ''
}

function parse(data: string): Object {
  try {
    const value = JSON.parse(data) as Object
    if (typeof value === 'object' && value) {
      return value
    }
  } catch (_) {
  }
  throw new Error('目录格式异常，请稍后重试。')
}

function toShow(row: Subject): Show | undefined {
  if (!row || !Number.isSafeInteger(row.id) || row.id <= 0 || row.nsfw || (row.type && row.type !== 2)) {
    return undefined
  }
  const original = text(row.name)
  const title = text(row.name_cn) || text(row.nameCN) || original
  if (!title) {
    return undefined
  }
  const image = (row.images?.common || row.images?.large || row.images?.medium || '').replace(/^http:\/\//, 'https://')
  const cover = hostOf(image) === 'lain.bgm.tv' ? image : ''
  const info = text(row.info)
  const date = text(row.date) || text(row.air_date) || info
  const y = /(?:19|20)\d{2}/.exec(date)
  const n = /^(\d+)话/.exec(info)
  const eps = row.eps || row.total_episodes || (n ? Number(n[1]) : 0)
  const platform = row.platform
  const kind = typeof platform === 'string' ? platform : (platform?.typeCN || platform?.type || '')
  const score = row.rating?.score ?? 0
  const tag = row.metaTags?.[0] || row.tags?.[0]?.name || ''
  return { id: row.id, premiere: /^\d{4}-\d{2}-\d{2}$/.test(date) ? date : undefined, original: original, title: title, kind: text(kind, 16), tag: text(tag, 10),
    cover: cover, summary: text(row.summary, 2800), year: y ? y[0] : '',
    score: Number.isFinite(score) && score > 0 && score <= 10 ? score.toFixed(1) : '',
    count: Number.isInteger(eps) && eps > 0 && eps <= 5000 ? eps : 0 }
}

function shows(items: Subject[]): Show[] {
  const seen = new Set<number>()
  const output: Show[] = []
  for (const row of items) {
    const show = toShow(row)
    if (show && !seen.has(show.id)) {
      seen.add(show.id)
      output.push(show)
    }
  }
  return output
}

export function parseTrending(body: string): Show[] {
  const page = parse(body) as TrendPage
  if (!Array.isArray(page.data)) {
    throw new Error('热门资料暂不可用。')
  }
  const list: Subject[] = []
  for (const item of page.data) {
    if (item.subject) {
      list.push(item.subject)
    }
  }
  return shows(list)
}

export function parseDays(body: string): Day[] {
  const rows = parse(body) as RawDay[]
  if (!Array.isArray(rows)) {
    throw new Error('时间表暂不可用。')
  }
  const out: Day[] = []
  for (const day of rows) {
    if (day?.weekday?.id > 0 && day.weekday.id <= 7 && Array.isArray(day.items)) {
      day.items.sort((a: Subject, b: Subject) => (b.rating?.total ?? 0) - (a.rating?.total ?? 0))
      out.push({ id: day.weekday.id, items: shows(day.items) })
    }
  }
  return out
}

export function parsePage(body: string, offset: number, limit: number): SearchPage {
  const rows = parse(body) as SubjectPage
  const list = rows.data || rows.list
  if (!Array.isArray(list)) {
    if (rows.results === 0) {
      return { items: [], next: -1 }
    }
    throw new Error('作品列表不可用，请重试。')
  }
  const next = offset + list.length
  const total = rows.total ?? rows.results ?? -1
  const more = list.length > 0 && (total >= 0 ? next < total : list.length === limit)
  return { items: shows(list), next: more ? next : -1 }
}

export function parseDetail(body: string, id: number): Show {
  const show = toShow(parse(body) as Subject)
  if (!show || show.id !== id) {
    throw new Error('作品资料不可用，请稍后重试。')
  }
  return show
}

export async function search(http: CatalogHttp, term: string, offset: number): Promise<SearchPage> {
  const word = term.trim().substring(0, 100)
  if (!word || word === '.' || word === '..') {
    throw new Error('请输入有效的片名。')
  }
  const subject = /^(?:#|https:\/\/(?:bgm\.tv|bangumi\.tv|chii\.in)\/subject\/)([1-9]\d{0,8})\/?$/.exec(word)
  if (subject) {
    const id = Number(subject[1])
    return { items: [parseDetail(await http.get(BGM + '/v0/subjects/' + subject[1]), id)], next: -1 }
  }
  const body = '{"keyword":' + JSON.stringify(word) + ',"sort":"match","filter":{"type":[2],"nsfw":false}}'
  try {
    return parsePage(await http.post(BGM + '/v0/search/subjects?limit=20&offset=' + offset.toString(), body), offset, 20)
  } catch (err) {
    if ((err as Error).message.includes('频繁')) {
      throw new Error((err as Error).message)
    }
    const legacy = BGM + '/search/subject/' + encodeURIComponent(word) +
      '?type=2&responseGroup=large&max_results=20&start=' + offset.toString()
    return parsePage(await http.get(legacy), offset, 20)
  }
}

export async function episodes(http: CatalogHttp, id: number): Promise<Episode[]> {
  const seen = new Set<number>()
  const list: RawEpisode[] = []
  for (let offset = 0; offset < 5000;) {
    const url = BGM + '/v0/episodes?subject_id=' + id.toString() + '&type=0&limit=100&offset=' + offset.toString()
    const page = parse(await http.get(url)) as RawSeason
    if (!Array.isArray(page.data)) {
      throw new Error('分集资料读取失败。')
    }
    const before = list.length
    for (const row of page.data) {
      if (row.id > 0 && !seen.has(row.id) && row.type === 0 && (!row.subject_id || row.subject_id === id) &&
        Number.isFinite(row.sort) && list.length < 5000) {
        list.push(row)
        seen.add(row.id)
      }
    }
    offset += page.data.length
    if (offset >= page.total || list.length === before) {
      break
    }
  }
  list.sort((a: RawEpisode, b: RawEpisode) => a.sort - b.sort || a.id - b.id)
  return list.map((row: RawEpisode, index: number): Episode => {
    return { number: index + 1, label: String(row.sort), name: text(row.name_cn) || text(row.name),
      date: text(row.airdate, 10), summary: text(row.desc, 256) }
  })
}

export async function artwork(http: CatalogHttp, show: Show): Promise<string> {
  if (!show.original || show.id <= 0) {
    return ''
  }
  const data = '{"query":"query ($name: String){ Media(search: $name, type: ANIME, isAdult: false){title{native} bannerImage}}",' +
    '"variables":{"name":' + JSON.stringify(show.original) + '}}'
  const result = parse(await http.post(ART, data)) as ArtResponse
  const media = result.data?.Media
  const banner = media?.bannerImage ?? ''
  if (normalized(media?.title?.native || '') === normalized(show.original) && hostOf(banner).endsWith('.anilist.co')) {
    return banner
  }
  return ''
}
