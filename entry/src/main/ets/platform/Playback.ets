import { media } from '@kit.MediaKit'
import { audio } from '@kit.AudioKit'
import { fileIo as fs, fileShare } from '@kit.CoreFileKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { MediaLink } from '../core/Sources'

export interface Frame {
  state: string
  position: number
  duration: number
  message: string
  rendered: boolean
}

interface Checkpoint {
  episode: number
  position: number
  autoplay: boolean
}

export function idleFrame(): Frame {
  return { state: 'loading', position: 0, duration: 0, message: '正在打开视频…', rendered: false }
}

export function policy(uri: string): fileShare.PolicyInfo {
  return { uri: uri, operationMode: fileShare.OperationMode.READ_MODE }
}

// Only callbacks belonging to the current opening may affect playback or the watch log.
export class Playback {
  onStall: (n: number, position: number, valid: () => boolean) => void = () => {}
  onRecoveryCancel: () => void = () => {}
  private stallTimer: number = -1
  private stallVersion: number = 0
  private recovering: boolean = false
  private scrubbing: boolean = false

  scrub(active: boolean): void {
    if (active !== this.scrubbing) {
      this.scrubbing = active
      this.watchProgress()
    }
  }

  private cancelStall(): void {
    clearTimeout(this.stallTimer)
    this.stallVersion++
    if (this.recovering) {
      this.recovering = false
      this.onRecoveryCancel()
    }
  }

  private watchProgress(): void {
    this.cancelStall()
    if (this.scrubbing || !this.frame.rendered || this.frame.state !== 'playing' || this.seeking || !this.desired ||
      this.suspended || this.frame.duration <= 0 || this.frame.duration - this.frame.position <= 2000) {
      return
    }
    const version = this.stallVersion
    const valid = (): boolean => version === this.stallVersion && this.frame.state === 'playing' &&
      this.desired && !this.suspended && !this.seeking
    this.stallTimer = setTimeout(() => {
      if (valid()) {
        this.recovering = true
        this.onStall(this.number, this.frame.position, valid)
      }
    }, 5000)
  }

  onStartupFailure: (n: number) => void = () => {}
  onFirstFrame: (n: number) => void = () => {}
  onFrame: (value: Frame) => void = () => {}
  onRate: (value: number) => void = () => {}
  onSave: (n: number, position: number, duration: number, ended: boolean) => void = () => {}
  private player?: media.AVPlayer
  private file?: fs.File
  private frame: Frame = idleFrame()
  private number: number = 0
  private generation: number = 0
  private retiring: Promise<void> = Promise.resolve()
  private desired: boolean = false
  private suspended: boolean = false
  private seeking: boolean = false
  private lastSave: number = 0
  private timeout: number = -1
  private seekTimer: number = -1
  private restore: number = 0
  private target: number = 0
  private rate: number = 1
  private detached?: Checkpoint

  private notify(): void {
    const f = this.frame
    this.onFrame({ state: f.state, position: f.position, duration: f.duration, message: f.message, rendered: f.rendered })
  }

  private clearTimers(): void {
    this.cancelStall()
    clearTimeout(this.timeout)
    clearTimeout(this.seekTimer)
    this.timeout = -1
    this.seekTimer = -1
  }

  private guard(ms: number, reason: string): void {
    clearTimeout(this.timeout)
    const cycle = this.generation
    this.timeout = setTimeout(() => this.fail(cycle, reason), ms)
  }

  save(): void {
    const f = this.frame
    if (this.number > 0 && f.rendered && !this.seeking && (f.position > 0 || f.state === 'completed')) {
      this.onSave(this.number, f.position, f.duration, f.state === 'completed')
      this.lastSave = Date.now()
    }
  }

  private async release(p: media.AVPlayer, file?: fs.File): Promise<void> {
    try {
      await p.release()
    } catch (_) {
    } finally {
      if (file) {
        try {
          fs.closeSync(file)
        } catch (_) {
        }
      }
    }
  }

  // Rotation can replace XComponent's surface without changing the episode.
  detachSurface(): void {
    if (this.number <= 0) {
      return
    }
    const f = this.frame
    const position = this.seeking ? this.target : (f.rendered || f.position > 0 ? f.position : this.restore)
    const resume: Checkpoint = { episode: this.number, position: f.state === 'completed' ? 0 : position,
      autoplay: this.desired && !this.suspended }
    this.close()
    this.detached = resume
  }

  close(): void {
    this.scrubbing = false
    this.detached = undefined
    this.save()
    this.generation++
    this.desired = false
    this.clearTimers()
    const p = this.player
    const file = this.file
    this.player = undefined
    this.file = undefined
    this.number = 0
    if (p) {
      this.retiring = this.release(p, file)
    }
  }

