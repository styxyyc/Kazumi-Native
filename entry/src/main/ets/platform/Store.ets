import { fileIo as fs, fileShare, picker } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { Feed } from '../core/Catalog'
import { Library, emptyLibrary, Binding, direct } from '../core/Model'
import { policy } from './Playback'

function exists(path: string): boolean {
  try {
    return fs.accessSync(path)
  } catch (_) {
    return false
  }
}

function write(path: string, content: string): boolean {
  try {
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      const bytes = new util.TextEncoder().encodeInto(content)
      if (fs.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) {
        return false
      }
      fs.fsyncSync(file.fd)
      return true
    } finally {
      fs.closeSync(file)
    }
  } catch (_) {
    return false
  }
}

function readLibrary(file: string): Library {
  let db: Library
  try {
    db = JSON.parse(fs.readTextSync(file)) as Library
  } catch (_) {
    throw new Error('片库文件不可读。')
  }
  if (db.version !== 1 || !Array.isArray(db.entries) || !Array.isArray(db.rules) || !Array.isArray(db.recent)) {
    throw new Error('无法读取此版本的片库。')
  }
  for (const row of db.entries) {
    if (!row.show?.id || typeof row.show.title !== 'string' || !Array.isArray(row.tracks) ||
      !Array.isArray(row.bindings) || !Array.isArray(row.episodes)) {
      throw new Error('片库条目不完整。')
    }
  }
  return db
}

export class Store {
  private file: string = ''
  private feed: string = ''
  private recovered: boolean = false
  private safe: boolean = false
  warning: string = ''

  load(dir: string, cache: string): Library {
    this.file = dir + '/library.json'
    this.feed = cache + '/discovery.json'
    this.warning = ''
    this.recovered = false
    this.safe = false
    const backup = this.file + '.prev'
    if (!dir || !exists(dir)) {
      this.warning = '存储尚不可用，本次更改可能无法保留。'
      return emptyLibrary()
    }
    if (exists(this.file)) {
      try {
        const library = readLibrary(this.file)
        this.safe = true
        return library
      } catch (_) {
        this.recovered = true
      }
    }
    if (exists(backup)) {
      try {
        const library = readLibrary(backup)
        this.warning = '已从上一份片库恢复。'
        this.safe = true
        this.recovered = true
        return library
      } catch (_) {
        this.recovered = true
      }
    }
    this.safe = !this.recovered
    if (!this.safe) {
      this.warning = '片库无法读取，原文件已保留，本次更改不会保存。'
    }
    return emptyLibrary()
  }

  save(db: Library): boolean {
    if (!this.safe) {
      return false
    }
    try {
      const staged = this.file + '.new'
      if (!write(staged, JSON.stringify(db))) {
        this.warning = '片库写入不完整，原有记录仍保留。请检查剩余空间。'
        return false
      }
      if (exists(this.file) && !this.recovered) {
        fs.renameSync(this.file, this.file + '.prev')
      }
      fs.renameSync(staged, this.file)
      this.recovered = false
      this.warning = ''
      return true
    } catch (_) {
      this.warning = '片库保存失败，请检查剩余空间后重试。'
      return false
    }
  }

  cachedFeed(): Feed | undefined {
    try {
      if (this.feed && exists(this.feed)) {
        const feed = JSON.parse(fs.readTextSync(this.feed)) as Feed
        if (Array.isArray(feed.days) && Array.isArray(feed.ranked) && Array.isArray(feed.trending)) {
          return feed
        }
      }
    } catch (_) {
    }
    return undefined
  }

  cacheFeed(feed: Feed): void {
    if (!this.feed) {
      return
    }
    try {
      if (write(this.feed + '.new', JSON.stringify(feed))) {
        fs.renameSync(this.feed + '.new', this.feed)
      }
    } catch (_) {
      // A bad discovery cache must not invalidate the user's library.
    }
  }
}

export async function pickFile(ctx: common.UIAbilityContext, json: boolean): Promise<string> {
  const dialog = new picker.DocumentViewPicker(ctx)
  const options = new picker.DocumentSelectOptions()
  options.maxSelectNumber = 1
  options.fileSuffixFilters = json ? ['JSON|.json'] : ['视频|.mp4,.m4v,.mov,.mkv,.ts']
  const result = await dialog.select(options)
  return result[0] ?? ''
}

export function readConfig(uri: string): string {
  try {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY)
    try {
      const size = fs.statSync(file.fd).size
      if (size <= 0 || size > 262144) {
        throw new Error('文件大小不符合要求。')
      }
      const bytes = new ArrayBuffer(size)
      if (fs.readSync(file.fd, bytes) !== size) {
        throw new Error('文件读取不完整。')
      }
      return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(bytes))
    } finally {
      fs.closeSync(file)
    }
  } catch (_) {
    throw new Error('未能读取规则，请选择不超过 256 KiB 的 JSON 文件。')
  }
}

export async function remember(uri: string): Promise<boolean> {
  try {
    await fileShare.persistPermission([policy(uri)])
    return true
  } catch (_) {
    return false
  }
}

export function fileBinding(uri: string, n: number): Binding {
  if (!uri.startsWith('file://')) {
    throw new Error('请选择设备中的本地文件。')
  }
  let title = '本地视频'
  try {
    title = decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1)) || title
  } catch (_) {
  }
  return direct(n, 'file', uri, title)
}
