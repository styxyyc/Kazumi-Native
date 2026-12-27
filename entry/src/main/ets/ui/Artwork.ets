import { blankShow, Show, showMeta } from '../core/Model'
import { artwork } from '../core/Catalog'
import { Network } from '../platform/Network'
import { Icon } from './Common'

const banners = new Map<number, string>()

@Component
export struct Art {
  @Prop @Watch('refresh') item: Show = blankShow()
  wide: boolean = false
  @Prop @Watch('refresh') portrait: boolean = false
  @State private backdrop: string = ''
  @State private failed: boolean = false
  private client: Network = new Network()
  private revision: number = 0

  aboutToAppear(): void {
    this.refresh()
  }

  aboutToDisappear(): void {
    this.revision++
    this.client.cancel()
  }

  private refresh(): void {
    const seq = ++this.revision
    this.backdrop = ''
    this.failed = false
    if (!this.wide || this.portrait || this.item.id <= 0) {
      return
    }
    const id = this.item.id
    if (banners.has(id)) {
      this.backdrop = banners.get(id) ?? ''
      return
    }
    artwork(this.client, this.item).then((url: string) => {
      if (seq === this.revision && url) {
        if (banners.size > 80) {
          banners.clear()
        }
        banners.set(id, url)
        this.backdrop = url
        this.failed = false
      }
    }).catch(() => {})
  }

  private imageUrl(): string {
    if (this.backdrop) {
      return this.backdrop
    }
    if (this.wide) {
      return this.item.cover.replace(/\/r\/\d+\/pic\//, '/pic/').replace('/pic/cover/c/', '/pic/cover/l/')
    }
    return this.item.cover
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (!this.failed && (this.backdrop || this.item.cover)) {
        Image(this.imageUrl())
          .width('100%').height(this.wide && this.portrait ? '156%' : '100%').objectFit(ImageFit.Cover)
          .interpolation(ImageInterpolation.Medium)
          .onError(() => {
            if (this.backdrop) {
              this.backdrop = ''
            } else {
              this.failed = true
            }
          })
          .accessibilityLevel('no')
      } else {
        Column() {
          Icon($r('sys.symbol.film'), this.wide ? 58 : 26, '#8FFFFFFF')
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
          .linearGradient({ angle: 145, colors: [['#1E778A', 0], ['#263450', 0.6], ['#1D2030', 1]] })
      }
    }.width('100%').height('100%').clip(true).backgroundColor($r('app.color.soft'))
  }
}

@Builder
export function Meta(show: Show) {
  Row({ space: 7 }) {
    if (show.score) {
      Icon($r('sys.symbol.star_fill'), 16, '#FFD143')
      Text(show.score).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#FFD143')
    }
    Text(showMeta(show)).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#E8FFFFFF')
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
  }.width('100%')
}

@Builder
export function Poster(show: Show, size: number, open: (v: Show) => void) {
  Column({ space: 7 }) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Art({ item: show })
      if (show.score) {
        Row({ space: 3 }) {
          Icon($r('sys.symbol.star_fill'), 11, '#FFD347')
          Text(show.score).fontColor(Color.White).fontWeight(FontWeight.Medium).fontSize(11)
        }.height(21).padding({ left: 7, right: 7 }).borderRadius(12).backgroundColor('#B21A1921')
        .margin(6)
      }
    }.width(size).height(size * 1.42).clip(true).borderRadius(13)
    Text(show.title).fontSize(14).fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium)
      .maxLines(2).height(40).lineHeight(19).textOverflow({ overflow: TextOverflow.Ellipsis })
      .width('100%').textAlign(TextAlign.Start).align(Alignment.TopStart)
  }
  .width(size).alignItems(HorizontalAlign.Start).accessibilityGroup(true).onClick(() => open(show))
}

export function gutter(width: number): number {
  return width >= 840 ? 30 : (width >= 600 ? 24 : 18)
}

export function columnCount(width: number): number {
  return width < 550 ? 3 : Math.max(4, Math.floor(width / 158))
}

export function tileWidth(width: number): number {
  const count = columnCount(width)
  return Math.floor((width - 2 * gutter(width) - 12 * (count - 1)) / count)
}

@Component
export struct Gallery {
  @Prop items: Show[] = []
  @Prop viewport: number = 400
  open: (v: Show) => void = () => {}

  build() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Start, justifyContent: FlexAlign.Start }) {
      ForEach(this.items, (item: Show, i: number) => {
        Column() {
          Poster(item, tileWidth(this.viewport), this.open)
        }.margin({ right: (i + 1) % columnCount(this.viewport) === 0 ? 0 : 12, bottom: 15 })
      }, (s: Show, i: number) => s.id.toString() + '-' + i.toString() + '-' + this.viewport.toString())
    }.width('100%')
  }
}
