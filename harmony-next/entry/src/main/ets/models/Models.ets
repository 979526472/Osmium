import { T } from '../common/I18n';

export interface DeviceJson {
  device_id?: string;
  deviceId?: string;
  device_name?: string;
  deviceName?: string;
  raw_device_name?: string;
  custom_name?: string;
  customName?: string;
  note?: string | null;
  tag_color?: string | null;
  os_version?: string;
  osVersion?: string;
  last_ip?: string;
  lastIp?: string;
  is_online?: boolean;
  isOnline?: boolean;
  allow_remote?: boolean;
  allowRemote?: boolean;
  allow_input?: boolean;
  allowInput?: boolean;
  allow_remote_power?: boolean;
  allowRemotePower?: boolean;
  allow_quick_launch?: boolean;
  allowQuickLaunch?: boolean;
  supports_remote_update?: boolean;
  is_being_controlled?: boolean;
  isBeingControlled?: boolean;
  last_active_at?: number | string;
  lastActiveAt?: number | string;
}

export interface QuickAppJson {
  id?: string;
  device_id?: string;
  deviceId?: string;
  device_name?: string;
  deviceName?: string;
  name?: string;
  exe_path?: string;
  exePath?: string;
  allow_remote?: boolean;
  allowRemote?: boolean;
  device_online?: boolean;
  deviceOnline?: boolean;
  allow_quick_launch?: boolean;
  allowQuickLaunch?: boolean;
}

export interface ApiEnvelope {
  ok?: boolean;
  code?: number;
  message?: string;
  error?: string;
  data?: Object;
  devices?: Object;
  apps?: Object;
  challenge?: Object;
}

export interface DevicesData {
  devices?: Object;
}

export interface DeviceUpdateData {
  status?: string;
}

export interface AppsData {
  apps?: Object;
}

export interface LoginData {
  user_id?: string;
  email?: string;
  username?: string;
  avatar_data?: string;
  stoken?: string;
  ltoken?: string;
  stoken_expires_in?: number;
  ltoken_expires_in?: number;
  device_id?: string;
}

export interface LtokenData {
  stoken?: string;
  ltoken?: string;
  stoken_expires_in?: number;
  ltoken_expires_in?: number;
}

export interface ChallengeJson {
  challenge_id?: string;
  challengeId?: string;
  challenge_secret?: string;
  challengeSecret?: string;
  captcha_url?: string;
  captchaUrl?: string;
  poll_url?: string;
  pollUrl?: string;
  expires_in?: number;
  expiresIn?: number;
  state?: string;
}

export class ChallengeInfo {
  challengeId: string = '';
  challengeSecret: string = '';
  captchaUrl: string = '';
  pollUrl: string = '';
  expiresIn: number = 300;
  receivedAt: number = 0;

  static fromJson(raw: ChallengeJson | undefined): ChallengeInfo {
    const info = new ChallengeInfo();
    if (raw === undefined) {
      return info;
    }
    const id = raw.challenge_id !== undefined ? raw.challenge_id : raw.challengeId;
    const secret = raw.challenge_secret !== undefined ? raw.challenge_secret : raw.challengeSecret;
    const captcha = raw.captcha_url !== undefined ? raw.captcha_url : raw.captchaUrl;
    const poll = raw.poll_url !== undefined ? raw.poll_url : raw.pollUrl;
    const expires = raw.expires_in !== undefined ? raw.expires_in : raw.expiresIn;
    info.challengeId = id === undefined ? '' : id.toString();
    info.challengeSecret = secret === undefined ? '' : secret.toString();
    info.captchaUrl = captcha === undefined ? '' : captcha.toString();
    info.pollUrl = poll === undefined ? '' : poll.toString();
    info.expiresIn = expires === undefined ? 300 : expires;
    info.receivedAt = Math.floor(Date.now() / 1000);
    return info;
  }

  isValid(): boolean {
    return this.challengeId.length > 0 && this.challengeSecret.length > 0;
  }
}

