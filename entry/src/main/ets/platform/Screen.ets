import { window } from '@kit.ArkUI'

class StageWindow {
  private current?: window.Window
  private original: window.Orientation = window.Orientation.AUTO_ROTATION_RESTRICTED
  private chain: Promise<void> = Promise.resolve()

  attach(stage: window.WindowStage): void {
    try {
      const main = stage.getMainWindowSync()
      this.current = main
      this.original = main.getPreferredOrientation()
      main.setWindowLayoutFullScreen(false).catch(() => {})
    } catch (_) {
    }
  }

  detach(): void {
    this.current = undefined
  }

  keepOn(playing: boolean): void {
    this.current?.setWindowKeepScreenOn(playing).catch(() => {})
  }

  landscape(full: boolean): void {
    const main = this.current
    if (!main) {
      return
    }
    this.chain = this.chain.then(async () => {
      if (this.current !== main) {
        return
      }
      await main.setPreferredOrientation(full ? window.Orientation.AUTO_ROTATION_LANDSCAPE : this.original).catch(() => {})
      await main.setWindowLayoutFullScreen(full).catch(() => {})
      if (full) {
        await main.setWindowSystemBarEnable([]).catch(() => {})
      } else {
        await main.setWindowSystemBarEnable(['status', 'navigation']).catch(() => {})
      }
    }).catch(() => {})
  }
}

export const stageWindow = new StageWindow()
