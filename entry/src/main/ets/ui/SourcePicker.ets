import { common } from '@kit.AbilityKit'
import { Binding, RuleItem, direct } from '../core/Model'
import { Hit, Clip, Source, mapClips, mediaUrl, hostOf } from '../core/Sources'
import { fileBinding, pickFile, remember } from '../platform/Store'
import { Network } from '../platform/Network'
import { Icon, IconButton, Notice, Pill } from './Common'

const INVALID_ADDRESS: string = '请使用 HTTPS 媒体直链，如 .mp4 或 .m3u8，不能填写网页地址。'
const LOCAL_ADDRESS: string = '地址将保存在本机，请勿填写密码或私人令牌。'

@Component
export struct OpenAddress {
  @State private url: string = ''
  @State private name: string = ''
  @State private error: string = ''
  back: () => void = () => {}
  open: (source: Binding, name: string) => void = () => {}

  private submit(): void {
    const link = this.url.trim()
    if (!mediaUrl(link)) {
      this.error = INVALID_ADDRESS
      return
    }
    this.getUIContext().getFocusController().clearFocus()
    this.open(direct(1, 'https', link, hostOf(link)), this.name)
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row() {
          Text('播放网址').fontWeight(FontWeight.Bold).fontSize(22).fontColor($r('app.color.ink'))
          Blank()
          IconButton($r('sys.symbol.xmark'), '取消', $r('app.color.ink'), $r('app.color.soft'), this.back)
        }.width('100%')
        TextInput({ text: this.url, placeholder: 'https://…' }).type(InputType.URL).maxLength(8192)
          .fontSize(16).height(48).fontColor($r('app.color.ink')).backgroundColor($r('app.color.soft'))
          .onChange((v: string) => {
            this.url = v
            this.error = ''
          }).onSubmit(() => this.submit())
        TextInput({ text: this.name, placeholder: '视频名称（可选）' }).fontSize(16).height(48)
          .fontColor($r('app.color.ink')).backgroundColor($r('app.color.soft')).maxLength(80)
          .onChange((v: string) => this.name = v).onSubmit(() => this.submit())
        if (this.error) {
          Text(this.error).fontSize(14).fontColor($r('app.color.bad')).lineHeight(21)
        }
        Text('仅限有权访问的 HTTPS 媒体直链。' + LOCAL_ADDRESS).fontSize(14)
          .fontColor($r('app.color.sub')).lineHeight(21)
        Button('保存并播放').width('100%').height(48).fontSize(16).fontWeight(FontWeight.Bold)
          .backgroundColor($r('app.color.ink')).fontColor($r('app.color.paper')).onClick(() => this.submit())
      }.width('100%').alignItems(HorizontalAlign.Start).padding(21)
    }.width('92%').constraintSize({ maxWidth: 500, maxHeight: '92%' })
    .backgroundColor($r('app.color.paper')).borderRadius(25).clip(true).scrollBar(BarState.Off)
  }
}

@Component
export struct SourcePicker {
  @Prop title: string = ''
  personal: boolean = false
  n: number = 1
  @Prop count: number = 1
  @Prop rules: RuleItem[] = []
  @Prop existing: Binding | undefined = undefined
  @Prop initialError: string = ''
  @State private url: string = ''
  @State private word: string = ''
  @State private failure: string = ''
  @State private matches: Hit[] = []
  @State private selected: RuleItem | undefined = undefined
  @State private selection: Hit | undefined = undefined
  @State private clips: Clip[] = []
  @State private result: Binding[] = []
  @State private one: boolean = false
  @State private busy: boolean = false
  @State private linkOpen: boolean = false
  @State private page: number = 0
  @State private warning: string = ''
  private http: Network = new Network()
  private seq: number = 0
  back: () => void = () => {}
  config: () => void = () => {}
  applySource: (items: Binding[]) => void = () => {}
  removeSource: () => void = () => {}
  playExisting: () => void = () => {}

  aboutToAppear(): void {
    this.word = this.personal ? '' : this.title
    this.failure = this.initialError
  }

  aboutToDisappear(): void {
    this.seq++
    this.http.cancel()
  }

  private request(): number {
    this.seq++
    this.http.cancel()
    this.busy = true
    this.failure = ''
    this.clips = []
    this.result = []
    this.page = 0
    this.warning = ''
    return this.seq
  }

  private async find(rule: RuleItem): Promise<void> {
    const seq = this.request()
    this.matches = []
    this.selected = rule
    this.selection = undefined
    try {
      const hits = await new Source(rule.body).search(this.word.trim(), this.http)
      if (this.seq !== seq) {
        return
      }
      this.matches = hits
      if (!hits.length) {
        this.failure = '没有匹配结果，请修改片名或改选其他来源。'
      } else if (hits.length === 1) {
        await this.expandHit(hits[0])
      }
    } catch (e) {
      if (this.seq === seq) {
        this.failure = (e as Error).message || '查询失败，请重新选择规则。'
      }
    } finally {
      if (this.seq === seq) {
        this.busy = false
      }
    }
  }

