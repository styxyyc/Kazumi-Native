import { Show, Entry as LibraryEntry, Library, emptyLibrary, entryFor, historyOf, lastWatch, timeText, fraction } from '../core/Model'
import { Feed, onDay, todayId, blankFeed } from '../core/Catalog'
import { Art, Meta, Poster, gutter, tileWidth } from './Artwork'
import { Icon, IconButton, Notice, Pill, Empty } from './Common'

@Component
export struct Home {
  @Prop viewport: number = 400
  @Prop feed: Feed = blankFeed()
  @Prop library: Library = emptyLibrary()
  @Prop @Watch('onLoadEnd') loading: boolean = false
  @Prop warning: string = ''
  @State private at: number = 0
  @State private pulling: boolean = false

  private onLoadEnd(): void {
    if (!this.loading) {
      this.pulling = false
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
      .autoPlay(this.featured().length > 1).interval(8000).duration(380).cachedCount(1)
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
    return index === 1 ? this.feed.trending.slice(6) : this.feed.ranked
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
      Scroll() {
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
          this.shelf('热门动画', 1)
          this.shelf('高分佳作', 2)
        }
        .width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: gutter(this.viewport), right: gutter(this.viewport), bottom: this.viewport >= 720 ? 40 : 104 })
      }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
    }.height('100%').width('100%').onRefreshing(() => this.refresh())
  }
}
