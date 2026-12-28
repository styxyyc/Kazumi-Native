import { Frame, idleFrame, Playback } from '../platform/Playback'
import { stageWindow } from '../platform/Screen'
import { Episode, timeText } from '../core/Model'
import { MediaLink } from '../core/Sources'
import { Icon, IconButton, Pill } from './Common'

export interface PlayRequest {
  episode: number
  label: string
  source: string
  position: number
  link: MediaLink
}

@Component
export struct Player {
  engine: Playback = new Playback()
  @Prop title: string = ''
  @Prop chapters: Episode[] = []
  @Prop allowAlternate: boolean = false
  alternate: () => void = () => {}
  @State private picking: boolean = false
  @State private query: string = ''
  @Prop count: number = 1
  @Prop @Watch('reload') request: PlayRequest
  @Link full: boolean
  @StorageProp('background') @Watch('backgroundChange') hidden: boolean = false
  @State current: Frame = idleFrame()
  @State controls: boolean = true
  @State drag: number = -1
  private surface: XComponentController = new XComponentController()
  private surfaceId: string = ''
  private timer: number = -1
  private nextTimer: number = -1
  @State private nextIn: number = 0
  @State private rate: number = 1
  @State private fast: boolean = false
  @State private widthVp: number = 400
  private slideStart: number = -1
  private standardRate: number = 1
  advance: (n: number) => boolean = () => false
  exit: () => void = () => {}
  change: (n: number) => void = () => {}
  choose: () => void = () => {}
  toggleFull: () => void = () => {}

  aboutToAppear(): void {
    this.engine.background(this.hidden)
    this.engine.onRate = (value: number) => { this.rate = value }
    this.engine.onFrame = (f: Frame) => {
      if (this.current.state !== f.state) {
        stageWindow.keepOn(f.state === 'playing')
        this.controls = true
        this.armTimer()
        this.cancelNext()
        if (f.state === 'completed' && !this.picking && !this.hidden && this.advance(this.request.episode)) {
          this.nextIn = 5
          this.nextTimer = setInterval(() => {
            if (this.hidden || this.current.state !== 'completed') {
              this.cancelNext()
            } else if (this.nextIn <= 1) {
              this.cancelNext()
              this.change(this.request.episode + 1)
            } else {
              this.nextIn--
            }
          }, 1000)
        }
      }
      this.current = f
    }
  }

  private cancelNext(): void {
    clearInterval(this.nextTimer)
    this.nextTimer = -1
    this.nextIn = 0
  }

  aboutToDisappear(): void {
    this.cancelNext()
    clearTimeout(this.timer)
    this.engine.onFrame = () => {}
    this.engine.onRate = () => {}
    this.engine.close()
    stageWindow.keepOn(false)
  }

  private backgroundChange(): void {
    this.engine.background(this.hidden)
    if (this.hidden) {
      this.releaseSpeed()
      this.drag = -1
      this.slideStart = -1
      this.cancelNext()
      stageWindow.keepOn(false)
    }
  }

  private reload(): void {
    this.cancelNext()
    if (this.surfaceId) {
      this.controls = true
      this.drag = -1
      this.slideStart = -1
      this.fast = false
      this.engine.open(this.request.link, this.surfaceId, this.request.episode, this.request.position, this.standardRate)
    }
  }