  private fail(cycle: number, msg: string): void {
    if (cycle !== this.generation) {
      return
    }
    const failedEpisode = !this.frame.rendered && !this.suspended && this.desired ? this.number : 0
    this.close()
    this.frame.state = 'error'
    this.frame.message = msg
    this.notify()
    if (failedEpisode > 0) {
      this.onStartupFailure(failedEpisode)
    }
  }

  async open(link: MediaLink, surface: string, n: number, position: number, rate: number = 1): Promise<void> {
    const checkpoint = this.detached?.episode === n ? this.detached : undefined
    this.close()
    const cycle = this.generation
    this.frame = idleFrame()
    this.seeking = false
    this.desired = !this.suspended && (checkpoint?.autoplay ?? true)
    this.restore = Math.max(0, checkpoint?.position ?? position)
    this.rate = rate
    this.number = n
    this.lastSave = 0
    this.notify()
    this.guard(24000, '等待视频超时，请检查网络或更换来源。')
    try {
      await this.retiring
      if (cycle !== this.generation) {
        return
      }
      if (!canIUse('SystemCapability.Multimedia.Media.AVPlayer')) {
        this.fail(cycle, '系统播放器暂不可用。')
        return
      }
      const p = await media.createAVPlayer()
      if (cycle !== this.generation) {
        await this.release(p)
        return
      }
      this.player = p
      this.observe(p, cycle, surface)
      if (link.local) {
        try {
          await fileShare.activatePermission([policy(link.url)])
        } catch (_) {
          // The original picker grant may still be valid even if persistence is unsupported.
        }
        if (cycle !== this.generation) {
          return
        }
        const file = fs.openSync(link.url, fs.OpenMode.READ_ONLY)
        this.file = file
        const total = fs.statSync(file.fd).size
        if (total <= 0) {
          throw new Error('Empty file')
        }
        p.fdSrc = { fd: file.fd, offset: 0, length: total }
      } else if (link.referer) {
        if (!canIUse('SystemCapability.Multimedia.Media.Core')) {
          this.fail(cycle, '系统暂不支持该视频源的请求头，请选择其他来源。')
          return
        }
        const headers: Record<string, string> = { 'Referer': link.referer }
        const source = media.createMediaSourceWithUrl(link.url, headers)
        await p.setMediaSource(source)
      } else {
        p.url = link.url
      }
    } catch (_) {
      this.fail(cycle, link.local ? '文件已移动或访问授权失效，请重新选择视频。' : '地址不可用，请检查网络或更换来源。')
    }
  }

  private observe(p: media.AVPlayer, cycle: number, surface: string): void {
    p.on('error', (err: BusinessError) => {
      this.fail(cycle, '无法播放，请检查链接、文件或编码。错误码 ' + err.code.toString())
    })
    p.on('stateChange', (state: media.AVPlayerState) => {
      if (cycle === this.generation) {
        this.changeState(p, cycle, surface, state)
      }
    })
    p.on('playbackRateDone', (rate: number) => {
      if (cycle === this.generation) {
        this.onRate(rate)
      }
    })
    p.on('durationUpdate', (ms: number) => {
      if (cycle === this.generation && ms > 0) {
        this.frame.duration = ms
        this.notify()
      }
    })
    p.on('startRenderFrame', () => {
      if (cycle === this.generation) {
        if (!this.frame.rendered) {
          this.frame.rendered = true
          this.onFirstFrame(this.number)
        }
        this.frame.message = ''
        this.watchProgress()
        if (p.state === 'playing') {
          this.guard(25000, '视频长时间没有继续播放，请重试或更换来源。')
        } else {
          clearTimeout(this.timeout)
        }
        this.notify()
      }
    })
    p.on('timeUpdate', (ms: number) => {
      if (cycle !== this.generation || this.seeking || ms < 0 || this.frame.state === 'completed' ||
        this.frame.state === 'loading') {
        return
      }
      if (this.frame.state === 'playing' && ms !== this.frame.position && this.frame.rendered) {
        this.guard(25000, '视频长时间没有继续播放，请重试或更换来源。')
      }
      const moved = ms !== this.frame.position
      this.frame.position = ms
      if (moved) {
        this.watchProgress()
      }
      if (Date.now() - this.lastSave >= 5000) {
        this.save()
      }
      this.notify()
    })
    p.on('seekDone', (ms: number) => {
      if (cycle !== this.generation || !this.seeking) {
        return
      }
      this.seeking = false
      clearTimeout(this.seekTimer)
      if (ms >= 0) {
        const actual = p.currentTime
        this.frame.position = Number.isFinite(actual) && actual >= 0 ? actual : ms
        this.save()
      }
      this.frame.message = ''
      this.watchProgress()
      if (p.state === 'prepared' && (!this.desired || this.suspended)) {
        clearTimeout(this.timeout)
      }
      this.notify()
      if (this.desired && !this.suspended && p.state === 'prepared') {
        this.play(p, cycle)
      }
    })
    p.on('audioInterrupt', (event: audio.InterruptEvent) => {
      if (cycle !== this.generation) {
        return
      }
      if (!canIUse('SystemCapability.Multimedia.Audio.Renderer') ||
        event.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
        event.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP ||
        event.hintType === audio.InterruptHint.INTERRUPT_HINT_DUCK) {
        this.pause()
      }
    })
  }

