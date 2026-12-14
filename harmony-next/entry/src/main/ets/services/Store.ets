import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AccountSession, Device, DeviceJson, HistoryEntry } from '../models/Models';
import { Languages } from '../common/I18n';

export class Store {
  private static pref: preferences.Preferences | null = null;

  static init(context: common.UIAbilityContext): void {
    try {
      Store.pref = preferences.getPreferencesSync(context, { name: 'osmium_store' });
    } catch (e) {
      Store.pref = null;
    }

    AppStorage.setOrCreate('isDark', Store.getBool('isDark', false));
    AppStorage.setOrCreate('themeMode', Store.getString('themeMode', 'system'));
    AppStorage.setOrCreate('fps', Store.getNumber('fps', 60));
    AppStorage.setOrCreate('resolution', Store.getString('resolution', '1080p'));
    AppStorage.setOrCreate('codec', Store.getString('codec', '自动'));
    AppStorage.setOrCreate('bitrate', Store.getString('bitrate', '自动'));
    AppStorage.setOrCreate('bitrateMbps', Store.getNumber('bitrateMbps', 0));
    AppStorage.setOrCreate('osd', Store.getString('osd', '标准'));
    AppStorage.setOrCreate('controlMode', Store.getString('controlMode', '屏幕点控'));
    AppStorage.setOrCreate('haptics', Store.getBool('haptics', true));
    AppStorage.setOrCreate('clipboard', Store.getBool('clipboard', true));
    AppStorage.setOrCreate('audio', Store.getBool('audio', true));
    AppStorage.setOrCreate('encryption', Store.getBool('encryption', true));
    AppStorage.setOrCreate('hdr', Store.getBool('hdr', false));
    AppStorage.setOrCreate('yuv444', Store.getBool('yuv444', false));
    AppStorage.setOrCreate('relayOnly', Store.getBool('relayOnly', false));
    AppStorage.setOrCreate('conservativeNat', Store.getBool('conservativeNat', false));
    AppStorage.setOrCreate('remoteChat', Store.getBool('remoteChat', true));
    AppStorage.setOrCreate('autoKeyboard', Store.getBool('autoKeyboard', true));
    AppStorage.setOrCreate('pinchZoom', Store.getBool('pinchZoom', true));
    AppStorage.setOrCreate('magnifier', Store.getBool('magnifier', true));
    AppStorage.setOrCreate('mouseBar', Store.getBool('mouseBar', true));
    AppStorage.setOrCreate('remember_access', Store.getBool('remember_access', true));
    AppStorage.setOrCreate('host_allowed', Store.getBool('host_allowed', false));
    AppStorage.setOrCreate('hostState', 'off');
    AppStorage.setOrCreate('hostDetail', '');
    AppStorage.setOrCreate('hostDeviceCode', '');
    AppStorage.setOrCreate('hostLastClient', '');
    AppStorage.setOrCreate('a11yConnected', false);
    AppStorage.setOrCreate('serverUrl', Store.getString('serverUrl', 'wss://api.osmiumremote.org'));
    AppStorage.setOrCreate('topSafeArea', Store.getNumber('topSafeArea', 0));
    AppStorage.setOrCreate('bottomSafeArea', Store.getNumber('bottomSafeArea', 0));
    AppStorage.setOrCreate('loggedIn', false);
    const account = Store.loadSession();
    AppStorage.setOrCreate('messageCenterOwner', account && !account.isDemo ? account.userId : '');
    AppStorage.setOrCreate('userName', '访客');
    AppStorage.setOrCreate('userEmail', '');
    AppStorage.setOrCreate('avatarText', 'O');

    // The dictionary-based localisation layer switches instantly, so the
    // selected language is a normal preference rather than a system config.
    const savedLang = Store.getString('lang', '');
    const explicit = Store.getBool('langExplicit', false);
    const lang = (explicit && savedLang.length > 0) ? Languages.normalize(savedLang) : Languages.detectSystem();
    AppStorage.setOrCreate('lang', lang);
    AppStorage.setOrCreate('langExplicit', explicit);

    // Liquid glass quality tier: 0 off, 1 smooth, 2 balanced, 3 ultra.
    AppStorage.setOrCreate('glassLevel', Store.getNumber('glassLevel', 2));
  }

  static getBool(key: string, fallback: boolean): boolean {
    if (Store.pref === null) {
      return fallback;
    }
    try {
      return Store.pref.getSync(key, fallback) as boolean;
    } catch (e) {
      return fallback;
    }
  }

  static setBool(key: string, value: boolean): void {
    AppStorage.setOrCreate(key, value);
    if (Store.pref !== null) {
      try {
        Store.pref.putSync(key, value);
        Store.pref.flush();
      } catch (e) {
      }
    }
  }

  static getString(key: string, fallback: string): string {
    if (Store.pref === null) {
      return fallback;
    }
    try {
      return Store.pref.getSync(key, fallback) as string;
    } catch (e) {
      return fallback;
    }
  }

