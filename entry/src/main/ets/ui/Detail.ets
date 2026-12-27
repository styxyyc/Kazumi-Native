import { Show, blankShow, Episode, Entry as LibraryRow, progress, fraction, timeText, bindingAt,
  countOf, episodePage, suggested } from '../core/Model'
import { Icon, IconButton, Notice } from './Common'
import { Art, Meta, gutter } from './Artwork'

@Component
export struct Detail {
  @Prop viewport: number = 400
  @Prop item: Show = blankShow()
  @Prop entry: LibraryRow | undefined = undefined
  @Prop chapters: Episode[] = []
  @Prop busy: boolean = false
  @Prop warning: string = ''
  @State private expanded: boolean = false
  @State private grid: boolean = false
  @State private reverse: boolean = false
  @State private page: number = 0
  @State private scrolled: boolean = false
  private scrollView: Scroller = new Scroller()
  private ranges: ListScroller = new ListScroller()
  back: () => void = () => {}
  like: () => void = () => {}
  follow: () => void = () => {}
  playShow: (n: number) => void = () => {}
  choose: (n: number) => void = () => {}
  retry: () => void = () => {}

  aboutToAppear(): void {
    this.page = Math.floor((this.target() - 1) / 24)
  }

  private total(): number {
    return countOf(this.item, this.entry, this.chapters)
  }

  private target(): number {
    return suggested(this.entry, this.total())
  }

  private rangeIndexes(): number[] {
    const out: number[] = []
    for (let i = 0; i < this.total(); i += 24) {
      out.push(i / 24)
    }
    return out
  }

  private rangeLabel(i: number): string {
    const lo = this.reverse ? this.total() - i * 24 : i * 24 + 1
    const hi = this.reverse ? Math.max(1, lo - 23) : Math.min(lo + 23, this.total())
    return lo === hi ? lo.toString() : lo.toString() + ' – ' + hi.toString()
  }

  private playLabel(): string {
    const n = this.target()
    const w = progress(this.entry, n)
    const state = w && !w.finished && w.position > 0 ? '续看' : (w?.finished ? '重播' : '播放')
    return this.total() === 1 ? state : state + '第 ' + n.toString() + ' 集'
  }

  private info(ep: Episode): string {
    const w = progress(this.entry, ep.number)
    const parts: string[] = []
    if (ep.label !== ep.number.toString()) {
      parts.push('目录 ' + ep.label)
    }
    if (w) {
      parts.push(w.finished ? '已看完' : '看到 ' + timeText(w.position))
    } else if (ep.date && ep.date !== '0000-00-00') {
      parts.push(ep.date)
    }
    const binding = bindingAt(this.entry, ep.number)
    if (binding) {
      parts.push(binding.kind === 'file' ? '本地视频' : binding.name)
    }
    return parts.join('  ·  ')
  }

