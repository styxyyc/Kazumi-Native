import { Show, Entry as LibraryEntry, Library, emptyLibrary, entryFor, historyOf, lastWatch, timeText, fraction } from '../core/Model'
import { Feed, onDay, todayId, blankFeed } from '../core/Catalog'
import { Discovery } from '../core/Discovery'
import { Network } from '../platform/Network'
import { Art, Meta, Poster, gutter, tileWidth, columnCount } from './Artwork'
import { Icon, IconButton, Notice, Pill, Empty } from './Common'

class PosterRows implements IDataSource {
  private listeners: DataChangeListener[] = []
  private rows: Show[][] = []
  totalCount(): number {
    return this.rows.length
  }
  getData(index: number): Show[] {
    return this.rows[index]
  }
  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.push(listener)
  }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((l: DataChangeListener) => l !== listener)
  }
  replace(items: Show[], count: number): void {
    this.rows = []
    for (let i = 0; i < items.length; i += count) {
      this.rows.push(items.slice(i, i + count))
    }
    this.listeners.forEach((l: DataChangeListener) => l.onDataReloaded())
  }
}

@Component
export struct Home {
  @Prop @Watch('toTop') jump: number = 0
  private scroller: Scroller = new Scroller()
  @State private heroVisible: boolean = true

  private toTop(): void {
    this.scroller.scrollToIndex(0, false, ScrollAlign.START)
  }

  @Prop @Watch('syncRows') viewport: number = 400
  @Prop @Watch('feedChanged') feed: Feed = blankFeed()
  @Prop library: Library = emptyLibrary()
  @Prop @Watch('onLoadEnd') loading: boolean = false
  @Prop warning: string = ''
  @State private at: number = 0
  @State private pulling: boolean = false

  private channels: Discovery[] = [new Discovery(), new Discovery(), new Discovery()]
  private clients: Network[] = [new Network(), new Network(), new Network()]
  private rows: PosterRows = new PosterRows()
  @State private mode: number = 0
  @State private fetching: boolean = false
  @State private error: boolean = false
  @State private ended: boolean = false
  private revision: number = 0

  aboutToAppear(): void {
    this.reset()
  }

  aboutToDisappear(): void {
    this.revision++
    this.clients.forEach((client: Network) => client.cancel())
  }

  private snapshot: string = ''

  private feedKey(): string {
    return this.feed.trending.concat(this.feed.ranked).map((s: Show) => s.id.toString()).join(',')
  }

  private feedChanged(): void {
    if (!this.loading && this.feedKey() !== this.snapshot) {
      this.reset()
    }
  }

  private reset(): void {
    this.snapshot = this.feedKey()
    this.revision++
    this.clients.forEach((client: Network) => client.cancel())
    this.channels[0].reset(this.feed.trending.slice(6), this.feed.trending.length ? 24 : 0, this.featured())
    this.channels[1].reset([], 0)
    this.channels[2].reset(this.feed.ranked, this.feed.ranked.length ? 24 : 0)
    this.syncRows()
    if (this.mode === 1 && !this.loading) {
      this.next()
    }
  }

  private syncRows(): void {
    const channel = this.channels[this.mode]
    this.fetching = channel.busy
    this.ended = channel.cursor < 0
    this.error = channel.error
    this.rows.replace(channel.items, columnCount(this.viewport))
  }

  private select(index: number): void {
    if (index === this.mode) {
      return
    }
    this.mode = index
    this.syncRows()
    if (this.rows.totalCount() === 0) {
      this.next(true)
    }
  }

  private async next(retry: boolean = false): Promise<void> {
    const index = this.mode
    const channel = this.channels[index]
    if (this.loading || channel.busy || channel.cursor < 0 || (channel.error && !retry)) {
      return
    }
    const stamp = this.revision
    this.fetching = true
    this.error = false
    await channel.load(this.clients[index], index, retry)
    if (stamp === this.revision && index === this.mode) {
      this.syncRows()
    }
  }

  private followed(): Show[] {
    return this.library.entries.filter((item: LibraryEntry) => item.following)
      .map((item: LibraryEntry) => item.show)
  }

  @Builder
  private exploreTabs() {
    Row({ space: 3 }) {
      ForEach(['热门动画', '近期新番', '高分佳作'], (name: string, i: number) => {
        Button(name).type(ButtonType.Capsule).layoutWeight(1).height(38).fontSize(15)
          .fontWeight(this.mode === i ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.mode === i ? $r('app.color.accent') : $r('app.color.ink'))
          .backgroundColor(this.mode === i ? $r('app.color.paper') : Color.Transparent)
          .onClick(() => this.select(i))
      }, (name: string) => name + this.mode.toString())
    }.padding(4).backgroundColor($r('app.color.soft')).borderRadius(24).width('100%')
      .margin({ top: 18, bottom: 16 })
  }