export class ChallengeOutcome {
  ok: boolean = false;
  pending: boolean = false;
  networkError: boolean = false;
  message: string = '';
  session: AccountSession | null = null;
}

export class AccountSession {
  userId: string = '';
  email: string = '';
  username: string = '';
  avatarData: string = '';
  stoken: string = '';
  ltoken: string = '';
  stokenExpiresAt: number = 0;
  ltokenExpiresAt: number = 0;
  isDemo: boolean = false;

  isLtokenValid(): boolean {
    // A missing expiry means the session was stored by an older build (or the
    // refresh endpoint omitted expires_in). Treat the token as usable and let
    // the server reject it with 401 instead of refreshing on every screen.
    return this.ltoken.length > 0 &&
      (this.ltokenExpiresAt === 0 || this.ltokenExpiresAt > Math.floor(Date.now() / 1000) + 30);
  }

  isStokenValid(): boolean {
    return this.stoken.length > 0 && this.stokenExpiresAt > Math.floor(Date.now() / 1000);
  }

  displayName(): string {
    if (this.username.trim().length > 0) {
      return this.username.trim();
    }
    if (this.email.trim().length > 0) {
      return this.email.split('@')[0];
    }
    return 'Osmium 用户';
  }

  initial(): string {
    const name = this.displayName();
    return name.length > 0 ? name.substring(0, 1).toUpperCase() : 'O';
  }

  toJson(): string {
    return JSON.stringify(this);
  }

  static fromJson(text: string): AccountSession | null {
    if (text.length === 0) {
      return null;
    }
    try {
      const raw = JSON.parse(text) as AccountSession;
      const session = new AccountSession();
      session.userId = raw.userId === undefined ? '' : raw.userId;
      session.email = raw.email === undefined ? '' : raw.email;
      session.username = raw.username === undefined ? '' : raw.username;
      session.avatarData = raw.avatarData === undefined ? '' : raw.avatarData;
      session.stoken = raw.stoken === undefined ? '' : raw.stoken;
      session.ltoken = raw.ltoken === undefined ? '' : raw.ltoken;
      session.stokenExpiresAt = raw.stokenExpiresAt === undefined ? 0 : raw.stokenExpiresAt;
      session.ltokenExpiresAt = raw.ltokenExpiresAt === undefined ? 0 : raw.ltokenExpiresAt;
      session.isDemo = raw.isDemo === true;
      return session;
    } catch (e) {
      return null;
    }
  }

  static demo(): AccountSession {
    const session = new AccountSession();
    session.userId = 'demo-harmony';
    session.username = 'Osmium 玩家';
    session.email = 'demo@osmiumremote.org';
    session.stoken = 'demo';
    session.ltoken = 'demo';
    session.stokenExpiresAt = Math.floor(Date.now() / 1000) + 86400;
    session.ltokenExpiresAt = Math.floor(Date.now() / 1000) + 86400;
    session.isDemo = true;
    return session;
  }
}

export class Device {
  deviceId: string = '';
  deviceName: string = '';
  customName: string = '';
  note: string = '';
  tagColor: string = '';
  osVersion: string = 'Windows';
  lastIp: string = '';
  isOnline: boolean = false;
  allowRemote: boolean = true;
  allowInput: boolean = true;
  allowRemotePower: boolean = false;
  allowQuickLaunch: boolean = false;
  supportsRemoteUpdate: boolean = false;
  isBeingControlled: boolean = false;
  lastActiveAt: number = 0;
  isDemo: boolean = false;
  tags: string[] = [];

  displayName(): string {
    if (this.customName.trim().length > 0) {
      return this.customName.trim();
    }
    if (this.deviceName.trim().length > 0) {
      return this.deviceName.trim();
    }
    if (this.deviceId.length > 0) {
      return this.deviceId;
    }
    return T.t('未命名设备');
  }

  isComputer(): boolean {
    const lower = this.osVersion.toLowerCase();
    return !(lower.includes('android') || lower.includes('ios') || lower.includes('harmonyos'));
  }

