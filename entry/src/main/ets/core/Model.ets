export interface Show {
  premiere?: string
  id: number
  title: string
  original: string
  cover: string
  year: string
  score: string
  kind: string
  count: number
  summary: string
  tag: string
}

export function blankShow(): Show {
  return { id: 0, title: '', original: '', cover: '', year: '', score: '', kind: '', count: 0, summary: '', tag: '' }
}

export interface Episode {
  number: number
  label: string
  name: string
  date: string
  summary: string
}

export function simpleEpisode(n: number): Episode {
  return { number: n, label: n.toString(), name: '', date: '', summary: '' }
}

export interface Watch {
  number: number
  position: number
  duration: number
  finished: boolean
  updated: number
}

// A rule binding carries the stable lookup key. Resolved, potentially short-lived URLs stay in memory.
export interface Binding {
  number: number
  kind: string
  value: string
  name: string
  ruleId: number
  road: string
  label: string
  sourceNumber: number
}

export function direct(n: number, kind: string, value: string, name: string): Binding {
  return { number: n, kind: kind, value: value, name: name, ruleId: 0, road: '', label: '', sourceNumber: 0 }
}

export interface Entry {
  show: Show
  favorite: boolean
  following: boolean
  tracks: Watch[]
  bindings: Binding[]
  episodes: Episode[]
}

export interface RuleItem {
  id: number
  name: string
  host: string
  body: string
  enabled: boolean
}

export interface Library {
  version: number
  entries: Entry[]
  rules: RuleItem[]
  auto: boolean
  autoNext: boolean
  lastRule: number
  recent: string[]
}

export function emptyLibrary(): Library {
  return { version: 1, entries: [], rules: [], auto: true, autoNext: true, lastRule: 0, recent: [] }
}

export function entryFor(db: Library, id: number): Entry | undefined {
  return db.entries.find((row: Entry) => row.show.id === id)
}

export function keep(db: Library, show: Show, episodes: Episode[] = []): Entry {
  let entry = entryFor(db, show.id)
  if (!entry) {
    entry = { show: show, favorite: false, following: false, tracks: [], bindings: [], episodes: [] }
    db.entries.unshift(entry)
  }
  if (show.summary.length > 0 || entry.show.summary.length === 0) {
    entry.show = show
  }
  if (episodes.length > 0) {
    entry.episodes = episodes
  }
  return entry
}

export function prune(db: Library): void {
  db.entries = db.entries.filter((e: Entry) => e.following || e.favorite || e.tracks.length > 0 || e.bindings.length > 0)
}

export function toggleFollow(db: Library, show: Show, episodes: Episode[]): boolean {
  const row = keep(db, show, episodes)
  row.following = !row.following
  prune(db)
  return row.following
}

export function toggleFavorite(db: Library, show: Show, episodes: Episode[]): boolean {
  const row = keep(db, show, episodes)
  row.favorite = !row.favorite
  prune(db)
  return row.favorite
}

export function bindingAt(entry: Entry | undefined, n: number): Binding | undefined {
  return entry?.bindings.find((item: Binding) => item.number === n)
}

export function bind(entry: Entry, bindings: Binding[], replace: number): void {
  // Preserve a user's other explicit choices while filling gaps in the season.
  const taken = new Set<number>()
  entry.bindings = entry.bindings.filter((b: Binding) => b.number !== replace ||
    !bindings.some((added: Binding) => added.number === replace))
  entry.bindings.forEach((b: Binding) => taken.add(b.number))
  bindings.forEach((b: Binding) => {
    if (b.number > 0 && b.number <= 5000 && !taken.has(b.number)) {
      entry.bindings.push(b)
      taken.add(b.number)
    }
  })
}

export function canAdvance(db: Library, id: number, n: number, count: number): boolean {
  if (!db.autoNext || n >= count) {
    return false
  }
  const binding = bindingAt(entryFor(db, id), n + 1)
  if (!binding) {
    return id > 0 && db.auto && db.rules.some((r: RuleItem) => r.enabled)
  }
  return binding.kind !== 'rule' || db.rules.some((r: RuleItem) => r.id === binding.ruleId && r.enabled)
}

export function eraseRule(db: Library, id: number): void {
  if (db.lastRule === id) {
    db.lastRule = 0
  }
  db.rules = db.rules.filter((r: RuleItem) => r.id !== id)
  db.entries.forEach((e: Entry) => {
    e.bindings = e.bindings.filter((b: Binding) => b.ruleId !== id)
  })
  prune(db)
}