  static setString(key: string, value: string): void {
    AppStorage.setOrCreate(key, value);
    if (Store.pref !== null) {
      try {
        Store.pref.putSync(key, value);
        Store.pref.flush();
      } catch (e) {
      }
    }
  }

  static getNumber(key: string, fallback: number): number {
    if (Store.pref === null) {
      return fallback;
    }
    try {
      return Store.pref.getSync(key, fallback) as number;
    } catch (e) {
      return fallback;
    }
  }

  static setNumber(key: string, value: number): void {
    AppStorage.setOrCreate(key, value);
    if (Store.pref !== null) {
      try {
        Store.pref.putSync(key, value);
        Store.pref.flush();
      } catch (e) {
      }
    }
  }

  static loadSession(): AccountSession | null {
    return AccountSession.fromJson(Store.getString('account_session', ''));
  }

  static saveSession(session: AccountSession | null): void {
    if (session === null) {
      Store.setString('account_session', '');
      AppStorage.setOrCreate('messageCenterOwner', '');
      AppStorage.setOrCreate('messageCenterHasNew', false);
      Store.setBool('loggedIn', false);
      Store.setString('userName', '访客');
      Store.setString('userEmail', '');
      Store.setString('avatarText', 'O');
      return;
    }
    Store.setString('account_session', session.toJson());
    AppStorage.setOrCreate('messageCenterOwner', session.isDemo ? '' : session.userId);
    Store.setBool('loggedIn', true);
    Store.setString('userName', session.displayName());
    Store.setString('userEmail', session.email);
    Store.setString('avatarText', session.initial());
  }

  static loadDevices(): Device[] {
    const text = Store.getString('device_cache', '');
    if (text.length === 0) {
      return [];
    }
    const list: Device[] = [];
    try {
      const raw = JSON.parse(text) as DeviceJson[];
      for (let i = 0; i < raw.length; i++) {
        const device = Device.fromJson(raw[i]);
        if (device.deviceId.length > 0) {
          list.push(device);
        }
      }
    } catch (e) {
      return [];
    }
    return list;
  }

  static saveDevices(devices: Device[]): void {
    const items: string[] = [];
    for (let i = 0; i < devices.length; i++) {
      if (!devices[i].isDemo) {
        items.push(devices[i].toJson());
      }
    }
    Store.setString('device_cache', '[' + items.join(',') + ']');
  }

  static clearDevices(): void {
    Store.setString('device_cache', '');
    Store.setNumber('devices_synced_at', 0);
  }

  private static historyKey(userId: string, isDemo: boolean): string {
    return 'connection_history:' + (isDemo ? 'demo:' : 'user:') + userId;
  }

  static loadHistory(): HistoryEntry[] {
    // The old, unscoped list could contain access codes.
    if (Store.getString('connection_history', '')) Store.setString('connection_history', '');
    const account = Store.loadSession();
    if (!account || !account.userId) return [];
    const text = Store.getString(Store.historyKey(account.userId, account.isDemo), '');
    if (!text) return [];
    try {
      const entries = JSON.parse(text) as HistoryEntry[];
      return entries.map((entry: HistoryEntry) => HistoryEntry.copy(entry));
    } catch (e) {
      return [];
    }
  }

  static saveHistory(history: HistoryEntry[]): void {
    const account = Store.loadSession();
    if (!account || !account.userId) return;
    const entries = history.map((entry: HistoryEntry) => HistoryEntry.copy(entry));
    Store.setString(Store.historyKey(account.userId, account.isDemo), JSON.stringify(entries));
  }

  static addHistory(entry: HistoryEntry): void {
    const list = Store.loadHistory();
    const next: HistoryEntry[] = [];
    next.push(entry);
    for (let i = 0; i < list.length; i++) {
      if (list[i].deviceId !== entry.deviceId && next.length < 12) {
        next.push(list[i]);
      }
    }
    Store.saveHistory(next);
  }

  static clearHistory(): void {
    Store.saveHistory([]);
  }

  static resetSettings(): void {
    Store.setNumber('glassLevel', 2);
    Store.setString('themeMode', 'system');
    Store.setNumber('fps', 60);
    Store.setString('resolution', '1080p');
    Store.setString('codec', '自动');
    Store.setString('bitrate', '自动');
    Store.setNumber('bitrateMbps', 0);
    Store.setString('osd', '标准');
    Store.setString('controlMode', '屏幕点控');
    Store.setBool('haptics', true);
    Store.setBool('clipboard', true);
    Store.setBool('audio', true);
    Store.setBool('encryption', true);
    Store.setBool('hdr', false);
    Store.setBool('yuv444', false);
    Store.setBool('relayOnly', false);
    Store.setBool('conservativeNat', false);
    Store.setBool('remoteChat', true);
    Store.setBool('autoKeyboard', true);
    Store.setBool('pinchZoom', true);
    Store.setBool('magnifier', true);
    Store.setString('serverUrl', 'wss://api.osmiumremote.org');
  }
}
