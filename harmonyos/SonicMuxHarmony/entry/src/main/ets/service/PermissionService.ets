import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';

export class PermissionService {
  static async requestBluetooth(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const manager = abilityAccessCtrl.createAtManager();
      const permission = 'ohos.permission.ACCESS_BLUETOOTH' as Permissions;
      const result = await manager.requestPermissionsFromUser(context, [permission]);
      return result.authResults.length > 0 &&
        result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (error) {
      console.warn(`Bluetooth permission request failed: ${error}`);
      return false;
    }
  }
}
