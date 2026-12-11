import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { sonicoreString } from '../SonicoreStrings';

export interface SonicoreServerProfile {
  address: string;
  username: string;
}

const PROFILES_KEY: string = 'server_profiles';

export class SonicoreServerStore {
  static async load(context: common.Context): Promise<SonicoreServerProfile[]> {
    const store: preferences.Preferences = await preferences.getPreferences(context, { name: 'sonicore_servers' });
    const stored: preferences.ValueType = await store.get(PROFILES_KEY, '[]');
    if (typeof stored !== 'string') {
      throw new Error(sonicoreString($r('app.string.err_saved_servers')));
    }
    const profiles: SonicoreServerProfile[] = JSON.parse(stored);
    if (!Array.isArray(profiles)) {
      throw new Error(sonicoreString($r('app.string.err_server_list_format')));
    }
    return profiles;
  }

  static async save(context: common.Context, profiles: SonicoreServerProfile[]): Promise<void> {
    const store: preferences.Preferences = await preferences.getPreferences(context, { name: 'sonicore_servers' });
    await store.put(PROFILES_KEY, JSON.stringify(profiles));
    await store.flush();
  }
}