export function progress(entry: Entry | undefined, n: number): Watch | undefined {
  return entry?.tracks.find((w: Watch) => w.number === n)
}

export function lastWatch(entry: Entry | undefined, unfinished: boolean = false): Watch | undefined {
  let latest: Watch | undefined = undefined
  if (entry) {
    for (const item of entry.tracks) {
      if (unfinished && (item.finished || item.position <= 0)) {
        continue
      }
      if (!latest || item.updated > latest.updated) {
        latest = item
      }
    }
  }
  return latest
}

export function historyOf(db: Library, unfinished: boolean): Entry[] {
  return db.entries.filter((e: Entry) => lastWatch(e, unfinished) !== undefined)
    .sort((a: Entry, b: Entry) => (lastWatch(b, unfinished)?.updated ?? 0) - (lastWatch(a, unfinished)?.updated ?? 0))
}

export function suggested(entry: Entry | undefined, total: number): number {
  const open = lastWatch(entry, true)
  if (open) {
    return open.number
  }
  const last = lastWatch(entry)
  if (last) {
    for (let i = last.number + 1; i <= total; i++) {
      if (!progress(entry, i)?.finished) {
        return i
      }
    }
    return last.number
  }
  return 1
}

export function record(entry: Entry, n: number, ms: number, duration: number, ended: boolean,
  now: number = Date.now()): boolean {
  if (!Number.isInteger(n) || n <= 0 || n > 5000 || !Number.isFinite(ms) || ms < 0 || !Number.isFinite(duration)) {
    return false
  }
  const old = progress(entry, n)
  const length = duration > 0 ? Math.round(duration) : (old?.duration ?? 0)
  const position = Math.round(ended && length > 0 ? length : (length > 0 ? Math.min(ms, length) : ms))
  if (old && old.position === position && old.duration === length && old.finished === ended) {
    return false
  }
  const item: Watch = { number: n, position: position, duration: length, finished: ended, updated: now }
  entry.tracks = entry.tracks.filter((v: Watch) => v.number !== n)
  entry.tracks.push(item)
  return true
}

export function resumeMs(item: Watch | undefined, length: number): number {
  if (!item || item.finished || item.position < 1 || (length > 0 && item.position >= length)) {
    return 0
  }
  return item.position
}

export function timeText(ms: number): string {
  const t = Math.floor(Math.max(ms, 0) / 1000)
  const h = Math.floor(t / 3600)
  const m = Math.floor((t / 60) % 60)
  const s = t % 60
  return (h > 0 ? h.toString() + ':' : '') + (m < 10 ? '0' : '') + m.toString() + ':' + (s < 10 ? '0' : '') + s.toString()
}

export function fraction(item: Watch | undefined): number {
  return item?.finished ? 100 : (item && item.duration > 0 ? Math.min(100, 100 * item.position / item.duration) : 0)
}

export function showMeta(show: Show): string {
  const parts: string[] = [show.year, show.kind, show.count ? show.count.toString() + ' 集' : '', show.tag]
  return parts.filter((s: string) => s.length > 0).join('  ·  ')
}

export function countOf(show: Show, entry: Entry | undefined, eps: Episode[] = []): number {
  let count = Math.max(show.count, eps.length, entry?.episodes.length ?? 0, 1)
  entry?.bindings.forEach((b: Binding) => count = Math.max(count, b.number))
  entry?.tracks.forEach((w: Watch) => count = Math.max(count, w.number))
  return Math.min(5000, count)
}

export function episodePage(list: Episode[], count: number, page: number, reverse: boolean): Episode[] {
  const out: Episode[] = []
  for (let i = page * 24; i < Math.min(page * 24 + 24, count); i++) {
    const n = reverse ? count - i : i + 1
    out.push(list[n - 1] ?? simpleEpisode(n))
  }
  return out
}

export function localSearch(db: Library, keyword: string): Show[] {
  const term = keyword.normalize('NFKC').toLowerCase().replace(/\s/g, '')
  return db.entries.filter((e: Entry) => [e.show.title, e.show.original]
    .some((name: string) => name.normalize('NFKC').toLowerCase().replace(/\s/g, '').includes(term)))
    .map((e: Entry) => e.show)
}
