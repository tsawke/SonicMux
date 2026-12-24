import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

const DOMAIN = 0x534d;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'SonicMux', 'EntryAbility created');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'SonicMux', 'EntryAbility destroyed');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.getMainWindow().then((mainWindow: window.Window) => {
      return mainWindow.setWindowSystemBarProperties({
        statusBarColor: '#0E0F11',
        navigationBarColor: '#0E0F11',
        isStatusBarLightIcon: true,
        isNavigationBarLightIcon: true,
        statusBarContentColor: '#F5F3EE',
        navigationBarContentColor: '#F5F3EE'
      });
    }).catch((error: Error) => {
      hilog.warn(DOMAIN, 'SonicMux', 'Unable to style system bars: %{public}s', error.message);
    });

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'SonicMux', 'Failed to load page: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'SonicMux', 'Main page loaded');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, 'SonicMux', 'Window stage destroyed');
  }

  onForeground(): void {
    hilog.info(DOMAIN, 'SonicMux', 'App foreground');
  }

  onBackground(): void {
    hilog.info(DOMAIN, 'SonicMux', 'App background');
  }
}
