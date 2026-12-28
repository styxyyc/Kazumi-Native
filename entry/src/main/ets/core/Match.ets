import { Show, RuleItem, Binding } from './Model'
import { MediaLink, Hit, Source, normalized, exactHit, uniqueClip, mapClips, Reader } from './Sources'

export interface Candidate {
  bindings: Binding[]
  link: MediaLink
}

export async function match(show: Show, episode: number, limit: number, rules: RuleItem[],
  http: Reader, valid: () => boolean, preferred: number = 0): Promise<Candidate | undefined> {
  if (show.id <= 0) {
    return undefined
  }
  let issue: string = ''
  const order = rules.filter((r: RuleItem) => r.id === preferred)
    .concat(rules.filter((r: RuleItem) => r.id !== preferred))
  for (const rule of order) {
    if (!valid()) {
      return undefined
    }
    if (!rule.enabled) {
      continue
    }
    try {
      const source = new Source(rule.body)
      let hits = await source.search(show.title, http)
      if (valid() && normalized(show.original) && normalized(show.original) !== normalized(show.title) &&
        !hits.some((h: Hit) => normalized(h.title) === normalized(show.title) ||
          normalized(h.title) === normalized(show.original))) {
        hits = await source.search(show.original, http)
      }
      if (!valid()) {
        return undefined
      }
      const hit = exactHit(show, hits)
      if (!hit) {
        continue
      }
      const clips = await source.clips(hit.key, http)
      const anchor = uniqueClip(clips, episode)
      if (anchor && valid()) {
        const bindings = mapClips(rule, hit, clips, anchor, episode, limit, false)
        const link: MediaLink = { url: anchor.url, referer: source.referer(), local: false }
        return { bindings: bindings, link: link }
      }
      issue = '集号缺失或有多条同集线路，请手动选择。'
    } catch (err) {
      issue = (err as Error).message
    }
  }
  throw new Error(issue || '没有唯一匹配的来源，请手动搜索或更换来源。')
}
