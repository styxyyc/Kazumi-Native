import { Library, emptyLibrary, Show, Entry as RowData, historyOf, lastWatch, timeText, fraction,
  localSearch } from '../core/Model'
import { Feed, blankFeed, onDay, todayId } from '../core/Catalog'
import { Icon, IconButton, Notice, Empty } from './Common'
import { Art, Gallery, gutter } from './Artwork'

@Component
struct Segments {
  names: string[] = []
  @Prop current: number = 0
  change: (i: number) => void = () => {}

  build() {
    Row({ space: 3 }) {
      ForEach(this.names, (name: string, i: number) => {
      Button(name).type(ButtonType.Capsule).layoutWeight(1).height(38).fontSize(14)
        .fontColor(this.current === i ? $r('app.color.accent') : $r('app.color.ink'))
        .fontWeight(this.current === i ? FontWeight.Bold : FontWeight.Medium)
        .backgroundColor(this.current === i ? $r('app.color.paper') : Color.Transparent)
        .onClick(() => this.change(i))
    }, (name: string) => name)
  }
  .padding(4).width('100%').constraintSize({ maxWidth: 560 }).backgroundColor($r('app.color.soft')).borderRadius(24)
  }
}

@Component
export struct LibraryView {
  @Prop viewport: number = 400
  @Prop library: Library = emptyLibrary()
  @Link selection: number
  open: (s: Show) => void = () => {}
  resume: (s: Show, n: number) => void = () => {}
  clearEntry: (s: Show) => void = () => {}

  private libraryItems(): Show[] {
    return this.library.entries.filter((e: RowData) => this.selection === 0 ? e.following :
      (this.selection === 1 ? e.favorite : e.bindings.length > 0)).map((e: RowData) => e.show)
  }

