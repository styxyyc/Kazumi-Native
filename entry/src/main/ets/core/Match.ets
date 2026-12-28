import { Show, RuleItem, Binding } from './Model'
import { MediaLink, Clip, locate, Hit, Source, normalized, exactHit, uniqueClip, mapClips, Reader } from './Sources'

export interface Candidate {
  bindings: Binding[]
  link: MediaLink
}

export async function backup(show: Show, current: Binding, limit: number, rules: RuleItem[],
  http: Reader, valid: () => boolean, excluded: number[], currentUrl: string): Promise<Candidate | undefined> {
  if (current.kind !== 'rule' || show.id <= 0 || !valid()) {
    return undefined
  }
  const owner = rules.find((r: RuleItem) => r.enabled && r.id === current.ruleId)
  if (!owner) {
    return undefined
  }
  // Prefer a different provider. Reject a mirror pointing to the same stalled resource.
  const choices = rules.filter((r: RuleItem) => r.enabled && r.id !== current.ruleId && !excluded.includes(r.id))
  for (const rule of choices) {
    if (!valid()) {
      return undefined
    }
    try {
      const alt = await match(show, current.number, limit, [rule], http, valid)
      if (alt && valid() && alt.link.url !== currentUrl) {
        return alt
      }
    } catch (_) {
      // Another enabled rule can still resolve this episode.
    }
  }
  if (!valid() || !current.sourceNumber) {
    return undefined
  }
  const source = new Source(owner.body)
  const clips = await source.clips(current.value, http)
  if (!valid()) {
    return undefined
  }
  locate(current, clips)
  const alt = uniqueClip(clips.filter((c: Clip) => c.road !== current.road && c.url !== currentUrl), current.sourceNumber)
  if (!alt) {
    return undefined
  }
  const hit: Hit = { title: show.title, key: current.value }
  const link = await source.media(alt, http)
  if (!valid() || link.url === currentUrl) {
    return undefined
  }
  return { bindings: mapClips(owner, hit, clips, alt, current.number, limit, true), link: link }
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
        const link = await source.media(anchor, http)
        if (!valid()) {
          return undefined
        }
        return { bindings: bindings, link: link }
      }
      issue = '集号缺失或有多条同集线路，请手动选择。'
    } catch (err) {
      issue = (err as Error).message
    }
  }
  throw new Error(issue || '没有唯一匹配的来源，请手动搜索或更换来源。')
}
