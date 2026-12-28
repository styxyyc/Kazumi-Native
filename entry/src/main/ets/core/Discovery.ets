import { Show } from './Model'
import { BGM, HOT, RANK, CatalogHttp, SearchPage, parsePage, parseTrending } from './Catalog'

function dateKey(date: Date): string {
  return date.getFullYear().toString() + '-' + (date.getMonth() + 1).toString().padStart(2, '0') +
    '-' + date.getDate().toString().padStart(2, '0')
}

// Bound requests per scroll, including empty months and upstream pages containing only duplicates.
export async function discover(client: CatalogHttp, mode: number, cursor: number, today: Date): Promise<SearchPage> {
  if (mode === 0) {
    const body = await client.get(HOT + '&offset=' + cursor.toString())
    const items = parseTrending(body)
    const raw = JSON.parse(body) as TrendResponse
    const end = cursor + raw.data.length
    return { items: items, next: !raw.data.length || end >= (raw.total ?? 1000) ? -1 : end }
  }
  if (mode === 2) {
    return parsePage(await client.get(RANK + '&offset=' + cursor.toString()), cursor, 24)
  }
  const start = new Date(today.getFullYear(), today.getMonth() - cursor, 1)
  const until = cursor === 0 ? new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1) :
    new Date(start.getFullYear(), start.getMonth() + 1, 1)
  const body = '{"keyword":"","sort":"heat","filter":{"type":[2],"air_date":[">=' + dateKey(start) +
    '","<' + dateKey(until) + '"],"nsfw":false}}'
  const result = await client.post(BGM + '/v0/search/subjects?limit=20&offset=0', body)
  const selected = parsePage(result, 0, 20).items.filter((s: Show) =>
    !!s.premiere && s.premiere >= dateKey(start) && s.premiere < dateKey(until))
  selected.sort((a: Show, b: Show) => (b.premiere ?? '').localeCompare(a.premiere ?? ''))
  return { items: selected, next: cursor >= 119 ? -1 : cursor + 1 }
}

interface TrendResponse {
  total?: number
  data: Object[]
}

export class Discovery {
  items: Show[] = []
  cursor: number = 0
  busy: boolean = false
  error: boolean = false
  private generation: number = 0
  private seen: Set<number> = new Set<number>()
  private today: Date = new Date()

  reset(seed: Show[], cursor: number, omit: Show[] = []): void {
    this.generation++
    this.busy = false
    this.error = false
    this.today = new Date()
    this.seen = new Set<number>(omit.map((s: Show) => s.id))
    this.items = []
    this.append(seed)
    this.cursor = cursor
  }

  private append(incoming: Show[]): void {
    for (const item of incoming) {
      if (!this.seen.has(item.id)) {
        this.items.push(item)
        this.seen.add(item.id)
      }
    }
  }

  async load(client: CatalogHttp, mode: number, retry: boolean = false): Promise<void> {
    if (this.busy || this.cursor < 0 || (this.error && !retry)) {
      return
    }
    const stamp = this.generation
    this.busy = true
    this.error = false
    const before = this.items.length
    try {
      for (let round = 0; round < 3; round++) {
        const result = await discover(client, mode, this.cursor, this.today)
        if (stamp !== this.generation) {
          return
        }
        this.append(result.items)
        this.cursor = result.next <= this.cursor || this.items.length >= 1000 ? -1 : result.next
        if (this.cursor < 0 || before !== this.items.length) {
          break
        }
      }
    } catch (_) {
      if (stamp === this.generation) {
        this.error = true
      }
    } finally {
      if (stamp === this.generation) {
        this.busy = false
      }
    }
  }
}