  @Builder
  private cover() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Art({ item: this.item, wide: true, portrait: this.viewport < 720 })
      Column().width('100%').height('100%')
        .linearGradient({ angle: this.viewport >= 720 ? 88 : 180,
          colors: [['#78101922', 0], ['#46121E2C', 0.3], ['#92101822', 0.82], ['#A6101624', 1]] })
      if (this.viewport >= 720) {
        Column().width('100%').height('100%')
          .linearGradient({ angle: 90, colors: [['#C411161B', 0], ['#9711161B', 0.26], ['#0011161B', 0.85]] })
      }
      Column().height(119).width('100%')
        .linearGradient({ angle: 180, colors: [['#00101921', 0], ['#6411171F', 0.34], [$r('app.color.paper'), 1]] })
      Row({ space: this.viewport >= 720 ? 22 : 14 }) {
        Stack() {
          Art({ item: this.item })
        }.height(this.viewport >= 720 ? 180 : 120).width(this.viewport >= 720 ? 126 : 84)
        .borderRadius(12).clip(true).shadow({ radius: 14, color: '#30000000', offsetY: 4 })
        Column({ space: 8 }) {
          Text(this.item.title).fontSize(this.viewport >= 720 ? 29 : 22).lineHeight(this.viewport >= 720 ? 36 : 28)
            .fontWeight(FontWeight.Bold).fontColor(Color.White).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.item.original && this.item.original !== this.item.title) {
            Text(this.item.original).fontSize(14).fontColor('#DCFFFFFF')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Meta(this.item)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start).padding({ bottom: 3 })
      }.width('100%').alignItems(VerticalAlign.Bottom).padding({ left: gutter(this.viewport),
        right: gutter(this.viewport), bottom: 62 })
    }.width('100%').height(this.viewport >= 720 ? 340 : 306)
  }

  @Builder
  private primary() {
    Row({ space: 11 }) {
      Button({ type: ButtonType.Capsule }) {
        Row({ space: 7 }) {
          Icon($r('sys.symbol.play_fill'), 17, $r('app.color.paper'))
          Text(this.playLabel()).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.paper')).maxLines(1)
        }
      }
      .height(48).layoutWeight(1).backgroundColor($r('app.color.ink')).onClick(() => this.playShow(this.target()))
      Button({ type: ButtonType.Capsule }) {
        Row({ space: 4 }) {
          SymbolGlyph(this.entry?.following ? $r('sys.symbol.checkmark') : $r('sys.symbol.plus'))
            .fontSize(16).fontColor([$r('app.color.ink')])
          Text(this.entry?.following ? '已追番' : '追番').fontSize(15).fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium)
        }.padding({ left: 14, right: 14 })
      }.height(48).backgroundColor($r('app.color.soft')).onClick(this.follow)
      IconButton($r('sys.symbol.rectangle_stack'), '选择视频源', $r('app.color.ink'), $r('app.color.soft'),
        () => this.choose(this.target()))
    }
    .width('100%').constraintSize({ maxWidth: 540 }).margin({ top: -19, bottom: 21 })
  }

  @Builder
  private chapterRow(ep: Episode) {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(ep.number.toString()).fontSize(ep.number < 100 ? 17 : 14).fontWeight(FontWeight.Bold)
          .fontColor(this.target() === ep.number ? Color.White : $r('app.color.ink'))
        if (progress(this.entry, ep.number)) {
          Progress({ value: fraction(progress(this.entry, ep.number)), total: 100, type: ProgressType.Linear })
            .width('75%').color(this.target() === ep.number ? Color.White : $r('app.color.accentFill'))
            .style({ strokeWidth: 3 })
        }
      }
      .width(46).height(46).justifyContent(FlexAlign.Center).borderRadius(13)
      .backgroundColor(this.target() === ep.number ? $r('app.color.accentFill') : $r('app.color.soft'))
      Column({ space: 3 }) {
        Text(ep.name || '第 ' + ep.number.toString() + ' 集').fontSize(15).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (ep.summary) {
          Text(ep.summary).fontSize(13).lineHeight(18).fontColor($r('app.color.sub'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.info(ep)) {
          Text(this.info(ep)).fontSize(12).fontColor($r('app.color.dim')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button('•••').fontSize(11).fontColor($r('app.color.accent')).padding(0)
        .backgroundColor(Color.Transparent).width(44).height(44)
        .accessibilityText('为第 ' + ep.number.toString() + ' 集选源').onClick(() => this.choose(ep.number))
    }
    .width('100%').height(ep.summary || this.viewport >= 720 ? 100 : 76)
    .border({ width: { bottom: 0.5 }, color: $r('app.color.hair') }).onClick(() => this.playShow(ep.number))
  }

  @Builder
  private listHeader() {
    Row() {
      Text('剧集').fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Text(this.total().toString()).fontSize(16).fontColor($r('app.color.dim')).margin({ left: 9 })
      if (this.busy) {
        LoadingProgress().width(17).height(17).margin({ left: 8 }).color($r('app.color.dim'))
      }
      Blank()
      Row({ space: 5 }) {
        Text('选择视频源').fontSize(15).fontColor($r('app.color.accent')).fontWeight(FontWeight.Medium)
        Icon($r('sys.symbol.chevron_down'), 13, $r('app.color.accent'))
      }.height(44).onClick(() => this.choose(this.target()))
    }.width('100%').margin({ top: 15 })
    Row({ space: 5 }) {
      List({ space: 8, scroller: this.ranges }) {
        ForEach(this.rangeIndexes(), (n: number) => {
          ListItem() {
            Button(this.rangeLabel(n)).type(ButtonType.Capsule).fontSize(14).height(37)
              .backgroundColor(n === this.page ? $r('app.color.pale') : Color.Transparent)
              .fontColor(n === this.page ? $r('app.color.accent') : $r('app.color.sub'))
              .onClick(() => this.page = n)
          }
        }, (n: number) => n.toString() + '-' + this.rangeLabel(n))
      }.listDirection(Axis.Horizontal).height(46).layoutWeight(1).scrollBar(BarState.Off)
      .onAppear(() => {
        if (this.page > 0) {
          this.ranges.scrollToIndex(this.page)
        }
      })
      Row({ space: 5 }) {
        SymbolGlyph(this.reverse ? $r('sys.symbol.arrow_up') : $r('sys.symbol.arrow_down'))
          .fontSize(14).fontColor([$r('app.color.accent')])
        Text(this.reverse ? '正序' : '倒序').fontSize(14).fontColor($r('app.color.accent'))
      }.height(44).padding({ left: 8, right: 8 }).onClick(() => {
        this.reverse = !this.reverse
        this.page = 0
        this.ranges.scrollToIndex(0)
      })
      if (this.grid) {
        IconButton($r('sys.symbol.list_bullet'), '列表选集', $r('app.color.accent'), $r('app.color.soft'), () => this.grid = false)
      } else {
        IconButton($r('sys.symbol.square_grid_2x2'), '数字选集', $r('app.color.accent'), $r('app.color.soft'), () => this.grid = true)
      }
    }.width('100%').margin({ top: 9, bottom: 6 })
  }

  @Builder
  private chapterList() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Start }) {
      ForEach(episodePage(this.chapters, this.total(), Math.min(this.page, this.rangeIndexes().length - 1), this.reverse),
        (episode: Episode, idx: number) => {
          if (this.grid) {
            Column() {
              Button(episode.number.toString()).type(ButtonType.Normal).borderRadius(13).height(46).width('100%')
                .fontSize(16).fontWeight(FontWeight.Medium)
                .backgroundColor(this.target() === episode.number ? $r('app.color.accentFill') : $r('app.color.soft'))
                .fontColor(this.target() === episode.number ? Color.White : $r('app.color.ink'))
                .onClick(() => this.playShow(episode.number))
            }.width(this.viewport >= 720 ? '12.5%' : '20%').padding(4)
          } else {
            Column() {
              this.chapterRow(episode)
            }.width(this.viewport >= 720 ? '50%' : '100%')
            .padding({ left: this.viewport >= 720 && idx % 2 === 1 ? 15 : 0,
              right: this.viewport >= 720 && idx % 2 === 0 ? 15 : 0 })
          }
        }, (ep: Episode) => ep.number.toString() + '-' + ep.name + '-' + this.info(ep) + '-' +
          this.target().toString() + '-' + String(this.grid) + '-' + String(this.reverse))
    }.width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Scroll(this.scrollView) {
        Column() {
          this.cover()
          Column() {
            this.primary()
            if (this.item.summary) {
              Text(this.item.summary).fontSize(16).lineHeight(24).fontColor($r('app.color.ink'))
                .maxLines(this.expanded ? 220 : 3).textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 810 })
              if (this.item.summary.length > 68 || this.item.summary.includes('\n')) {
                Text(this.expanded ? '收起简介' : '展开简介').fontColor($r('app.color.accent')).fontSize(14)
                  .height(34).fontWeight(FontWeight.Medium).onClick(() => this.expanded = !this.expanded)
              }
            }
            if (this.warning) {
              Notice(this.warning, '重试', this.retry)
            }
            this.listHeader()
            this.chapterList()
          }.width('100%').alignItems(HorizontalAlign.Start)
          .padding({ left: gutter(this.viewport), right: gutter(this.viewport), bottom: this.viewport >= 720 ? 45 : 112 })
        }.width('100%')
      }.width('100%').height('100%').scrollBar(BarState.Off)
      .onDidScroll(() => {
        this.scrolled = this.scrollView.currentOffset().yOffset > 168
      })
      Row() {
        IconButton($r('sys.symbol.chevron_left'), '返回', $r('app.color.ink'), $r('app.color.shade'), this.back)
        Blank()
        if (this.scrolled && this.viewport < 720) {
          Text(this.item.title).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '62%' })
          Blank()
        }
        if (this.entry?.favorite) {
          IconButton($r('sys.symbol.heart_fill'), '取消喜爱', '#EF485D', $r('app.color.shade'), this.like)
        } else {
          IconButton($r('sys.symbol.heart'), '标为喜爱', $r('app.color.ink'), $r('app.color.shade'), this.like)
        }
      }
      .width('100%').height(66).padding({ left: gutter(this.viewport), right: gutter(this.viewport) })
      .backgroundColor(this.scrolled ? $r('app.color.glass') : Color.Transparent)
    }.height('100%').width('100%').backgroundColor($r('app.color.paper'))
  }
}
