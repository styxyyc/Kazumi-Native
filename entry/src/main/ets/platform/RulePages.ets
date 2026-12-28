import { webview } from '@kit.ArkWeb'
import { hostOf, mediaUrl, HtmlRows, RowValue } from '../core/Sources'

export class PageJob {
  id: number
  url: string
  controller: webview.WebviewController = new webview.WebviewController()
  timer: number = -1
  poll: number = -1
  result: (url: string) => void = () => {}
  constructor(id: number, url: string) {
    this.id = id
    this.url = url
  }
}

class PageService {
  parser: webview.WebviewController = new webview.WebviewController()
  ready: boolean = false
  update: (list: PageJob[]) => void = () => {}
  private jobs: PageJob[] = []
  private seq: number = 0

  async parse(input: HtmlRows): Promise<RowValue[]> {
    if (!this.ready || input.html.length > 2097152) {
      throw new Error('网页解析器暂不可用，请稍后重试。')
    }
    const data = JSON.stringify(encodeURIComponent(JSON.stringify(input)))
    let result: string
    try {
      result = await this.parser.runJavaScript('parseRows(' + data + ')')
    } catch (_) {
      throw new Error('无法解析该站页面，请核对规则。')
    }
    const clean = result.replace(/^"|"$/g, '')
    const rows = JSON.parse(decodeURIComponent(clean)) as RowValue[]
    if (!Array.isArray(rows) || rows.length > 3000) {
      throw new Error('页面没有可识别的分集。')
    }
    return rows
  }

  open(url: string, register: (cancel: () => void) => void): Promise<string> {
    return new Promise<string>((resolve, reject) => {
      if (!hostOf(url) || this.jobs.length >= 2) {
        reject(new Error('播放页暂不可用。'))
        return
      }
      const job = new PageJob(++this.seq, url)
      job.result = (value: string) => {
        if (!this.jobs.includes(job)) {
          return
        }
        clearTimeout(job.timer)
        clearInterval(job.poll)
        this.jobs = this.jobs.filter((item: PageJob) => item.id !== job.id)
        this.update(this.jobs.slice())
        if (mediaUrl(value)) {
          resolve(value)
        } else {
          reject(new Error('未取得可播放的 HTTPS 视频，请尝试其他来源。'))
        }
      }
      this.jobs.push(job)
      register(() => job.result(''))
      job.timer = setTimeout(() => job.result(''), 12000)
      this.update(this.jobs.slice())
    })
  }

  stop(): void {
    this.jobs.slice().forEach((job: PageJob) => job.result(''))
  }
}

export const pages: PageService = new PageService()

@Component
export struct RulePages {
  @State private jobs: PageJob[] = []

  aboutToAppear(): void {
    pages.update = (list: PageJob[]) => this.jobs = list
  }

  aboutToDisappear(): void {
    pages.update = () => {}
    pages.ready = false
    pages.stop()
  }

  private watch(job: PageJob): void {
    try {
      job.controller.setAudioMuted(true)
    } catch (_) {
      job.result('')
      return
    }
    job.poll = setInterval(() => {
      try {
        job.controller.runJavaScript('Array.from(document.querySelectorAll("video")).map(v=>v.currentSrc||v.src||v.querySelector("source")?.src||"").find(u=>u.startsWith("https://"))||""')
        .then((value: string) => {
          const url = value.replace(/^"|"$/g, '')
          if (mediaUrl(url)) {
            job.result(url)
          }
        }).catch(() => {})
      } catch (_) {
        job.result('')
      }
    }, 550)
  }

  build() {
    Stack() {
      Web({ src: $rawfile('parser.html'), controller: pages.parser, incognitoMode: true })
        .fileAccess(false).blockNetwork(true).javaScriptAccess(true)
        .onPageEnd(() => pages.ready = true)
      ForEach(this.jobs, (job: PageJob) => {
        Web({ src: job.url, controller: job.controller, incognitoMode: true })
          .fileAccess(false).javaScriptAccess(true).domStorageAccess(false).multiWindowAccess(false)
          .mediaPlayGestureAccess(true)
          .onControllerAttached(() => this.watch(job))
          .onLoadIntercept((event: OnLoadInterceptEvent) => {
            const url = event.data.getRequestUrl()
            return !hostOf(url) || (event.data.isMainFrame() && hostOf(url) !== hostOf(job.url))
          })
          .onResourceLoad((event: OnResourceLoadEvent) => {
            if (mediaUrl(event.url) && /\.m3u8(?:\?|$)/i.test(event.url)) {
              job.result(event.url)
            }
          })
      }, (job: PageJob) => job.id.toString())
    }.width(1).height(1).opacity(0).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }
}