  private async changeState(p: media.AVPlayer, cycle: number, surface: string, state: media.AVPlayerState): Promise<void> {
    try {
      if (state === 'initialized') {
        p.surfaceId = surface
        await p.prepare()
        return
      }
      if (state === 'prepared') {
        if (p.duration > 0) {
          this.frame.duration = p.duration
        }
        this.frame.state = 'paused'
        this.frame.message = ''
        if (this.rate !== 1 && !this.setRate(this.rate)) {
          this.onRate(1)
        }
        if (this.restore > 0 && this.restore < this.frame.duration) {
          this.seek(this.restore)
        } else if (this.desired && !this.suspended) {
          this.play(p, cycle)
        } else {
          clearTimeout(this.timeout)
        }
      } else if (state === 'playing') {
        this.frame.state = 'playing'
        this.watchProgress()
        if (!this.desired || this.suspended) {
          this.pause()
          return
        }
        this.guard(25000, '视频没有出画或网络中断，请重试或更换来源。')
      } else if (state === 'paused') {
        this.cancelStall()
        this.desired = false
        this.frame.state = 'paused'
        clearTimeout(this.timeout)
        this.save()
      } else if (state === 'completed') {
        this.desired = false
        this.seeking = false
        this.clearTimers()
        this.frame.state = 'completed'
        this.frame.position = this.frame.duration
        this.save()
      } else if (state === 'stopped' || state === 'error') {
        this.fail(cycle, '播放已中断，重试可从已保存的位置继续。')
        return
      }
      this.notify()
    } catch (_) {
      this.fail(cycle, '系统播放器无法准备此视频，请重试或检查编码。')
    }
  }

  private async play(p: media.AVPlayer, cycle: number): Promise<void> {
    try {
      await p.play()
    } catch (_) {
      this.fail(cycle, '无法开始播放，请重试。')
    }
  }

  pause(): void {
    this.cancelStall()
    this.desired = false
    if (this.detached) {
      this.detached.autoplay = false
    }
    if (this.player?.state === 'prepared') {
      clearTimeout(this.timeout)
    }
    this.save()
    const p = this.player
    if (p && p.state === 'playing') {
      const cycle = this.generation
      p.pause().catch(() => this.fail(cycle, '播放已中断，请重新打开。'))
    }
  }

  background(value: boolean): void {
    this.suspended = value
    if (value) {
      this.pause()
    }
  }

  toggle(): void {
    const p = this.player
    if (!p || this.suspended) {
      return
    }
    if (p.state === 'playing') {
      this.pause()
    } else if (p.state === 'paused' || p.state === 'prepared' || p.state === 'completed') {
      this.desired = true
      this.play(p, this.generation)
    }
  }

  setRate(rate: number): boolean {
    const player = this.player
    if (!player || !Number.isFinite(rate) || rate < 0.75 || rate > 2 || this.frame.state === 'loading') {
      return false
    }
    try {
      player.setPlaybackRate(rate)
      return true
    } catch (_) {
      return false
    }
  }

  seek(ms: number): void {
    const p = this.player
    if (!p || this.frame.duration <= 0 || this.seeking || this.frame.state === 'loading') {
      return
    }
    const cycle = this.generation
    const value = Math.round(Math.max(0, Math.min(ms, this.frame.duration - 1)))
    this.target = value
    this.cancelStall()
    this.seeking = true
    this.frame.message = '正在定位…'
    this.notify()
    this.seekTimer = setTimeout(() => this.fail(cycle, '此来源无法定位，请重新打开或更换来源。'), 12000)
    try {
      if (canIUse('SystemCapability.Multimedia.Media.Core')) {
        p.seek(value, media.SeekMode.SEEK_CLOSEST)
      } else {
        p.seek(value)
      }
    } catch (_) {
      this.fail(cycle, '此来源不支持跳转，请更换来源。')
    }
  }
}
