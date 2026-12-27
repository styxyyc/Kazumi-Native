import { UIAbility } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { stageWindow } from '../platform/Screen'

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    stageWindow.attach(stage)
    stage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0011, 'Kazumi', 'Load failed (%{public}d)', err.code)
      }
    })
  }

  onBackground(): void {
    AppStorage.setOrCreate('background', true)
  }

  onWindowStageDestroy(): void {
    stageWindow.detach()
  }

  onForeground(): void {
    AppStorage.setOrCreate('background', false)
  }
}
