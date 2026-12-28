import { common } from '@kit.AbilityKit'
import { RuleItem } from '../core/Model'
import { Source, ruleBody } from '../core/Sources'
import { inspectRepository, RulePreview } from '../core/Repository'
import { Network } from '../platform/Network'
import { pickFile, readConfig } from '../platform/Store'
import { Icon, IconButton, Notice, Pill } from './Common'

@Component
export struct Rules {
  @Prop rules: RuleItem[] = []
  @Prop automatic: boolean = true
  @Prop autoNext: boolean = true
  setNext: (on: boolean) => void = () => {}
  @State private text: string = ''
  @State private failure: string = ''
  @State private candidate: RuleItem | undefined = undefined
  @State private importing: boolean = false
  @State private scanning: boolean = false
  @State private status: string = ''
  @State private available: RulePreview[] = []
  private repo: Network = new Network()
  private revision: number = 0
  back: () => void = () => {}
  setAuto: (auto: boolean) => void = () => {}
  setEnabled: (id: number, enabled: boolean) => void = () => {}
  addRule: (item: RuleItem) => void = () => {}
  removeRule: (id: number) => void = () => {}

  aboutToDisappear(): void {
    this.revision++
    this.repo.cancel()
  }

  private stopScan(): void {
    this.revision++
    this.repo.cancel()
    this.scanning = false
    this.status = ''
  }

  private async scan(): Promise<void> {
    const revision = ++this.revision
    this.scanning = true
    this.status = '正在读取 GitHub 上的 KazumiRules…'
    this.available = []
    try {
      const result = await inspectRepository(this.repo, () => revision === this.revision,
        (done: number, total: number) => { this.status = '检查兼容性  ' + done.toString() + ' / ' + total.toString() })
      if (revision !== this.revision) {
        return
      }
      this.available = result.available
      this.status = '检查 ' + result.checked.toString() + ' 条，支持 ' + result.available.length.toString() + ' 条。' +
        (result.failed > 0 ? result.failed.toString() + ' 条读取失败。' : '') + '只检查格式，网页规则仅取分集直链。'
    } catch (_) {
      if (revision === this.revision) {
        this.status = '无法读取规则仓库，请重试或从设备导入 JSON。'
      }
    } finally {
      if (revision === this.revision) {
        this.scanning = false
      }
    }
  }

  private check(): void {
    this.failure = ''
    this.candidate = undefined
    try {
      const body = ruleBody(this.text)
      const parser = new Source(body)
      if (this.rules.some((r: RuleItem) => r.name === parser.name)) {
        this.failure = '已有同名规则。请检查名称后重试。'
        return
      }
      const rule: RuleItem = { name: parser.name, id: Date.now(), body: body, host: parser.host, enabled: false }
      this.candidate = rule
    } catch (e) {
      this.failure = (e as Error).message || '读取失败，请检查 JSON 格式。'
    }
  }