  private async expandHit(hit: Hit): Promise<void> {
    if (!this.selected) {
      return
    }
    const seq = this.request()
    this.selection = hit
    try {
      const line = await new Source(this.selected.body).clips(hit.key, this.http)
      if (seq === this.seq) {
        this.clips = line
      }
    } catch (e) {
      if (seq === this.seq) {
        this.failure = (e as Error).message || '分集不可用，请重试。'
      }
    } finally {
      if (seq === this.seq) {
        this.busy = false
      }
    }
  }

  private mapChoice(c: Clip): void {
    if (!this.selected || !this.selection) {
      return
    }
    try {
      this.failure = ''
      this.result = mapClips(this.selected, this.selection, this.clips, c, this.n, this.count, this.one)
    } catch (e) {
      this.failure = (e as Error).message
    }
  }

  private async file(): Promise<void> {
    const seq = this.request()
    this.matches = []
    this.selected = undefined
    try {
      const uri = await pickFile(this.getUIContext().getHostContext() as common.UIAbilityContext, false)
      if (!uri || seq !== this.seq) {
        return
      }
      const item = fileBinding(uri, this.n)
      const persistent = await remember(uri)
      if (seq === this.seq) {
        if (!persistent) {
          this.warning = '设备仅授予临时读取权，重启后可能需要重新选择文件。'
        }
        this.result = [item]
      }
    } catch (_) {
      if (seq === this.seq) {
        this.failure = '没有读取到视频，请重新选择。'
      }
    } finally {
      if (this.seq === seq) {
        this.busy = false
      }
    }
  }

  private submitLink(): void {
    const url = this.url.trim()
    if (!mediaUrl(url)) {
      this.failure = INVALID_ADDRESS
      return
    }
    this.request()
    this.matches = []
    this.selected = undefined
    this.busy = false
    this.result = [direct(this.n, 'https', url, hostOf(url))]
  }

  private mappingText(): string {
    const target = this.result.find((b: Binding) => b.number === this.n)
    if (!target) {
      return ''
    }
    return target.name + (target.kind === 'rule' ? '  ·  ' + target.road + '  ·  ' + target.label : '') +
      '  →  本季第 ' + this.n.toString() + ' 集'
  }

