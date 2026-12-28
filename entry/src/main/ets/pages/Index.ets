import { common } from '@kit.AbilityKit'
import { Binding, Entry as LibraryRow, Library, Show, RuleItem, Episode,
  emptyLibrary, blankShow, entryFor, keep, prune, toggleFavorite, toggleFollow, bindingAt, bind, eraseRule,
  canAdvance, progress, suggested, countOf, record, resumeMs } from '../core/Model'
import { Feed, BGM, HOT, RANK, todayId, blankFeed, parseDays, parsePage, parseTrending,
  parseDetail, search, episodes } from '../core/Catalog'
import { match, backup } from '../core/Match'
import { MediaLink, resolveLink } from '../core/Sources'
import { Store, pickFile, fileBinding, remember } from '../platform/Store'
import { RulePages, pages } from '../platform/RulePages'
import { Network } from '../platform/Network'
import { Playback } from '../platform/Playback'
import { stageWindow } from '../platform/Screen'
import { IconButton, Notice } from '../ui/Common'
import { Player, PlayRequest } from '../ui/Player'
import { Home } from '../ui/Home'
import { Detail } from '../ui/Detail'
import { LibraryView, Schedule, SearchPageView } from '../ui/Browse'
import { Gallery, gutter } from '../ui/Artwork'
import { Rules } from '../ui/Rules'
import { SourcePicker, OpenAddress } from '../ui/SourcePicker'

const TABS: string[] = ['首页', '媒体库', '时间表', '搜索']

@Entry
@Component
struct Index {
  @State private viewport: number = 400
  @State private tab: number = 0
  @State private homeTap: number = 0
  @State private shelf: number = 0
  @State private day: number = todayId()
  @State private library: Library = emptyLibrary()
  @State private feed: Feed = blankFeed()
  @State private loading: boolean = false
  @State private loadError: string = ''
  @State private storeError: string = ''
  @State private term: string = ''
  @State private scope: number = 0
  @State private submitted: string = ''
  @State private results: Show[] = []
  @State private more: number = -1
  @State private searchBusy: boolean = false
  @State private searchError: string = ''
  @State private listTitle: string = ''
  @State private collection: Show[] = []
  @State private current: Show = blankShow()
  @State private chapters: Episode[] = []
  @State private detailError: string = ''
  @State private detailBusy: boolean = false
  @State private rulesVisible: boolean = false
  @State private addressVisible: boolean = false
  @State private sourceVisible: boolean = false
  @State private issue: string = ''
  @State private active: number = 1
  @State private request: PlayRequest | undefined = undefined
  @State private full: boolean = false
  @State private pending: boolean = false
  private store: Store = new Store()
  private player: Playback = new Playback()
  private catalogs: Network = new Network()
  private lookup: Network = new Network()
  private detailClient: Network = new Network()
  private sources: Network = new Network()
  private searchSeq: number = 0
  private subjectSeq: number = 0
  private playSeq: number = 0
  private recoveryHttp: Network = new Network()
  private stalledRules: number[] = []
  private failedRules: number[] = []
  private proposed: Binding[] = []
  private feedSeq: number = 0
  private isRefreshing: boolean = false
  private activeDay: number = todayId()