  private async importFile(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
      const uri = await pickFile(ctx, true)
      if (uri) {
        this.importing = true
        this.text = readConfig(uri)
        this.check()
      }
    } catch (_) {
      this.failure = '未能读取规则，请选择不超过 256 KiB 的 JSON 文件。'
    }
  }

  @Builder
  private ruleRow(item: RuleItem) {
    Row({ space: 8 }) {
      Column({ space: 5 }) {
        Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink')).maxLines(2)
        Text(item.host || '本地索引').fontSize(13).fontColor($r('app.color.sub'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: item.enabled }).selectedColor($r('app.color.accentFill'))
        .accessibilityText('启用' + item.name).onChange((value: boolean) => this.setEnabled(item.id, value))
      IconButton($r('sys.symbol.trash'), '移除规则', $r('app.color.dim'), Color.Transparent, () => this.removeRule(item.id))
    }.width('100%').padding({ top: 13, bottom: 13, left: 16, right: 6 })
    .backgroundColor($r('app.color.soft')).borderRadius(18)
  }

  @Builder
  private repository() {
    Column({ space: 8 }) {
      Row({ space: 12 }) {
        if (this.scanning) {
          LoadingProgress().width(21).height(21).color($r('app.color.accent'))
        } else {
          Icon($r('sys.symbol.link'), 21, $r('app.color.accent'))
        }
        Column({ space: 4 }) {
          Text('从规则仓库添加').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(this.status || '手动读取 GitHub 上的 KazumiRules，筛选可导入的规则。')
            .fontSize(13).lineHeight(19).fontColor($r('app.color.sub'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button(this.scanning ? '取消' : (this.status ? '刷新' : '读取')).height(40).fontSize(14)
          .fontColor($r('app.color.accent')).backgroundColor($r('app.color.paper'))
          .onClick(() => {
            if (this.scanning) {
              this.stopScan()
            } else {
              this.scan()
            }
          })
      }.width('100%')
      ForEach(this.available, (preview: RulePreview) => {
        Divider().color($r('app.color.hair'))
        Row({ space: 12 }) {
          Column({ space: 3 }) {
            Text(preview.name + '  ' + preview.version).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink'))
            Text(preview.host).fontSize(13).fontColor($r('app.color.sub'))
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          if (this.rules.some((rule: RuleItem) => rule.name === preview.name)) {
            Text('已导入').fontSize(14).fontColor($r('app.color.sub'))
          } else {
            Button('查看').height(40).fontSize(14).fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.paper')).onClick(() => {
                this.importing = true
                this.text = preview.body
                this.check()
              })
          }
        }.width('100%')
      }, (preview: RulePreview) => preview.name + preview.version + this.rules.length.toString())
    }.width('100%').padding(16).borderRadius(18).backgroundColor($r('app.color.soft'))
  }

  build() {
    Column() {
      Row() {
        IconButton($r('sys.symbol.chevron_left'), '返回', $r('app.color.ink'), $r('app.color.soft'), this.back)
        Blank()
        Text('播放与视频源').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        IconButton($r('sys.symbol.plus'), '添加规则', $r('app.color.accent'), $r('app.color.soft'),
          () => this.importing = !this.importing)
      }.width('100%').height(70)
      Scroll() {
        Column({ space: 16 }) {
          Row({ space: 12 }) {
            Icon($r('sys.symbol.forward_end_fill'), 20, $r('app.color.accent'))
            Column({ space: 4 }) {
              Text('自动播放下一集').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
              Text('下一集未配源时按自动匹配设置查找').fontSize(13).fontColor($r('app.color.sub'))
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Toggle({ type: ToggleType.Switch, isOn: this.autoNext }).selectedColor($r('app.color.accentFill'))
              .onChange(this.setNext)
          }.width('100%').padding(16).borderRadius(18).backgroundColor($r('app.color.soft'))
          Row({ space: 12 }) {
            Icon($r('sys.symbol.magnifyingglass'), 21, $r('app.color.accent'))
            Text('播放时自动匹配视频源').fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.automatic }).selectedColor($r('app.color.accentFill'))
              .onChange((v: boolean) => this.setAuto(v))
          }.width('100%').padding(16).borderRadius(18).backgroundColor($r('app.color.soft'))
          Text('公开作品未配源时，按片名或原名查找。首次起播失败最多再试两个已启用来源。规则视频卡住 5 秒会尝试按进度换源。关闭此项可停用自动换源。')
            .fontSize(14).lineHeight(21).fontColor($r('app.color.sub'))
          ForEach(this.rules, (rule: RuleItem) => {
            this.ruleRow(rule)
          }, (rule: RuleItem) => rule.id.toString() + String(rule.enabled))
          Row() {
            Text('添加来源').fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
            Blank()
            IconButton($r('sys.symbol.folder'), '选择 JSON 文件', $r('app.color.accent'), $r('app.color.pale'),
              () => this.importFile())
          }.width('100%').margin({ top: 6 })
          this.repository()
          if (this.importing || this.rules.length === 0) {
            TextArea({ text: this.text, placeholder: '粘贴 JSON 规则或 MacCMS 视频接口地址' })
              .backgroundColor($r('app.color.soft')).height(148).width('100%').fontSize(14)
              .fontColor($r('app.color.ink')).borderRadius(18).padding(15).maxLength(262144)
              .onChange((v: string) => {
                if (this.text !== v) {
                  this.text = v
                  this.candidate = undefined
                  this.failure = ''
                }
              })
            if (this.candidate) {
              Text(this.candidate.name + '  ·  ' + (this.candidate.host || '本地索引') + '\n导入后默认停用，请核对来源再手动启用。')
                .fontSize(15).fontColor($r('app.color.ink')).lineHeight(23)
              Pill($r('sys.symbol.checkmark'), '确认导入', $r('app.color.accentFill'), Color.White, () => {
                if (this.candidate) {
                  this.addRule(this.candidate)
                  this.text = ''
                  this.candidate = undefined
                  this.importing = false
                }
              })
            } else {
              Pill($r('sys.symbol.checkmark_circle'), '检查规则', $r('app.color.accentFill'), Color.White, () => this.check())
            }
          } else {
            Pill($r('sys.symbol.plus'), '粘贴规则', $r('app.color.pale'), $r('app.color.accent'),
              () => this.importing = true)
          }
          if (this.failure) {
            Notice(this.failure, '关闭', () => this.failure = '')
          }
          Text('支持 MacCMS JSON 接口、本地 JSON 索引和部分 Kazumi API 9/10 规则（同站 HTTPS GET、JSON 分集、媒体直链）。不执行网页脚本，不提供登录或 DRM 解析。请只导入有权使用的可信来源，避免输入令牌和密码。')
            .fontSize(14).fontColor($r('app.color.sub')).lineHeight(22)
          Divider().color($r('app.color.hair')).margin({ top: 12 })
          Text('Kazumi Native  ·  HarmonyOS 0.1.2').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          Text('© 2026 Kazumi Native 贡献者。独立开发的非官方版本，按 GPL v3 分发，不提供担保。资料来自 Bangumi，横幅来自 AniList。\n\ngithub.com/styxyyc/Kazumi-Native')
            .fontSize(13).lineHeight(20).fontColor($r('app.color.sub')).copyOption(CopyOptions.LocalDevice)
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 12, bottom: 60 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }
    .width('100%').constraintSize({ maxWidth: 700 }).height('100%').padding({ left: 19, right: 19 })
  }
}