  @Builder
  private row(icon: Resource, label: string, hint: string, action: () => void) {
    Row({ space: 11 }) {
      Icon(icon, 20, $r('app.color.accent'))
      Column({ space: 4 }) {
        Text(label).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (hint) {
          Text(hint).fontSize(13).fontColor($r('app.color.sub')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Icon($r('sys.symbol.chevron_right'), 14, $r('app.color.dim'))
    }.width('100%').padding({ left: 15, right: 13, top: 15, bottom: 15 }).borderRadius(16)
    .backgroundColor($r('app.color.soft')).onClick(action)
  }

  @Builder
  private confirmChoice() {
    Text('核对分集').fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
    Text(this.mappingText()).fontSize(16).fontWeight(FontWeight.Medium).lineHeight(23).fontColor($r('app.color.ink'))
    if (this.result.length > 1) {
      Text('本次匹配 ' + this.result.length.toString() + ' 集，将填补空缺。只有当前集会替换原有来源。')
        .fontSize(14).lineHeight(21).fontColor($r('app.color.sub'))
      Text(this.result.slice(0, 8).map((b: Binding) => b.label + ' → ' + b.number.toString()).join('     ') +
        (this.result.length > 8 ? '  …' : '')).fontSize(14).lineHeight(22).fontColor($r('app.color.sub'))
    }
    if (this.warning) {
      Text(this.warning).fontSize(14).fontColor($r('app.color.bad'))
    }
    Row({ space: 10 }) {
      Pill($r('sys.symbol.play_fill'), '保存并播放', $r('app.color.ink'), $r('app.color.paper'),
        () => this.applySource(this.result))
      Button('重选').fontSize(15).fontColor($r('app.color.accent')).backgroundColor($r('app.color.pale'))
        .onClick(() => this.result = [])
    }
  }

  @Builder
  private line() {
    Text(this.selection?.title ?? '').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
    Row() {
      Text('只绑定第 ' + this.n.toString() + ' 集').fontSize(16).fontColor($r('app.color.ink')).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.one }).selectedColor($r('app.color.accentFill'))
        .onChange((v: boolean) => this.one = v)
    }.width('100%')
    Text(this.one ? '请点选与本集对应的视频。' : '选择对应分集，按集号偏移匹配同线路。缺集不补，特殊集仅绑定当前集。')
      .fontSize(14).fontColor($r('app.color.sub')).lineHeight(21)
    ForEach(this.clips.slice(this.page * 24, this.page * 24 + 24), (c: Clip) => {
      this.row($r('sys.symbol.play_circle'), c.label, c.road + '  ·  ' + hostOf(c.url), () => this.mapChoice(c))
    }, (c: Clip, i: number) => this.page.toString() + '-' + i.toString() + '-' + c.road + c.label)
    if (this.clips.length > 24) {
      Row() {
        Button('上一页').enabled(this.page > 0).fontColor($r('app.color.accent')).backgroundColor($r('app.color.pale'))
          .onClick(() => this.page--)
        Blank()
        Button('下一页').enabled((this.page + 1) * 24 < this.clips.length)
          .fontColor($r('app.color.accent')).backgroundColor($r('app.color.pale')).onClick(() => this.page++)
      }.width('100%')
    }
  }

  @Builder
  private actions() {
    if (this.existing) {
      this.row($r('sys.symbol.play_fill'), this.existing.name, '使用本集已有来源', this.playExisting)
    }
    this.row($r('sys.symbol.folder'), '选择本地视频', '使用系统文件选择器，不复制原件', () => this.file())
    this.row($r('sys.symbol.link'), 'HTTPS 直链', '使用有权访问的 MP4 或 HLS 等媒体', () => this.linkOpen = !this.linkOpen)
    if (this.linkOpen) {
      TextInput({ text: this.url, placeholder: 'https://…' }).fontSize(15).height(48).fontColor($r('app.color.ink'))
        .type(InputType.URL).maxLength(8192).onChange((v: string) => this.url = v).onSubmit(() => this.submitLink())
      Text(LOCAL_ADDRESS).fontSize(13).fontColor($r('app.color.sub'))
      Button('核对链接').fontColor(Color.White).backgroundColor($r('app.color.accentFill')).onClick(() => this.submitLink())
    }
    Row() {
      Text('规则搜源').fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Blank()
      Button('管理规则').fontSize(15).padding(0).height(44).fontColor($r('app.color.accent'))
        .backgroundColor(Color.Transparent).onClick(this.config)
    }.width('100%').margin({ top: 4 })
    if (this.rules.some((r: RuleItem) => r.enabled)) {
      TextInput({ text: this.word, placeholder: '要在来源中搜索的片名' }).height(48).fontSize(15)
        .fontColor($r('app.color.ink')).maxLength(100).onChange((word: string) => this.word = word)
      ForEach(this.rules.filter((r: RuleItem) => r.enabled), (r: RuleItem) => {
        this.row($r('sys.symbol.magnifyingglass'), '搜索「' + r.name + '」', r.host || '本地索引', () => this.find(r))
      }, (r: RuleItem) => r.id.toString())
    } else {
      this.row($r('sys.symbol.plus_circle'), '添加或启用规则', '本地 JSON 索引或 Kazumi API 10', this.config)
    }
    if (this.existing) {
      Button('移除本集来源').backgroundColor(Color.Transparent).fontColor($r('app.color.bad')).fontSize(15)
        .onClick(this.removeSource)
    }
  }

  build() {
    Column() {
      Row({ space: 12 }) {
        IconButton($r('sys.symbol.xmark'), '关闭', $r('app.color.ink'), $r('app.color.soft'), this.back)
        Column({ space: 3 }) {
          Text('选择视频源').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          Text(this.title + '  ·  第 ' + this.n.toString() + ' 集').fontSize(13).fontColor($r('app.color.sub'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        IconButton($r('sys.symbol.gearshape'), '管理规则', $r('app.color.accent'), $r('app.color.soft'), this.config)
      }.width('100%').height(78)
      Scroll() {
        Column({ space: 13 }) {
          if (this.failure) {
            Notice(this.failure, this.selected ? '重试' : '关闭', () => {
              if (this.selected) {
                this.find(this.selected)
              } else {
                this.failure = ''
              }
            })
          }
          if (this.result.length > 0) {
            this.confirmChoice()
          } else if (this.busy) {
            LoadingProgress().width(36).height(36).color($r('app.color.accent')).alignSelf(ItemAlign.Center)
            Button('取消').fontColor($r('app.color.accent')).backgroundColor($r('app.color.soft')).onClick(() => {
              this.request()
              this.busy = false
              this.matches = []
            })
          } else if (this.clips.length || this.matches.length) {
            Button('返回来源列表').fontColor($r('app.color.accent')).backgroundColor($r('app.color.pale'))
              .onClick(() => {
                if (this.clips.length && this.matches.length > 1) {
                  this.clips = []
                } else {
                  this.matches = []
                  this.clips = []
                  this.selected = undefined
                  this.failure = ''
                }
              })
            if (this.clips.length) {
              this.line()
            } else {
              ForEach(this.matches, (h: Hit) => {
                this.row($r('sys.symbol.film'), h.title, this.selected?.name ?? '', () => this.expandHit(h))
              }, (h: Hit, i: number) => i.toString() + h.key)
            }
          } else {
            this.actions()
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 12, bottom: 60 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').constraintSize({ maxWidth: 700 }).padding({ left: 19, right: 19 })
  }
}