  aboutToAppear(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
      this.library = this.store.load(ctx.filesDir, ctx.cacheDir)
      this.storeError = this.store.warning
      const cached = this.store.cachedFeed()
      if (cached) {
        this.feed = cached
      }
    } catch (_) {
      this.storeError = '本机存储暂不可用。'
    }
    this.player.onRecoveryCancel = () => this.recoveryHttp.cancel()
    this.player.onStall = (n: number, ms: number, valid: () => boolean) => {
      this.recoverStall(n, ms, valid)
    }
    this.player.onStartupFailure = (n: number) => {
      if (n === this.active && this.library.auto && this.proposed.length > 0 &&
        this.failedRules.length < 2 && this.hasAlternative()) {
        this.play(n, true)
      }
    }
    this.player.onFirstFrame = (n: number) => {
      if (this.active !== n || !this.current.id) {
        return
      }
      this.failedRules = []
      const discovered = this.proposed.length > 0
      if (discovered) {
        bind(keep(this.library, this.current, this.chapters), this.proposed, n)
        this.proposed = []
      }
      const rule = bindingAt(this.item(), n)?.ruleId ?? 0
      if (rule && (discovered || rule !== this.library.lastRule)) {
        this.library.lastRule = rule
        this.save()
      }
    }
    this.player.onSave = (n: number, ms: number, duration: number, ended: boolean) => {
      if (!this.current.id) {
        return
      }
      if (record(keep(this.library, this.current, this.chapters), n, ms, duration, ended)) {
        this.save()
      }
    }
    this.refreshFeed()
  }

  onPageShow(): void {
    if (this.activeDay !== todayId()) {
      this.activeDay = todayId()
      this.day = this.activeDay
      this.refreshFeed()
    }
    this.player.background(false)
  }

  onPageHide(): void {
    this.player.background(true)
    pages.stop()
  }

  aboutToDisappear(): void {
    this.stopPlayback()
    this.subjectSeq++
    this.feedSeq++
    this.searchSeq++
    this.detailClient.cancel()
    this.catalogs.cancel()
    this.lookup.cancel()
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2200 })
    } catch (_) {
    }
  }

  private save(): void {
    const db: Library = { entries: this.library.entries, version: 1, rules: this.library.rules,
      recent: this.library.recent, auto: this.library.auto, autoNext: this.library.autoNext, lastRule: this.library.lastRule }
    this.library = db
    const previous = this.storeError
    if (!this.store.save(db) && previous !== this.store.warning) {
      this.toast(this.store.warning)
    }
    this.storeError = this.store.warning
  }

  private async feedPart(url: string, seq: number): Promise<boolean> {
    try {
      const response = await this.catalogs.get(url)
      if (seq !== this.feedSeq) {
        return false
      }
      const updated: Feed = { days: this.feed.days, ranked: this.feed.ranked, trending: this.feed.trending, saved: Date.now() }
      if (url === HOT) {
        updated.trending = parseTrending(response)
        if (!updated.trending.length) {
          return false
        }
      } else if (url === RANK) {
        updated.ranked = parsePage(response, 0, 24).items
        if (!updated.ranked.length) {
          return false
        }
      } else {
        updated.days = parseDays(response)
        if (!updated.days.length) {
          return false
        }
      }
      this.feed = updated
      return true
    } catch (_) {
      return false
    }
  }

  private async enrichHero(show: Show, seq: number): Promise<void> {
    try {
      const text = await this.catalogs.get(BGM + '/v0/subjects/' + show.id.toString())
      if (this.feedSeq !== seq) {
        return
      }
      const detail = parseDetail(text, show.id)
      this.feed.trending = this.feed.trending.map((item: Show) => item.id === show.id ? detail : item)
      this.store.cacheFeed(this.feed)
    } catch (_) {
      // A failed synopsis lookup leaves the popular list usable.
    }
  }

  private async refreshFeed(): Promise<void> {
    if (this.isRefreshing) {
      return
    }
    this.isRefreshing = true
    this.loading = true
    this.loadError = ''
    const seq = ++this.feedSeq
    const done = await Promise.all([this.feedPart(HOT, seq), this.feedPart(BGM + '/calendar', seq), this.feedPart(RANK, seq)])
    if (seq !== this.feedSeq) {
      return
    }
    if (done.some((ok: boolean) => ok)) {
      this.store.cacheFeed(this.feed)
      if (done[0] && this.viewport >= 680 && this.feed.trending[0] && !this.feed.trending[0].summary) {
        this.enrichHero(this.feed.trending[0], seq)
      }
      if (!done[1]) {
        this.loadError = '时间表未更新，其他栏目仍可浏览。'
      }
    } else {
      this.loadError = this.feed.saved ? '网络不可用，正在显示上次获取的片目。' : '暂时无法获取片目，请检查网络。'
    }
    this.loading = false
    this.isRefreshing = false
  }

  private async submit(word: string, append: boolean): Promise<void> {
    const seq = ++this.searchSeq
    this.lookup.cancel()
    this.searchBusy = true
    this.searchError = ''
    this.submitted = word
    this.term = word
    if (!append) {
      this.results = []
      this.more = -1
      this.library.recent = [word].concat(this.library.recent.filter((s: string) => s !== word)).slice(0, 10)
      this.save()
    }
    try {
      const response = await search(this.lookup, word, append ? Math.max(this.more, 0) : 0)
      if (seq === this.searchSeq) {
        this.results = this.results.concat(response.items.filter((s: Show) =>
          !this.results.some((v: Show) => s.id === v.id)))
        this.more = response.next
      }
    } catch (e) {
      if (seq === this.searchSeq) {
        this.searchError = (e as Error).message || '搜索暂不可用。'
      }
    } finally {
      if (seq === this.searchSeq) {
        this.searchBusy = false
      }
    }
  }

  private item(): LibraryRow | undefined {
    return entryFor(this.library, this.current.id)
  }

  private openShow(show: Show): void {
    this.current = show
    const row = this.item()
    if (row?.show.summary && !show.summary) {
      this.current = row.show
    }
    this.chapters = row?.episodes ?? []
    this.loadSubject()
  }

  private async loadSubject(): Promise<void> {
    const seq = ++this.subjectSeq
    this.detailClient.cancel()
    const id = this.current.id
    this.detailError = ''
    this.detailBusy = false
    if (id <= 0) {
      return
    }
    this.detailBusy = true
    const data = this.detailClient.get(BGM + '/v0/subjects/' + id.toString()).then((body: string) => {
      if (seq === this.subjectSeq) {
        this.current = parseDetail(body, id)
      }
      return true
    }).catch(() => false)
    const season = episodes(this.detailClient, id).then((list: Episode[]) => {
      if (seq === this.subjectSeq && list.length) {
        this.chapters = list
      }
      return true
    }).catch(() => false)
    const flags = await Promise.all([data, season])
    if (seq !== this.subjectSeq) {
      return
    }
    this.detailBusy = false
    if (!flags[0] || !flags[1]) {
      this.detailError = '部分资料未更新，仍可使用已有分集或本地视频。'
    }
    if (this.item() && (flags[0] || flags[1])) {
      keep(this.library, this.current, this.chapters)
      this.save()
    }
  }

  private leaveDetail(): void {
    this.subjectSeq++
    this.detailClient.cancel()
    this.current = blankShow()
    this.chapters = []
    this.detailBusy = false
  }

  private follow(show: Show): void {
    const following = toggleFollow(this.library, show, this.current.id === show.id ? this.chapters : [])
    this.save()
    this.toast(following ? '已加入追番' : '已取消追番')
  }

  private like(): void {
    const value = toggleFavorite(this.library, this.current, this.chapters)
    this.save()
    this.toast(value ? '已收藏到喜爱' : '已取消喜爱')
  }

  private openPersonal(source: Binding, name: string): void {
    this.addressVisible = false
    const previous = this.library.entries.find((row: LibraryRow) => row.show.id < 0 &&
      row.bindings.some((b: Binding) => b.kind === source.kind && b.value === source.value))
    if (previous) {
      this.openAndPlay(previous.show, 1)
      return
    }
    const item = blankShow()
    item.id = -Date.now()
    item.title = name.trim() || source.name
    item.count = 1
    item.kind = source.kind === 'file' ? '本地视频' : '网络视频'
    this.openShow(item)
    this.active = 1
    this.accept([source])
  }

  private async addFile(): Promise<void> {
    try {
      const uri = await pickFile(this.getUIContext().getHostContext() as common.UIAbilityContext, false)
      if (!uri) {
        return
      }
      const source = fileBinding(uri, 1)
      const grant = await remember(uri)
      if (!grant) {
        this.toast('设备未授予长期读取权，重启后可能需要重新选取。')
      }
      this.openPersonal(source, source.name.replace(/\.[^.]+$/, ''))
    } catch (_) {
      this.toast('未能打开文件，请从设备中重新选择。')
    }
  }

  private accept(items: Binding[]): void {
    if (items.length === 0) {
      return
    }
    bind(keep(this.library, this.current, this.chapters), items, this.active)
    this.save()
    this.sourceVisible = false
    this.play(this.active)
  }

  private rotateScreen(): void {
    this.full = !this.full
    stageWindow.landscape(this.full)
  }

  private stopPlayback(): void {
    this.playSeq++
    this.proposed = []
    this.sources.cancel()
    this.pending = false
    this.player.close()
    if (this.full) {
      this.rotateScreen()
    }
    this.request = undefined
  }

  private choose(n: number, message: string = ''): void {
    this.stopPlayback()
    this.active = n
    this.issue = message
    this.sourceVisible = true
  }

  private openAndPlay(show: Show, n: number = 0): void {
    this.openShow(show)
    this.play(n || suggested(this.item(), countOf(this.current, this.item(), this.chapters)))
  }

  private async recoverStall(n: number, ms: number, valid: () => boolean): Promise<void> {
    const old = bindingAt(this.item(), n)
    const request = this.request
    if (!old || old.kind !== 'rule' || !request || this.active !== n || !this.library.auto ||
      this.stalledRules.includes(old.ruleId) || this.stalledRules.length >= 2) {
      return
    }
    const seq = this.playSeq
    const live = (): boolean => valid() && seq === this.playSeq
    try {
      const result = await backup(this.current, old, countOf(this.current, this.item(), this.chapters),
        this.library.rules, this.recoveryHttp, live, this.stalledRules, request.link.url)
      if (!live() || !result) {
        return
      }
      const replacement = result.bindings.find((b: Binding) => b.number === n)
      if (!replacement) {
        return
      }
      this.stalledRules.push(old.ruleId)
      this.failedRules = this.stalledRules.slice()
      this.player.close()
      this.proposed = [replacement]
      this.request = { episode: n, link: result.link, source: replacement.name, label: request.label, position: ms }
      this.toast('播放卡顿，正在切换至 ' + replacement.name)
    } catch (_) {
      // Keep the original player alive and leave the manual source control available.
    }
  }

  private hasAlternative(): boolean {
    const id = this.proposed.find((b: Binding) => b.number === this.active)?.ruleId ||
      bindingAt(this.item(), this.active)?.ruleId
    return this.current.id > 0 && !!id && this.library.rules.some((r: RuleItem) => r.enabled && r.id !== id && !this.failedRules.includes(r.id))
  }

  private async play(n: number, alternate: boolean = false): Promise<void> {
    if (n < 1 || !this.current.id || n > countOf(this.current, this.item(), this.chapters)) {
      return
    }
    const proposedRule = this.proposed.find((b: Binding) => b.number === n)?.ruleId ?? 0
    this.player.close()
    this.proposed = []
    const seq = ++this.playSeq
    this.sources.cancel()
    this.sourceVisible = false
    this.active = n
    this.pending = true
    this.issue = ''
    try {
      let candidate: MediaLink | undefined = undefined
      const prior = bindingAt(this.item(), n)
      const skip = proposedRule || prior?.ruleId
      if (!alternate) {
        this.stalledRules = []
        this.failedRules = []
      } else if (skip && !this.failedRules.includes(skip)) {
        this.failedRules.push(skip)
      }
      let source = alternate ? undefined : prior
      if (!source && this.current.id > 0 && (alternate || this.library.auto) && this.library.rules.some((r: RuleItem) => r.enabled)) {
        const found = await match(this.current, n, countOf(this.current, this.item(), this.chapters), this.library.rules.filter((r: RuleItem) => !this.failedRules.includes(r.id)),
          this.sources, () => seq === this.playSeq, this.library.lastRule)
        if (seq !== this.playSeq) {
          return
        }
        if (found) {
          source = found.bindings.find((b: Binding) => b.number === n)
          this.proposed = found.bindings
          candidate = found.link
        }
      }
      if (!source) {
        this.choose(n)
        return
      }
      const link = candidate ?? await resolveLink(source, this.library.rules, this.sources)
      if (seq !== this.playSeq) {
        return
      }
      const old = progress(this.item(), n)
      const request: PlayRequest = { episode: n, link: link, source: source.name,
        label: '第 ' + n.toString() + ' 集', position: resumeMs(old, old?.duration ?? 0) }
      this.request = request
    } catch (err) {
      if (seq === this.playSeq) {
        this.choose(n, (err as Error).message || '无法打开本集，请重新选源。')
      }
    } finally {
      if (seq === this.playSeq) {
        this.pending = false
      }
    }
  }

  private clearHistory(show: Show): void {
    this.getUIContext().showAlertDialog({
      title: '清除这部作品的历史？', message: show.title + ' 的所有分集进度将被清除。保留收藏、追番和视频源。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '清除', fontColor: $r('app.color.bad'), action: () => {
        const row = entryFor(this.library, show.id)
        if (row) {
          row.tracks = []
          prune(this.library)
          this.save()
        }
      }}
    })
  }

  private dropRule(id: number): void {
    this.getUIContext().showAlertDialog({
      title: '移除规则？', message: '相应的分集绑定也会移除。观看进度与收藏会保留。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '移除', fontColor: $r('app.color.bad'), action: () => {
        eraseRule(this.library, id)
        this.save()
      }}
    })
  }

  private unbind(): void {
    const row = this.item()
    if (row) {
      row.bindings = row.bindings.filter((b: Binding) => b.number !== this.active)
      prune(this.library)
      this.save()
    }
    this.sourceVisible = false
    this.toast('已移除本集来源，原文件与进度保留')
  }

  onBackPress(): boolean {
    if (this.addressVisible) {
      this.addressVisible = false
    } else if (this.rulesVisible) {
      this.rulesVisible = false
    } else if (this.pending) {
      this.stopPlayback()
    } else if (this.sourceVisible) {
      this.sourceVisible = false
    } else if (this.full) {
      this.rotateScreen()
    } else if (this.request) {
      this.stopPlayback()
    } else if (this.current.id) {
      this.leaveDetail()
    } else if (this.listTitle) {
      this.listTitle = ''
    } else if (this.tab !== 0) {
      this.tab = 0
    } else {
      return false
    }
    return true
  }

  private switchTab(i: number): void {
    if (this.tab === 0 && i === 0 && !this.current.id && !this.listTitle) {
      this.homeTap++
      return
    }
    if (this.current.id) {
      this.leaveDetail()
    }
    this.listTitle = ''
    this.tab = i
  }

  private tabIcon(i: number): Resource {
    if (i === 0) {
      return this.tab === i ? $r('sys.symbol.house_fill') : $r('sys.symbol.house')
    }
    if (i === 1) {
      return this.tab === i ? $r('sys.symbol.square_stack_3d_fill') : $r('sys.symbol.square_stack_3d')
    }
    if (i === 2) {
      return this.tab === i ? $r('sys.symbol.calendar_fill') : $r('sys.symbol.calendar')
    }
    return $r('sys.symbol.magnifyingglass')
  }

  @Builder
  private navigation() {
    Row({ space: 2 }) {
      ForEach(TABS, (name: string, i: number) => {
        Button({ type: ButtonType.Capsule }) {
          if (this.viewport >= 720) {
            Row({ space: 6 }) {
              if (i === 3) {
                SymbolGlyph(this.tabIcon(i)).fontSize(19).fontWeight(FontWeight.Medium)
                .fontColor([this.tab === i ? $r('app.color.accent') : $r('app.color.ink')])
              } else {
                Text(name).fontSize(16).fontWeight(FontWeight.Bold)
                  .fontColor(this.tab === i ? $r('app.color.accent') : $r('app.color.ink'))
              }
            }
          } else {
            Column({ space: 2 }) {
              SymbolGlyph(this.tabIcon(i)).fontSize(23).fontWeight(FontWeight.Medium)
                .fontColor([this.tab === i ? $r('app.color.accent') : $r('app.color.ink')])
              Text(name).fontSize(11).fontWeight(FontWeight.Medium)
                .fontColor(this.tab === i ? $r('app.color.accent') : $r('app.color.ink'))
            }
          }
        }
        .height(this.viewport >= 720 ? 40 : 54).layoutWeight(1)
        .backgroundColor(this.tab === i ? $r('app.color.soft') : Color.Transparent)
        .accessibilityText(name).onClick(() => this.switchTab(i))
      }, (v: string) => v)
    }
    .width(this.viewport >= 720 ? 326 : Math.min(444, this.viewport - 34))
    .padding(5).borderRadius(35).backgroundColor($r('app.color.shade'))
    .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
    .border({ width: 0.6, color: $r('app.color.hair') }).shadow({ radius: 19, color: '#1F101321', offsetY: 6 })
    .margin({ top: this.viewport >= 720 ? 9 : 0, bottom: this.viewport >= 720 ? 0 : 11 })
  }

  @Builder
  private header() {
    Row() {
      Text(this.tab === 0 ? 'Kazumi' : TABS[this.tab]).fontSize(33).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink')).letterSpacing(-0.8)
      Blank()
      Row() {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.plus')).fontSize(21).fontColor([$r('app.color.accent')])
        }
        .width(44).height(44).accessibilityText('添加视频').backgroundColor(Color.Transparent)
        .bindMenu([
          { value: '选择本地视频', action: () => { this.addFile() } },
          { value: '播放网址', action: () => { this.addressVisible = true } }
        ])
        IconButton($r('sys.symbol.gearshape'), '视频源规则', $r('app.color.accent'), Color.Transparent,
          () => this.rulesVisible = true)
      }.padding(1).borderRadius(24).backgroundColor($r('app.color.paper'))
      .border({ width: 0.6, color: $r('app.color.hair') }).shadow({ radius: 9, color: '#0C181C23', offsetY: 3 })
    }.width('100%').height(this.viewport >= 720 ? 76 : 80)
    .padding({ left: gutter(this.viewport), right: gutter(this.viewport) })
  }

  @Builder
  private content() {
    Column() {
      this.header()
      if (this.storeError) {
        Notice(this.storeError, '重试', () => this.save())
      }
      Column() {
        if (this.tab === 0) {
          Home({ jump: this.homeTap, viewport: this.viewport, library: this.library, feed: this.feed, loading: this.loading, warning: this.loadError,
            open: (s: Show) => this.openShow(s), playShow: (s: Show) => this.openAndPlay(s), follow: (s: Show) => this.follow(s),
            more: (title: string, items: Show[]) => {
              this.listTitle = title
              this.collection = items
            }, history: () => {
              this.shelf = 3
              this.switchTab(1)
            }, refresh: () => this.refreshFeed() })
        } else if (this.tab === 1) {
          LibraryView({ viewport: this.viewport, library: this.library, selection: $shelf, open: (s: Show) => this.openShow(s),
            resume: (s: Show, n: number) => this.openAndPlay(s, n), clearEntry: (s: Show) => this.clearHistory(s) })
        } else if (this.tab === 2) {
          Schedule({ viewport: this.viewport, feed: this.feed, day: $day, loading: this.loading,
            open: (s: Show) => this.openShow(s), refresh: () => this.refreshFeed() })
        } else {
          SearchPageView({ viewport: this.viewport, library: this.library, items: this.results, term: $term, scope: $scope,
            submitted: this.submitted, busy: this.searchBusy, canLoad: this.more >= 0, errorText: this.searchError,
            submit: (v: string, more: boolean) => this.submit(v, more), open: (s: Show) => this.openShow(s),
            clearRecents: () => {
              this.library.recent = []
              this.save()
            } })
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').visibility(this.listTitle || this.current.id ? Visibility.Hidden : Visibility.Visible)
    if (this.listTitle) {
      Column() {
        Row({ space: 12 }) {
          IconButton($r('sys.symbol.chevron_left'), '返回', $r('app.color.ink'), $r('app.color.soft'), () => this.onBackPress())
          Text(this.listTitle).fontSize(23).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        }.height(76).width('100%')
        Scroll() {
          Column() {
            Gallery({ items: this.collection, viewport: this.viewport, open: (v: Show) => this.openShow(v) })
          }.width('100%').padding({ bottom: this.viewport >= 720 ? 50 : 105 })
        }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
      }.width('100%').height('100%').padding({ left: gutter(this.viewport), right: gutter(this.viewport) })
        .backgroundColor($r('app.color.paper')).visibility(this.current.id ? Visibility.Hidden : Visibility.Visible)
    }
    if (this.current.id) {
      Detail({ item: this.current, viewport: this.viewport, entry: this.item(), chapters: this.chapters,
        busy: this.detailBusy, warning: this.detailError, back: () => this.onBackPress(), like: () => this.like(),
        follow: () => this.follow(this.current), playShow: (n: number) => this.play(n),
        choose: (n: number) => this.choose(n), retry: () => this.loadSubject() })
    }
  }

  @Builder
  private overlays() {
    if (this.addressVisible) {
      Stack() {
        OpenAddress({ back: () => this.addressVisible = false,
          open: (source: Binding, name: string) => this.openPersonal(source, name) })
      }.width('100%').height('100%').backgroundColor('#7C090D12')
    }
    if (this.sourceVisible) {
      Stack() {
        Column() {
          SourcePicker({ title: this.current.title, n: this.active, count: countOf(this.current, this.item(), this.chapters),
            personal: this.current.id < 0, rules: this.library.rules,
            existing: bindingAt(this.item(), this.active), initialError: this.issue,
            back: () => this.onBackPress(), config: () => this.rulesVisible = true,
            applySource: (items: Binding[]) => this.accept(items), removeSource: () => this.unbind(),
            playExisting: () => this.play(this.active) })
        }
        .width('100%').constraintSize({ maxWidth: 690 }).height(this.viewport >= 720 ? '90%' : '100%')
        .backgroundColor($r('app.color.paper')).borderRadius(this.viewport >= 720 ? 26 : 0).clip(true)
      }
      .height('100%').width('100%').backgroundColor('#7C090D12')
    }
    if (this.rulesVisible) {
      Stack() {
        Column() {
          Rules({ rules: this.library.rules, automatic: this.library.auto, autoNext: this.library.autoNext,
            back: () => this.onBackPress(), setNext: (on: boolean) => {
              this.library.autoNext = on
              this.save()
            },
            setAuto: (value: boolean) => {
              this.library.auto = value
              this.save()
            }, setEnabled: (id: number, value: boolean) => {
              const rule = this.library.rules.find((r: RuleItem) => r.id === id)
              if (rule) {
                rule.enabled = value
                this.save()
              }
            }, addRule: (rule: RuleItem) => {
              this.library.rules.push(rule)
              this.save()
              this.toast('规则已导入，请核对后启用')
            }, removeRule: (id: number) => this.dropRule(id) })
        }
        .width('100%').constraintSize({ maxWidth: 690 }).height(this.viewport >= 720 ? '90%' : '100%')
        .backgroundColor($r('app.color.paper')).borderRadius(this.viewport >= 720 ? 26 : 0).clip(true)
      }
      .width('100%').height('100%').backgroundColor('#7C090D12')
    }
    if (this.request) {
      Player({ engine: this.player, request: this.request, full: $full, count: countOf(this.current, this.item(), this.chapters),
        advance: (n: number) => canAdvance(this.library, this.current.id, n, countOf(this.current, this.item(), this.chapters)),
        chapters: this.chapters, alternate: () => this.play(this.active, true),
        allowAlternate: this.hasAlternative(),
        title: this.current.title, exit: () => this.onBackPress(), change: (n: number) => this.play(n),
        choose: () => this.choose(this.active), toggleFull: () => this.rotateScreen() })
    }
    if (this.pending) {
      Stack() {
        Column({ space: 12 }) {
          LoadingProgress().color($r('app.color.accent')).width(36).height(36)
          Text((this.failedRules.length ? '正在换源 · 第 ' : '正在解析第 ') + this.active.toString() + ' 集…').fontSize(16).fontColor($r('app.color.ink'))
          Button('取消').height(42).backgroundColor($r('app.color.soft')).fontColor($r('app.color.accent'))
            .onClick(() => this.stopPlayback())
        }.padding(24).borderRadius(24).backgroundColor($r('app.color.paper'))
      }.width('100%').height('100%').backgroundColor('#66000000')
    }
  }

  build() {
    Stack() {
      Stack({ alignContent: this.viewport >= 720 ? Alignment.Top : Alignment.Bottom }) {
        this.content()
        this.navigation()
      }.height('100%').width('100%')
      RulePages()
      this.overlays()
    }
    .width('100%').height('100%').backgroundColor($r('app.color.paper'))
    .onAreaChange((oldArea: Area, rect: Area) => {
      const vp = Math.floor(Number(rect.width))
      if (vp > 0 && this.viewport !== vp) {
        this.viewport = vp
      }
    })
  }
}