  connectionHint(): string {
    if (!this.allowRemote) return '远程控制已关闭';
    return this.allowInput ? '' : '开始观看';
  }

  statusText(lang: string = ''): string {
    const l = lang.length > 0 ? lang : T.current();
    if (this.isBeingControlled) {
      return T.tl('正在被控制', l);
    }
    return this.isOnline ? T.tl('在线', l) : T.tl('离线', l);
  }

  lastActiveText(lang: string = ''): string {
    const l = lang.length > 0 ? lang : T.current();
    if (this.isOnline) {
      return T.tl('刚刚活跃', l);
    }
    if (this.lastActiveAt <= 0) {
      return T.tl('很久未连接', l);
    }
    const diff = Math.floor(Date.now() / 1000) - this.lastActiveAt;
    if (diff < 60) {
      return T.tl('刚刚', l);
    }
    if (diff < 3600) {
      return T.fl('{0} 分钟前', l, Math.floor(diff / 60).toString());
    }
    if (diff < 86400) {
      return T.fl('{0} 小时前', l, Math.floor(diff / 3600).toString());
    }
    return T.fl('{0} 天前', l, Math.floor(diff / 86400).toString());
  }

  tagText(lang: string = ''): string {
    const l = lang.length > 0 ? lang : T.current();
    if (!this.isOnline) {
      return T.tl('离线', l);
    }
    if (this.tags.length > 0) {
      return this.tags.join(' · ');
    }
    return this.isComputer() ? T.tl('Windows · 远程桌面', l) : T.tl('移动设备', l);
  }

  static fromJson(json: DeviceJson): Device {
    const device = new Device();
    const id = json.device_id !== undefined ? json.device_id : json.deviceId;
    device.deviceId = id === undefined || id === null ? '' : id.toString();
    const name = json.device_name !== undefined ? json.device_name : json.deviceName;
    device.deviceName = name === undefined || name === null ? '' : name.toString();
    const custom = json.custom_name !== undefined ? json.custom_name : json.customName;
    // The server sends null for an unset custom name, so guard both null and
    // undefined before calling toString().
    device.customName = custom === undefined || custom === null ? '' : custom.toString();
    device.note = json.note ?? '';
    device.tagColor = json.tag_color ?? '';
    const os = json.os_version !== undefined ? json.os_version : json.osVersion;
    device.osVersion = os === undefined || os === null ? 'Windows' : os.toString();
    const ip = json.last_ip !== undefined ? json.last_ip : json.lastIp;
    device.lastIp = ip === undefined || ip === null ? '' : ip.toString();
    device.isOnline = json.is_online === true || json.isOnline === true;
    device.allowRemote = !(json.allow_remote === false || json.allowRemote === false);
    device.allowInput = !(json.allow_input === false || json.allowInput === false);
    device.allowRemotePower = json.allow_remote_power === true || json.allowRemotePower === true;
    device.allowQuickLaunch = json.allow_quick_launch === true || json.allowQuickLaunch === true;
    device.supportsRemoteUpdate = json.supports_remote_update === true;
    device.isBeingControlled = json.is_being_controlled === true || json.isBeingControlled === true;
    const rawActive = json.last_active_at !== undefined ? json.last_active_at : json.lastActiveAt;
    device.lastActiveAt = Device.parseTimestamp(rawActive);
    device.tags = device.buildTags();
    return device;
  }

  toJson(): string {
    // Stored locally so a cold start can paint the last known list before the
    // network settles. Timestamps stay in epoch seconds; fromJson normalizes
    // both seconds and milliseconds.
    const json: DeviceJson = {
      device_id: this.deviceId,
      device_name: this.deviceName,
      custom_name: this.customName,
      os_version: this.osVersion,
      last_ip: this.lastIp,
      is_online: this.isOnline,
      allow_remote: this.allowRemote,
      allow_input: this.allowInput,
      allow_remote_power: this.allowRemotePower,
      allow_quick_launch: this.allowQuickLaunch,
      supports_remote_update: this.supportsRemoteUpdate,
      is_being_controlled: this.isBeingControlled,
      last_active_at: this.lastActiveAt
    };
    return JSON.stringify(json);
  }