  @Builder
  private posterRow(items: Show[]) {
    Row({ space: 12 }) {
      ForEach(items, (item: Show) => {
        Column({ space: 3 }) {
          Poster(item, tileWidth(this.viewport), this.open)
          if (this.mode === 1 && item.premiere) {
            Text(item.premiere + ' 开播').fontSize(12).maxLines(1).fontColor($r('app.color.sub'))
          }
        }.width(tileWidth(this.viewport)).alignItems(HorizontalAlign.Start)
      }, (s: Show) => s.id.toString() + '-' + this.viewport.toString())
    }.width('100%').alignItems(VerticalAlign.Top).padding({ bottom: 14 })
  }

  private onLoadEnd(): void {
    if (!this.loading) {
      this.pulling = false
      this.reset()
    }
  }
  open: (item: Show) => void = () => {}
  playShow: (item: Show) => void = () => {}
  follow: (item: Show) => void = () => {}
  more: (title: string, items: Show[]) => void = () => {}
  history: () => void = () => {}
  refresh: () => void = () => {}
  private slides: SwiperController = new SwiperController()

  private featured(): Show[] {
    if (this.feed.trending.length) {
      return this.feed.trending.slice(0, 6)
    }
    const today = onDay(this.feed, todayId())
    return (today.length ? today : this.feed.ranked).slice(0, 6)
  }

  private heroHeight(): number {
    return this.viewport < 600 ? Math.max(280, (this.viewport - 36) * 0.91) : Math.min(435, Math.max(284, this.viewport * 0.32))
  }

  @Builder
  private heading(title: string, action: () => void) {
    Row({ space: 6 }) {
      Text(title).fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Icon($r('sys.symbol.chevron_right'), 15, $r('app.color.dim'))
    }.height(48).alignSelf(ItemAlign.Start).onClick(action)
  }