  private armTimer(): void {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      if (this.current.state === 'playing' && this.drag < 0) {
        this.controls = false
      }
    }, 3900)
  }

  private jump(delta: number): void {
    this.cancelNext()
    this.engine.seek(this.current.position + delta)
    this.controls = true
    this.armTimer()
  }

  private chooseRate(value: number): void {
    if (this.engine.setRate(value)) {
      this.standardRate = value
    } else {
      try {
        this.getUIContext().getPromptAction().showToast({ message: '此视频暂不支持倍速' })
      } catch (_) {
      }
    }
    this.armTimer()
  }

  private releaseSpeed(): void {
    if (this.fast) {
      this.fast = false
      this.engine.setRate(this.standardRate)
    }
  }

  private beginSlide(): void {
    if (this.current.duration > 0 && (this.current.state === 'playing' || this.current.state === 'paused')) {
      this.engine.scrub(true)
      this.slideStart = this.current.position
      this.drag = this.current.position
      this.controls = true
    }
  }

  private slide(offset: number): void {
    if (this.slideStart >= 0) {
      const step = Math.min(120000, Math.max(30000, this.current.duration * 0.25))
      this.drag = Math.min(this.current.duration - 1, Math.max(0, this.slideStart + offset * step / this.widthVp))
    }
  }

  private endSlide(apply: boolean): void {
    if (this.slideStart >= 0) {
      this.engine.scrub(false)
      if (apply && this.drag >= 0) {
        this.engine.seek(this.drag)
      }
      this.slideStart = -1
      this.drag = -1
      this.armTimer()
    }
  }

  private controlIcon(index: number): Resource {
    if (index === 0) {
      return $r('sys.symbol.backward_end_fill')
    }
    if (index === 1) {
      return $r('sys.symbol.gobackward_10')
    }
    if (index === 2) {
      return this.current.state === 'playing' ? $r('sys.symbol.pause') : $r('sys.symbol.play_fill')
    }
    if (index === 3) {
      return $r('sys.symbol.goforward_10')
    }
    if (index === 4) {
      return $r('sys.symbol.forward_end_fill')
    }
    return this.full ? $r('sys.symbol.arrow_down_right_and_arrow_up_left') : $r('sys.symbol.arrow_up_left_and_arrow_down_right')
  }

  private controlLabel(index: number): string {
    return ['上一集', '后退十秒', this.current.state === 'playing' ? '暂停' : '播放', '前进十秒', '下一集',
      this.full ? '退出全屏' : '横屏全屏'][index]
  }

  private allowed(index: number): boolean {
    if (index === 0) {
      return this.request.episode > 1
    }
    if (index === 4) {
      return this.request.episode < this.count
    }
    if (index === 5) {
      return true
    }
    return this.current.state !== 'loading' && (index === 2 || this.current.duration > 0)
  }

  private operate(index: number): void {
    this.cancelNext()
    this.armTimer()
    if (index === 0 || index === 4) {
      this.change(this.request.episode + (index === 0 ? -1 : 1))
    } else if (index === 1 || index === 3) {
      this.jump(index === 1 ? -10000 : 10000)
    } else if (index === 2) {
      this.engine.toggle()
    } else {
      this.toggleFull()
    }
  }

  @Builder
  private transport(index: number, size: number) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(this.controlIcon(index)).fontSize(size).fontWeight(FontWeight.Medium).fontColor([Color.White])
    }
    .accessibilityText(this.controlLabel(index)).backgroundColor(Color.Transparent).height(46)
    .width(this.widthVp >= 392 ? 46 : 39)
    .enabled(this.allowed(index)).opacity(this.allowed(index) ? 1 : 0.3).onClick(() => this.operate(index))
  }

  private numbers(): number[] {
    const result: number[] = []
    const q = this.query.trim().toLowerCase()
    for (let i = 1; i <= this.count; i++) {
      if (!q || (/^\d+$/.test(q) ? Number(q) === i :
        (this.chapters[i - 1]?.name ?? '').toLowerCase().includes(q))) {
        result.push(i)
      }
    }
    return result
  }

  @Builder
  private episodesPanel() {
    Column({ space: 10 }) {
      Row() {
        Text('选集').fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Button('完成').backgroundColor(Color.Transparent).fontColor($r('app.color.accent'))
          .onClick(() => this.picking = false)
      }.width('100%')
      Search({ value: this.query, placeholder: '输入集号或集名' })
        .onChange((value: string) => this.query = value)
      if (!this.numbers().length) {
        Text('未找到对应剧集').fontColor($r('app.color.sub'))
      }
      List() {
        ForEach(this.numbers(), (n: number) => {
          ListItem() {
            Row({ space: 12 }) {
              Text('第 ' + n.toString() + ' 集').fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
              Text(this.chapters[n - 1]?.name ?? '').fontColor($r('app.color.ink')).layoutWeight(1)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.request.episode === n) {
                Text('当前').fontColor($r('app.color.accent'))
              }
            }.height(52).width('100%').onClick(() => {
              this.picking = false
              if (n !== this.request.episode) {
                this.change(n)
              }
            })
          }
        }, (n: number) => n.toString())
      }.layoutWeight(1).width('100%')
    }.padding(16).height('100%').width('100%').backgroundColor($r('app.color.paper'))
  }

  @Builder
  private top() {
    Row({ space: 12 }) {
      IconButton($r('sys.symbol.chevron_down'), this.full ? '退出全屏' : '返回详情', Color.White, '#452A2B31', () => this.exit())
      Column({ space: 3 }) {
        Text(this.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.request.label + '  ·  ' + this.request.source).fontSize(13).fontColor('#CCEDEEF2')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.count > 1) {
        Button('选集').backgroundColor('#70353740').fontColor(Color.White).fontSize(14).height(44)
          .onClick(() => {
            this.cancelNext()
            this.query = ''
            this.picking = true
          })
      }
      Button('换源').backgroundColor('#70353740').fontColor(Color.White).fontSize(14).height(44)
        .onClick(() => this.choose())
    }
    .width('100%').padding({ top: this.full ? 16 : 10, left: this.full ? 38 : 14,
      right: this.full ? 38 : 14, bottom: 26 })
    .linearGradient({ angle: 180, colors: [['#AB000000', 0], ['#00000000', 1]] })
  }

  @Builder
  private timeline() {
    Column() {
      Slider({ value: this.drag >= 0 ? this.drag : this.current.position, min: 0,
        max: Math.max(1, this.current.duration), step: 100, style: SliderStyle.OutSet })
        .trackThickness(5).blockSize({ width: 17, height: 17 }).selectedColor(Color.White)
        .trackColor('#54FFFFFF').blockColor(Color.White).width('100%')
        .enabled(this.current.duration > 0 && this.current.state !== 'loading')
        .onChange((v: number, mode: SliderChangeMode) => {
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.drag = -1
            this.engine.scrub(false)
            this.engine.seek(v)
            this.armTimer()
          } else {
            this.engine.scrub(true)
            this.drag = v
          }
        })
      Row() {
        Text(timeText(this.drag < 0 ? this.current.position : this.drag)).fontSize(12).fontColor(Color.White)
        Blank()
        Text(timeText(this.current.duration)).fontSize(12).fontColor('#D0FFFFFF')
      }.padding({ left: 10, right: 10 }).width('100%')
      Row() {
        Button(this.rate.toString() + '×').height(46).width(52).padding(0).fontSize(15)
          .fontColor(Color.White).backgroundColor(Color.Transparent).fontWeight(FontWeight.Medium)
          .enabled(this.current.state !== 'loading').accessibilityText('播放倍速 ' + this.rate.toString())
          .bindMenu([
            { value: '0.75×', action: () => this.chooseRate(0.75) },
            { value: '1×', action: () => this.chooseRate(1) },
            { value: '1.25×', action: () => this.chooseRate(1.25) },
            { value: '1.5×', action: () => this.chooseRate(1.5) },
            { value: '1.75×', action: () => this.chooseRate(1.75) },
            { value: '2×', action: () => this.chooseRate(2) }
          ], { onAppear: () => clearTimeout(this.timer), onDisappear: () => this.armTimer() })
        Blank()
        Row({ space: this.widthVp >= 600 ? 13 : 0 }) {
          this.transport(0, 19)
          this.transport(1, 24)
          this.transport(2, 29)
          this.transport(3, 24)
          this.transport(4, 19)
        }
        Blank()
        this.transport(5, 21)
      }.width('100%').padding({ left: 4, right: 4 })
    }
    .width('100%').constraintSize({ maxWidth: this.widthVp >= 700 ? Math.min(this.widthVp * 0.84, 1020) : 1020 })
    .padding({ left: 8, right: 8, top: 5, bottom: 6 }).borderRadius(28).backgroundColor('#9B303139')
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK, { colorMode: ThemeColorMode.DARK })
    .margin({ bottom: this.full ? 23 : 18 })
  }

  build() {
    Stack() {
      XComponent({ id: 'kazumi_video', type: XComponentType.SURFACE, controller: this.surface })
        .width('100%').height('100%').backgroundColor(Color.Black)
        .onLoad(() => {
          this.surfaceId = this.surface.getXComponentSurfaceId()
          this.reload()
        })
        .onDestroy(() => {
          this.surfaceId = ''
          this.engine.detachSurface()
          stageWindow.keepOn(false)
        })
      Row() {
        ForEach([-1, 0, 1], (side: number) => {
          Blank().height('100%').layoutWeight(1).hitTestBehavior(HitTestMode.Block)
            .gesture(GestureGroup(GestureMode.Exclusive,
              PanGesture({ direction: PanDirection.Horizontal, distance: 10 })
                .onActionStart(() => this.beginSlide())
                .onActionUpdate((event: GestureEvent) => this.slide(event.offsetX))
                .onActionEnd(() => this.endSlide(true))
                .onActionCancel(() => this.endSlide(false)),
              LongPressGesture({ duration: 500 }).onAction(() => {
                if (this.current.state === 'playing' && this.rate !== 2) {
                  this.fast = this.engine.setRate(2)
                }
              }).onActionEnd(() => this.releaseSpeed()).onActionCancel(() => this.releaseSpeed()),
              TapGesture({ count: 2 }).onAction(() => {
                if (side === 0) {
                  this.engine.toggle()
                } else {
                  this.jump(10000 * side)
                }
              }),
              TapGesture().onAction(() => {
                this.controls = !this.controls
                this.armTimer()
              })
            ))
        }, (side: number) => side.toString())
      }.width('100%').height('100%')
      if (this.fast || this.drag >= 0) {
        Text(this.fast ? '2× 加速中' : timeText(this.drag)).fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor(Color.White).padding({ left: 20, right: 20, top: 12, bottom: 12 })
          .borderRadius(24).backgroundColor('#B0202024').hitTestBehavior(HitTestMode.None)
      }
      if (this.current.state === 'error') {
        Column({ space: 18 }) {
          Icon($r('sys.symbol.exclamationmark_triangle'), 34, '#FDFDFE')
          Text(this.current.message).fontSize(16).fontColor(Color.White).lineHeight(24).textAlign(TextAlign.Center)
          Row({ space: 12 }) {
            Pill($r('sys.symbol.arrow_clockwise'), '重试', Color.White, Color.Black, () => this.change(this.request.episode))
            Pill($r('sys.symbol.link'), '更换来源', '#464750', Color.White, () => this.choose())
          }
          if (this.allowAlternate) {
            Button('自动查找其他来源').backgroundColor('#464750').fontColor(Color.White)
              .onClick(() => this.alternate())
          }
        }.width('92%').constraintSize({ maxWidth: 420 })
      } else if (this.current.state === 'paused' && !this.current.rendered && !this.current.message) {
        IconButton($r('sys.symbol.play_fill'), '继续播放', Color.White, '#80353537', () => this.engine.toggle())
      } else if (this.current.message || !this.current.rendered) {
        Column({ space: 10 }) {
          LoadingProgress().width(38).height(38).color(Color.White)
          Text(this.current.message || '等待画面…').fontSize(14).fontColor(Color.White)
        }.hitTestBehavior(HitTestMode.None)
      }
      if (this.controls || this.current.state !== 'playing') {
        Column() {
          this.top()
          Blank()
          if (this.current.state !== 'error') {
            if (this.nextIn > 0) {
              Row({ space: 10 }) {
                Button('取消').fontSize(15).backgroundColor('#A033353C').fontColor(Color.White)
                  .onClick(() => this.cancelNext())
                Button(this.nextIn.toString() + ' 秒后播放下一集').fontSize(15).height(44)
                  .backgroundColor(Color.White).fontColor(Color.Black).onClick(() => this.operate(4))
              }.margin({ bottom: 12 })
            }
            this.timeline()
          }
        }
        .width('100%').height('100%').padding({ left: this.full && this.widthVp > 600 ? 26 : 10,
          right: this.full && this.widthVp > 600 ? 26 : 10 })
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }.width('100%').height('100%').backgroundColor(Color.Black)
    .bindSheet($$this.picking, this.episodesPanel(), { height: SheetSize.LARGE, showClose: false })
    .onAreaChange((old: Area, area: Area) => this.widthVp = Math.max(1, Number(area.width)))
  }
}