  static parseTimestamp(raw: number | string | undefined): number {
    if (raw === undefined || raw === null) {
      return 0;
    }
    if (typeof raw === 'number') {
      // The device API reports last_active_at in milliseconds, while the rest
      // of the client stores epoch seconds.
      return raw > 100000000000 ? Math.floor(raw / 1000) : Math.floor(raw);
    }
    const parsed = Number(raw);
    if (!Number.isNaN(parsed) && parsed > 0) {
      return parsed > 100000000000 ? Math.floor(parsed / 1000) : Math.floor(parsed);
    }
    const date = Date.parse(raw);
    if (!Number.isNaN(date)) {
      return Math.floor(date / 1000);
    }
    return 0;
  }

  buildTags(): string[] {
    const tags: string[] = [];
    if (this.isOnline) {
      tags.push('P2P');
    }
    if (this.allowQuickLaunch) {
      tags.push(T.t('快启'));
    }
    if (this.isComputer()) {
      tags.push('4K');
    }
    return tags;
  }

  static demoList(): Device[] {
    const first = new Device();
    first.deviceId = '538 204 917';
    first.deviceName = '书房主机';
    first.osVersion = 'Windows 11 · RTX 4080';
    first.isOnline = true;
    first.allowRemotePower = true;
    first.allowQuickLaunch = true;
    first.isDemo = true;
    first.tags = ['P2P 直连', '4K', '120 FPS'];

    const second = new Device();
    second.deviceId = '742 991 305';
    second.deviceName = 'MacBook Pro';
    second.osVersion = 'macOS 15 · M3 Max';
    second.isOnline = true;
    second.allowQuickLaunch = true;
    second.isDemo = true;
    second.tags = ['IPv6', '2K', '60 FPS'];

    const third = new Device();
    third.deviceId = '206 418 733';
    third.deviceName = '工作室 PC';
    third.osVersion = 'Windows 10 · RTX 3070';
    third.isOnline = false;
    third.lastActiveAt = Math.floor(Date.now() / 1000) - 7200;
    third.isDemo = true;
    third.tags = ['离线'];

    return [first, second, third];
  }
}

export class HistoryEntry {
  deviceId: string = '';
  deviceName: string = '';
  accessCode: string = '';
  sameAccount: boolean = true;
  lastConnectedAt: number = 0;

  toJson(): string {
    return JSON.stringify(this);
  }

  static fromJson(text: string): HistoryEntry | null {
    try {
      const raw = JSON.parse(text) as HistoryEntry;
      const entry = new HistoryEntry();
      entry.deviceId = raw.deviceId === undefined ? '' : raw.deviceId;
      entry.deviceName = raw.deviceName === undefined ? '' : raw.deviceName;
      entry.accessCode = raw.accessCode === undefined ? '' : raw.accessCode;
      entry.sameAccount = raw.sameAccount !== false;
      entry.lastConnectedAt = raw.lastConnectedAt === undefined ? 0 : raw.lastConnectedAt;
      return entry;
    } catch (e) {
      return null;
    }
  }
}

export class QuickApp {
  id: string = '';
  userId: string = '';
  exePath: string = '';
  allowed: boolean = false;
  name: string = '';
  deviceId: string = '';
  deviceName: string = '';
  category: string = '办公';
  glyph: string = '';
  icon: string = 'grid';
  colorA: string = '#0A59F7';
  colorB: string = '#4C8DFF';
  online: boolean = true;

  static canLaunch(app: QuickApp, host: Device | undefined, userId: string): boolean {
    return host !== undefined && userId.length > 0 && app.userId === userId && app.allowed && app.online &&
      app.id.length > 0 && app.exePath.length > 0 && host.isOnline &&
      host.allowQuickLaunch && host.allowRemote && !host.isBeingControlled;
  }

