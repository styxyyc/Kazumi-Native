import { Show, RuleItem, Binding } from './Model'
import { MediaLink, Clip, locate, Hit, Source, normalized, exactHit, uniqueClip, mapClips, Reader } from './Sources'

export interface Candidate {
  bindings: Binding[]
  link: MediaLink
}

async function raceProviders(show: Show, n: number, limit: number, choices: RuleItem[],
  http: Reader, valid: () => boolean, currentUrl: string): Promise<Candidate | undefined> {
  if (!choices.length) {
    return undefined
  }
  return new Promise<Candidate | undefined>((resolve) => {
    let index = 0
    let remaining = Math.min(2, choices.length)
    let done = false
    const active = (): boolean => !done && valid()
    const worker = async (): Promise<void> => {
      while (active() && index < choices.length) {
        const rule = choices[index++]
        try {
          const result = await match(show, n, limit, [rule], http, active)
          if (active() && result && result.link.url !== currentUrl &&
            (!http.ready || await http.ready(result.link)) && active()) {
            done = true
            resolve(result)
            return
          }
        } catch (_) {
          // An unavailable provider must not delay the other request.
        }
      }
      remaining--
      if (!remaining && !done) {
        done = true
        resolve(undefined)
      }
    }
    const count = remaining
    for (let i = 0; i < count; i++) {
      worker()
    }
  })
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
  const candidate = await raceProviders(show, current.number, limit, choices, http, valid, currentUrl)
  if (candidate && valid()) {
    return candidate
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
  if (!valid() || link.url === currentUrl || (http.ready && !await http.ready(link)) || !valid()) {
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
