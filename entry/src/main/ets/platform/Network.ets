import { CatalogHttp } from '../core/Catalog'
import { http } from '@kit.NetworkKit'
import { pages } from './RulePages'
import { hostOf, Reader, MediaLink, mediaPrefix, HtmlRows, RowValue } from '../core/Sources'

const AGENT: string = 'styxyyc/Kazumi-Native/0.1.4 (HarmonyOS) (https://github.com/styxyyc/Kazumi-Native)'

export class Network implements Reader, CatalogHttp {
  private requests: http.HttpRequest[] = []

  private pageCancels: Set<() => void> = new Set<() => void>()

  async parseRows(input: HtmlRows): Promise<RowValue[]> {
    return pages.parse(input)
  }

  async playbackPage(url: string): Promise<string> {
    let stop: () => void = () => {}
    try {
      return await pages.open(url, (cancel: () => void) => {
        stop = cancel
        this.pageCancels.add(cancel)
      })
    } finally {
      this.pageCancels.delete(stop)
    }
  }

  cancel(): void {
    this.pageCancels.forEach((cancel: () => void) => cancel())
    this.pageCancels.clear()
    const active = this.requests
    this.requests = []
    active.forEach((r: http.HttpRequest) => r.destroy())
  }

  async ready(link: MediaLink): Promise<boolean> {
    if (link.local || !hostOf(link.url)) {
      return false
    }
    const request = http.createHttp()
    this.requests.push(request)
    const headers: Record<string, string> = { 'Range': 'bytes=0-4095', 'User-Agent': AGENT }
    if (link.referer) {
      headers['Referer'] = link.referer
    }
    try {
      const response = await request.request(link.url, {
        method: http.RequestMethod.GET, header: headers, connectTimeout: 3000, readTimeout: 4000,
        maxRedirects: 0, usingCache: false, usingProxy: true, maxLimit: 262144,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      })
      return (response.responseCode === 206 || response.responseCode === 200) &&
        response.result instanceof ArrayBuffer && mediaPrefix(link.url, response.result)
    } catch (_) {
      return false
    } finally {
      const index = this.requests.indexOf(request)
      if (index >= 0) {
        this.requests.splice(index, 1)
        request.destroy()
      }
    }
  }

  async get(url: string, referer: string = ''): Promise<string> {
    return this.fetch(url, '', referer)
  }

  async post(url: string, data: string): Promise<string> {
    return this.fetch(url, data, '')
  }

  private async fetch(url: string, body: string, referer: string): Promise<string> {
    if (!hostOf(url)) {
      throw new Error('请求地址无效，请使用可信的 HTTPS 来源。')
    }
    const request = http.createHttp()
    this.requests.push(request)
    const headers: Record<string, string> = { 'Accept': 'application/json, text/html;q=0.9, */*;q=0.5', 'User-Agent': AGENT }
    const opt: http.HttpRequestOptions = {
      method: body ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: headers, connectTimeout: 6500, readTimeout: 11500, maxRedirects: 0,
      usingCache: false, usingProxy: true, maxLimit: 2097152, expectDataType: http.HttpDataType.STRING
    }
    if (body) {
      headers['Content-Type'] = 'application/json'
      opt.extraData = body
    }
    if (referer) {
      headers['Referer'] = referer
    }
    let response: http.HttpResponse
    try {
      response = await request.request(url, opt)
    } catch (_) {
      throw new Error('暂时无法连接，请检查网络或稍后重试。')
    } finally {
      const index = this.requests.indexOf(request)
      if (index >= 0) {
        this.requests.splice(index, 1)
        request.destroy()
      }
    }
    if (response.responseCode !== 200) {
      const status = response.responseCode
      if (status === 404 || status === 410) {
        throw new Error('内容已下架或链接已失效。')
      }
      if (status === 429) {
        throw new Error('请求过于频繁，请稍后再试。')
      }
      throw new Error('服务暂不可用（' + status.toString() + '），请稍后重试。')
    }
    if (typeof response.result !== 'string') {
      throw new Error('站点返回内容不符合预期。')
    }
    return response.result
  }
}
