import { Source, Reader } from './Sources'

const BASE: string = 'https://raw.githubusercontent.com/Predidit/KazumiRules/main/'

interface ListedRule {
  name: string
  version?: string
  deprecated?: boolean
}

export interface RulePreview {
  name: string
  host: string
  version: string
  body: string
}

export interface RuleListing {
  available: RulePreview[]
  checked: number
  failed: number
}

function manifest(body: string): ListedRule[] {
  let list: ListedRule[]
  try {
    list = JSON.parse(body) as ListedRule[]
  } catch (_) {
    throw new Error('仓库索引读取失败，请稍后重试。')
  }
  if (!Array.isArray(list) || list.length > 64) {
    throw new Error('规则索引格式或大小不受支持。')
  }
  const names = new Set<string>()
  const out: ListedRule[] = []
  for (const item of list) {
    if (item && typeof item.name === 'string' && /^[A-Za-z0-9_-]{1,60}$/.test(item.name) &&
      !item.deprecated && !names.has(item.name.toLowerCase())) {
      names.add(item.name.toLowerCase())
      out.push(item)
    }
  }
  return out
}

interface CheckResult {
  preview?: RulePreview
  failed: boolean
}

async function check(item: ListedRule, http: Reader): Promise<CheckResult> {
  let body: string
  try {
    body = await http.get(BASE + item.name + '.json')
  } catch (_) {
    return { failed: true }
  }
  try {
    const parsed = new Source(body)
    if (parsed.host && parsed.name === item.name) {
      const preview: RulePreview = { name: parsed.name, host: parsed.host, body: body,
        version: typeof item.version === 'string' ? item.version.substring(0, 24) : '' }
      return { preview: preview, failed: false }
    }
  } catch (_) {
    // Web and older formats are intentionally omitted. No source site is contacted here.
  }
  return { failed: false }
}

export async function inspectRepository(http: Reader, active: () => boolean,
  progress: (done: number, total: number) => void): Promise<RuleListing> {
  const list = manifest(await http.get(BASE + 'index.json'))
  const result: RuleListing = { available: [], checked: 0, failed: 0 }
  for (let i = 0; i < list.length && active(); i += 3) {
    progress(i, list.length)
    const group = await Promise.all(list.slice(i, i + 3).map((item: ListedRule) => check(item, http)))
    for (const entry of group) {
      result.checked++
      if (entry.preview) {
        result.available.push(entry.preview)
      } else if (entry.failed) {
        result.failed++
      }
    }
  }
  return result
}