  static demoList(): QuickApp[] {
    const list: QuickApp[] = [];
    list.push(QuickApp.make('chrome', 'Chrome', '书房主机', '538 204 917', '办公', 'C', 'globe', '#4285F4', '#34A853'));
    list.push(QuickApp.make('steam', 'Steam', '书房主机', '538 204 917', '游戏', 'S', 'gamepad', '#1B2838', '#2A475E'));
    list.push(QuickApp.make('vscode', 'VS Code', 'MacBook Pro', '742 991 305', '办公', 'VS', 'terminal', '#007ACC', '#2AA7F7'));
    list.push(QuickApp.make('photoshop', 'Photoshop', '书房主机', '538 204 917', '设计', 'Ps', 'edit', '#001E36', '#31A8FF'));
    list.push(QuickApp.make('blender', 'Blender', '书房主机', '538 204 917', '设计', 'B', 'layers', '#EA7600', '#F5A623'));
    list.push(QuickApp.make('spotify', 'Spotify', 'MacBook Pro', '742 991 305', '娱乐', '♪', 'volume', '#1DB954', '#23E065'));
    list.push(QuickApp.make('terminal', 'Terminal', 'MacBook Pro', '742 991 305', '办公', '>_', 'terminal', '#1C1C1E', '#3A3A3C'));
    list.push(QuickApp.make('explorer', '文件管理', '书房主机', '538 204 917', '办公', '', 'folder', '#FFB900', '#FFD966'));
    list.push(QuickApp.make('obs', 'OBS Studio', '工作室 PC', '206 418 733', '工具', 'O', 'video', '#302E31', '#6B6B70'));
    list.push(QuickApp.make('figma', 'Figma', 'MacBook Pro', '742 991 305', '设计', 'F', 'pen', '#A259FF', '#F24E1E'));
    return list;
  }

  static make(id: string, name: string, deviceName: string, deviceId: string, category: string,
    glyph: string, icon: string, colorA: string, colorB: string): QuickApp {
    const app = new QuickApp();
    app.id = id;
    app.name = name;
    app.deviceName = deviceName;
    app.deviceId = deviceId;
    app.category = category;
    app.glyph = glyph;
    app.icon = icon;
    app.colorA = colorA;
    app.colorB = colorB;
    app.online = true;
    return app;
  }
}

export class SessionParams {
  deviceId: string = '';
  deviceName: string = '';
  accessCode: string = '';
  sameAccount: boolean = true;
  viewOnly: boolean = false;
  quickApp: QuickApp | null = null;

  static fromObject(raw: Object | undefined): SessionParams {
    const params = new SessionParams();
    if (raw === undefined) {
      return params;
    }
    const obj = raw as SessionParams;
    params.deviceId = obj.deviceId === undefined ? '' : obj.deviceId;
    params.deviceName = obj.deviceName === undefined ? '' : obj.deviceName;
    params.accessCode = obj.accessCode === undefined ? '' : obj.accessCode;
    params.sameAccount = obj.sameAccount !== false;
    params.viewOnly = obj.viewOnly === true;
    params.quickApp = obj.quickApp ?? null;
    return params;
  }
}

export class LoginOutcome {
  ok: boolean = false;
  message: string = '';
  need2fa: boolean = false;
  twoFaToken: string = '';
  challenge: ChallengeInfo | null = null;
  session: AccountSession | null = null;
}

export class DeviceListOutcome {
  ok: boolean = false;
  message: string = '';
  rateLimited: boolean = false;
  devices: Device[] = [];
}

export class QuickAppOutcome {
  ok: boolean = false;
  message: string = '';
  rateLimited: boolean = false;
  apps: QuickApp[] = [];
}

export class DockItem {
  label: string = '';
  icon: string = '';
  activeIcon: string = '';

  constructor(label: string, icon: string, activeIcon: string) {
    this.label = label;
    this.icon = icon;
    this.activeIcon = activeIcon;
  }
}

export class SettingOption {
  label: string = '';
  value: string = '';

  constructor(label: string, value: string) {
    this.label = label;
    this.value = value;
  }
}