  @Builder
  private lead(show: Show) {
    Stack({ alignContent: Alignment.BottomStart }) {
      Art({ item: show, wide: true, portrait: this.viewport < 680 })
      Column().width('100%').height('100%')
        .linearGradient({ angle: 180, colors: [['#00000000', 0.15], ['#33000000', 0.41], ['#E5000000', 1]] })
      if (this.viewport >= 680) {
        Column().width('100%').height('100%')
          .linearGradient({ angle: 90, colors: [['#D6171921', 0], ['#80171921', 0.35], ['#00171921', 0.76]] })
      }
      Column({ space: 10 }) {
        Text(show.title).fontSize(this.viewport < 600 ? 25 : 29).fontWeight(FontWeight.Bold)
          .fontColor(Color.White).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Meta(show)
        if (this.viewport >= 680 && show.summary.length > 0) {
          Text(show.summary).fontColor('#DCFFFFFF').fontSize(15).lineHeight(22)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Row({ space: 12 }) {
          Pill($r('sys.symbol.play_fill'), lastWatch(entryFor(this.library, show.id), true) ? '继续观看' : '播放',
            Color.White, Color.Black, () => this.playShow(show))
          IconButton(entryFor(this.library, show.id)?.following ? $r('sys.symbol.checkmark') : $r('sys.symbol.plus'),
            entryFor(this.library, show.id)?.following ? '取消追番' : '追番',
            Color.White, '#50FFFFFF', () => this.follow(show))
        }.margin({ top: 4 })
      }
      .width(this.viewport >= 680 ? '54%' : '100%').alignItems(HorizontalAlign.Start)
      .padding({ bottom: this.viewport >= 680 ? 44 : 34, left: this.viewport >= 680 ? 34 : 20, right: 15 })
    }
    .width('100%').height('100%').onClick(() => this.open(show))
  }

  @Builder
  private covers() {
    Stack({ alignContent: Alignment.Bottom }) {
      Swiper(this.slides) {
        ForEach(this.featured(), (show: Show) => {
          this.lead(show)
        }, (item: Show) => item.id.toString() + '-' + item.summary.length.toString() + '-' +
          String(entryFor(this.library, item.id)?.following) + '-' + this.viewport.toString())
      }
      .width('100%').height('100%').indicator(false).loop(this.featured().length > 1)
      .autoPlay(this.heroVisible && this.featured().length > 1).interval(8000).duration(380).cachedCount(1)
      .onChange((i: number) => this.at = i)
      if (this.featured().length > 1) {
        Row({ space: 6 }) {
          ForEach(this.featured(), (item: Show, i: number) => {
            Row().width(i === this.at ? 16 : 5).height(5).borderRadius(3)
              .backgroundColor(i === this.at ? Color.White : '#85FFFFFF')
          }, (item: Show) => item.id.toString())
        }.margin({ bottom: 14 }).hitTestBehavior(HitTestMode.None)
      }
    }.height(this.heroHeight()).width('100%').borderRadius(24).clip(true)
  }

  private shelfItems(index: number): Show[] {
    if (index === 0) {
      return onDay(this.feed, todayId())
    }
    return this.followed()
  }

  @Builder
  private shelf(title: string, index: number) {
    if (this.shelfItems(index).length > 0) {
      Column() {
        this.heading(title, () => this.more(title, this.shelfItems(index)))
        List({ space: 12 }) {
          ForEach(this.shelfItems(index).slice(0, 14), (item: Show) => {
            ListItem() {
              Poster(item, tileWidth(this.viewport), this.open)
            }
          }, (s: Show) => s.id.toString() + '-' + this.viewport.toString())
        }
        .width('100%').height(tileWidth(this.viewport) * 1.42 + 48)
        .listDirection(Axis.Horizontal).scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
      }.width('100%').alignItems(HorizontalAlign.Start).margin({ top: 10 })
    }
  }

  @Builder
  private resume(item: LibraryEntry) {
    Row({ space: 12 }) {
      Stack() {
        Art({ item: item.show })
      }.width(62).height(88).clip(true).borderRadius(10)
      Column({ space: 7 }) {
        Text(item.show.title).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('第 ' + (lastWatch(item, true)?.number ?? 1).toString() + ' 集  ·  ' +
          timeText(lastWatch(item, true)?.position ?? 0)).fontSize(13).fontColor($r('app.color.sub'))
        Progress({ value: fraction(lastWatch(item, true)), total: 100, type: ProgressType.Linear })
          .style({ strokeWidth: 4 }).color($r('app.color.accentFill')).width('100%')
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      IconButton($r('sys.symbol.play_fill'), '续播', Color.White, $r('app.color.accentFill'), () => this.playShow(item.show))
    }
    .padding({ left: 9, top: 9, bottom: 9, right: 13 }).backgroundColor($r('app.color.soft')).borderRadius(18)
    .width(Math.min(365, this.viewport - 2 * gutter(this.viewport)))
    .onClick(() => this.open(item.show))
  }

  build() {
    Refresh({ refreshing: $$this.pulling }) {
      List({ scroller: this.scroller }) {
        ListItem() {
        Column() {
          if (this.warning) {
            Notice(this.warning, '刷新', this.refresh)
          }
          if (historyOf(this.library, true).length > 0) {
            this.heading('继续观看', this.history)
            List({ space: 12 }) {
              ForEach(historyOf(this.library, true).slice(0, 12), (item: LibraryEntry) => {
                ListItem() {
                  this.resume(item)
                }
              }, (entry: LibraryEntry) => entry.show.id.toString() + '-' + lastWatch(entry, true)?.updated.toString())
            }.listDirection(Axis.Horizontal).height(106).width('100%').scrollBar(BarState.Off).margin({ bottom: 20 })
          }
          if (this.featured().length > 0) {
            this.covers()
          } else if (!this.loading) {
            Empty($r('sys.symbol.film'), '暂时没有在线片目', '联网刷新，或从右上角添加自己的视频。已有收藏和历史仍在媒体库。')
          } else {
            Column({ space: 12 }) {
              LoadingProgress().width(36).height(36).color($r('app.color.accent'))
              Text('正在获取番剧…').fontSize(14).fontColor($r('app.color.sub'))
            }.width('100%').height(this.heroHeight()).justifyContent(FlexAlign.Center)
            .backgroundColor($r('app.color.soft')).borderRadius(24)
          }
          this.shelf('今日放送', 0)
          this.shelf('正在追番', 1)
          this.exploreTabs()
        }
        .width('100%').alignItems(HorizontalAlign.Start)
        }
        LazyForEach(this.rows, (items: Show[]) => {
          ListItem() {
            this.posterRow(items)
          }
        }, (items: Show[]) => this.mode.toString() + '-' + items[0].id.toString() + '-' +
          items.length.toString() + '-' + this.viewport.toString() + '-' + this.revision.toString())
        ListItem() {
          Row() {
            if (this.fetching || this.loading) {
              LoadingProgress().width(26).height(26).color($r('app.color.accent'))
            } else if (this.ended) {
              Text('已浏览完本栏').fontSize(14).fontColor($r('app.color.sub'))
            } else {
              Button(this.error ? '加载失败，点此重试' : '继续加载').fontColor($r('app.color.accent'))
                .backgroundColor(Color.Transparent).onClick(() => this.next(true))
            }
          }.width('100%').justifyContent(FlexAlign.Center).padding({ bottom: this.viewport >= 720 ? 40 : 104 })
        }
      }.width('100%').height('100%').scrollBar(BarState.Off).cachedCount(2)
      .padding({ left: gutter(this.viewport), right: gutter(this.viewport) })
      .onScrollIndex((first: number, last: number) => {
        this.heroVisible = first === 0
        if (last > 0 && last >= this.rows.totalCount() - 1 && this.rows.totalCount() > 0) {
          this.next()
        }
      })
    }.height('100%').width('100%').onRefreshing(() => this.refresh())
  }
}