  @Builder
  private watchedRow(e: RowData) {
    Row({ space: 13 }) {
      Stack() {
        Art({ item: e.show })
      }.width(69).height(97).borderRadius(10).clip(true)
      Column({ space: 7 }) {
        Text(e.show.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('第 ' + (lastWatch(e)?.number ?? 1).toString() + ' 集    ' + (lastWatch(e)?.finished ? '已看完' :
          timeText(lastWatch(e)?.position ?? 0) + ' / ' + timeText(lastWatch(e)?.duration ?? 0)))
          .fontSize(13).fontColor($r('app.color.sub')).maxLines(1)
        Progress({ value: fraction(lastWatch(e)), total: 100, type: ProgressType.Linear })
          .style({ strokeWidth: 4 }).width('94%').color($r('app.color.accentFill'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      IconButton($r('sys.symbol.play_fill'), '继续播放', $r('app.color.accent'), $r('app.color.pale'),
        () => this.resume(e.show, lastWatch(e)?.number ?? 1))
      IconButton($r('sys.symbol.trash'), '清除此作品的观看历史', $r('app.color.dim'), Color.Transparent, () => this.clearEntry(e.show))
    }.width('100%').padding({ top: 12, bottom: 12 }).onClick(() => this.open(e.show))
  }

  build() {
    Column({ space: 17 }) {
      Segments({ names: ['追番', '喜爱', '已配源', '历史'], current: this.selection, change: (i: number) => this.selection = i })
      if (this.selection === 3) {
        if (historyOf(this.library, false).length === 0) {
          Empty($r('sys.symbol.clock'), '还没有观看记录', '开始播放后，这里会保留每部作品的观看进度。')
        } else {
          List() {
            ForEach(historyOf(this.library, false), (entry: RowData) => {
              ListItem() {
                this.watchedRow(entry)
              }
            }, (e: RowData) => e.show.id.toString() + '-' + lastWatch(e)?.updated.toString())
          }.width('100%').constraintSize({ maxWidth: 760 }).layoutWeight(1).scrollBar(BarState.Off)
          .divider({ strokeWidth: 0.5, color: $r('app.color.hair'), startMargin: 82 })
          .contentEndOffset(this.viewport < 720 ? 110 : 30)
        }
      } else if (this.libraryItems().length === 0) {
        if (this.selection === 0) {
          Empty($r('sys.symbol.square_stack_3d'), '还没有追番', '在首页或详情点「＋」，把想看的作品放到这里。')
        } else if (this.selection === 1) {
          Empty($r('sys.symbol.heart'), '还没有喜欢的作品', '在作品详情轻点爱心，收藏喜欢的番剧。')
        } else {
          Empty($r('sys.symbol.link'), '还没有配置视频源', '从详情选择视频源，或用右上角的「＋」添加文件或网址。')
        }
      } else {
        Scroll() {
          Column() {
            Gallery({ items: this.libraryItems(), viewport: this.viewport, open: this.open })
          }.padding({ bottom: this.viewport < 720 ? 110 : 30 })
        }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
      }
    }
    .width('100%').height('100%').padding({ left: gutter(this.viewport), right: gutter(this.viewport) })
  }
}

@Component
export struct Schedule {
  @Prop viewport: number = 400
  @Prop feed: Feed = blankFeed()
  @Prop loading: boolean = false
  @Link day: number
  open: (item: Show) => void = () => {}
  refresh: () => void = () => {}

  build() {
    Column({ space: 20 }) {
      Row({ space: 5 }) {
        ForEach(['一', '二', '三', '四', '五', '六', '日'], (label: string, index: number) => {
          Button(todayId() === index + 1 ? '今' : label).type(ButtonType.Capsule).height(44).layoutWeight(1)
            .fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.day === index + 1 ? Color.White : $r('app.color.ink'))
            .backgroundColor(this.day === index + 1 ? $r('app.color.accentFill') : $r('app.color.soft'))
            .onClick(() => this.day = index + 1)
        }, (v: string) => v)
      }.width('100%').constraintSize({ maxWidth: 650 })
      if (onDay(this.feed, this.day).length > 0) {
        Scroll() {
          Column() {
            Gallery({ items: onDay(this.feed, this.day), viewport: this.viewport, open: this.open })
          }.padding({ bottom: this.viewport < 720 ? 110 : 30 })
        }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
      } else if (this.loading) {
        LoadingProgress().width(34).height(34).color($r('app.color.accent'))
      } else {
        Notice('暂无当日放送资料。', '重新获取', this.refresh)
      }
    }.width('100%').height('100%').padding({ left: gutter(this.viewport), right: gutter(this.viewport) })
  }
}

@Component
export struct SearchPageView {
  @Prop viewport: number = 400
  @Prop library: Library = emptyLibrary()
  @Prop items: Show[] = []
  @Prop submitted: string = ''
  @Prop busy: boolean = false
  @Prop errorText: string = ''
  @Prop canLoad: boolean = false
  @Link term: string
  @Link scope: number
  submit: (s: string, more: boolean) => void = () => {}
  clearRecents: () => void = () => {}
  open: (s: Show) => void = () => {}

  private searchNow(): void {
    this.getUIContext().getFocusController().clearFocus()
    if (this.scope === 0 && this.term.trim()) {
      this.submit(this.term.trim(), false)
    }
  }

  @Builder
  private recentTerms() {
    if (this.library.recent.length > 0) {
      Row() {
        Text('最近搜索').fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Button('清空').fontSize(14).fontColor($r('app.color.accent')).backgroundColor(Color.Transparent)
          .height(44).onClick(this.clearRecents)
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.library.recent, (word: string) => {
          Button(word).backgroundColor($r('app.color.soft')).fontColor($r('app.color.ink')).fontSize(15)
            .height(40).margin({ bottom: 10, right: 9 }).constraintSize({ maxWidth: '94%' })
            .onClick(() => {
              this.term = word
              this.searchNow()
            })
        }, (word: string) => word)
      }.width('100%')
    } else {
      Empty($r('sys.symbol.magnifyingglass'), '按片名找番', '输入中文名或原名，轻点搜索。切到「本机」可以离线查找媒体库。')
    }
  }

  build() {
    Column({ space: 15 }) {
      Row({ space: 8 }) {
        Search({ value: this.term, placeholder: this.scope === 0 ? '片名、原名或 Bangumi 链接' : '搜索媒体库' })
          .height(48).layoutWeight(1).backgroundColor($r('app.color.soft'))
          .fontColor($r('app.color.ink')).maxLength(100)
          .onChange((v: string) => this.term = v)
          .onSubmit(() => this.searchNow())
        if (this.scope === 0) {
          Button('搜索').fontColor($r('app.color.accent')).backgroundColor(Color.Transparent).fontSize(16)
            .height(44).padding({ left: 8, right: 6 }).onClick(() => this.searchNow())
        }
      }.width('100%').constraintSize({ maxWidth: 750 })
      Segments({ names: ['在线', '本机'], current: this.scope, change: (n: number) => this.scope = n })
      Scroll() {
        Column({ space: 12 }) {
          if (this.scope === 1) {
            if (localSearch(this.library, this.term).length === 0) {
              Empty($r('sys.symbol.rectangle_stack'), '媒体库中没有匹配作品', '换个片名，或切回在线搜索。')
            } else {
              Gallery({ items: localSearch(this.library, this.term), viewport: this.viewport, open: this.open })
            }
          } else if (!this.term.trim() || (!this.submitted && !this.busy)) {
            this.recentTerms()
          } else {
            if (this.errorText) {
              Notice(this.errorText, '重试', () => this.submit(this.submitted, this.items.length > 0))
            }
            if (this.items.length > 0) {
              Row() {
                Text('“' + this.submitted + '” 的搜索结果').fontSize(18).fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.width('100%')
              Gallery({ items: this.items, viewport: this.viewport, open: this.open })
              if (this.canLoad && !this.busy) {
                Button('更多结果').fontColor($r('app.color.accent')).backgroundColor($r('app.color.soft'))
                  .onClick(() => this.submit(this.submitted, true))
              }
            } else if (!this.errorText && !this.busy) {
              Empty($r('sys.symbol.magnifyingglass'), '未找到相关作品', '试试原名或更短的关键词。')
            }
            if (this.busy) {
              LoadingProgress().width(36).height(36).color($r('app.color.accent'))
            }
          }
        }.width('100%').padding({ bottom: this.viewport < 720 ? 108 : 36 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding({ left: gutter(this.viewport), right: gutter(this.viewport) })
  }
}
