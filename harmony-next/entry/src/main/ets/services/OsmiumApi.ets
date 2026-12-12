import { http } from '@kit.NetworkKit';
import { url } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { PROTOCOL_VERSION } from '../common/ProtocolVersion';
import { Store } from './Store';
import {
  AccountSession,
  ApiEnvelope,
  AppsData,
  ChallengeInfo,
  ChallengeJson,
  ChallengeOutcome,
  Device,
  DeviceJson,
  DeviceListOutcome,
  DevicesData,
  DeviceUpdateData,
  LoginData,
  LoginOutcome,
  LtokenData,
  QuickApp,
  QuickAppJson,
  QuickAppOutcome
} from '../models/Models';

const BASE_URL: string = 'https://api.osmiumremote.org';

export class ActionResult {
  ok: boolean = false;
  message: string = '';

  static success(): ActionResult {
    const r = new ActionResult();
    r.ok = true;
    return r;
  }

  static failure(message: string): ActionResult {
    const r = new ActionResult();
    r.ok = false;
    r.message = message;
    return r;
  }
}

class HttpOutcome {
  reachable: boolean = false;
  code: number = 0;
  body: string = '';
  error: string = '';
}

interface UpdateDownloads {
  hap?: string;
  app?: string;
}

export interface ClientUpdate {
  version: string;
  versionCode: number;
  notes: string;
  downloads: UpdateDownloads;
}

export class OsmiumApi {
  // When the server rate-limits the token refresh endpoint, hammering it on
  // every reload only extends the ban. Keep a short local cooldown instead and
  // report the real reason so the UI does not claim the login expired.
  private static refreshBlockedUntil: number = 0;
  private static lastRefreshError: string = '';

  static lastRefreshFailure(): string {
    return OsmiumApi.lastRefreshError;
  }

  static baseUrl(): string {
    return BASE_URL;
  }

  static async messageCenterData(id: number = 0, before: number = 0): Promise<Object> {
    let path = '/api/message-center';
    if (id > 0) path += '/' + id.toString();
    else if (before > 0) path += '?before=' + before.toString();
    const reply = await OsmiumApi.request(BASE_URL + path, http.RequestMethod.GET, '', OsmiumApi.baseHeaders(), 160 * 1024);
    const envelope = OsmiumApi.envelope(reply.body);
    if (reply.code !== 200 || envelope?.ok !== true || envelope.data === undefined || envelope.data === null) {
      throw new Error('Invalid message response');
    }
    return envelope.data;
  }

  static async checkForUpdate(language: string): Promise<ClientUpdate | null> {
    const lang = language === 'zh-Hans' || language === 'zh-Hant' ? 'zh-CN' : 'en-US';
    const reply = await OsmiumApi.send('/api/update?platform=harmonyos&lang=' + lang, http.RequestMethod.GET, '', null);
    const envelope = OsmiumApi.envelope(reply.body);
    if (reply.code !== 200 || envelope?.ok !== true) throw new Error('Invalid update response');
    if (envelope.data === null || envelope.data === undefined) return null;
    const data = envelope.data as ClientUpdate;
    if (typeof data.version !== 'string' || !/^(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){2,3}$/.test(data.version) ||
        !Number.isSafeInteger(data.versionCode) || data.versionCode < 1 || data.versionCode > 2147483647) {
      throw new Error('Invalid update version');
    }
    return data;
  }

  static updateDownload(update: ClientUpdate): string {
    const link = update.downloads?.hap ?? update.downloads?.app;
    if (typeof link !== 'string' || link.length > 4096) return '';
    try {
      const parsed = url.URL.parseURL(link);
      return parsed.protocol === 'https:' && parsed.hostname.length > 0 && !parsed.username && !parsed.password
        ? parsed.toString() : '';
    } catch (e) {
      return '';
    }
  }

  private static baseHeaders(): Record<string, string> {
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-Client-Version': PROTOCOL_VERSION
    };
  }

  private static ltokenHeaders(session: AccountSession): Record<string, string> {
    const headers = OsmiumApi.baseHeaders();
    if (session.ltoken.length > 0) {
      headers['X-LToken'] = session.ltoken;
    }
    return headers;
  }

  private static stokenHeaders(session: AccountSession): Record<string, string> {
    const headers = OsmiumApi.baseHeaders();
    if (session.stoken.length > 0) {
      headers['X-SToken'] = session.stoken;
    }
    return headers;
  }

  private static async request(url: string, method: http.RequestMethod, body: string,
    headers: Record<string, string>, maxLimit?: number): Promise<HttpOutcome> {
    const outcome = new HttpOutcome();
    const request = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: method,
        header: headers,
        connectTimeout: 15000,
        readTimeout: 20000,
        expectDataType: http.HttpDataType.STRING
      };
      if (body.length > 0) {
        options.extraData = body;
      }
      if (maxLimit !== undefined) options.maxLimit = maxLimit;
      const response = await request.request(url, options);
      outcome.reachable = true;
      outcome.code = response.responseCode;
      if (typeof response.result === 'string') {
        outcome.body = response.result;
      } else if (response.result !== undefined && response.result !== null) {
        outcome.body = JSON.stringify(response.result);
      }
      if (response.responseCode < 200 || response.responseCode >= 300) {
        outcome.error = 'HTTP ' + response.responseCode.toString();
      }
    } catch (e) {
      const err = e as BusinessError;
      outcome.reachable = false;
      outcome.error = err.message === undefined ? '网络不可用' : err.message;
    } finally {
      request.destroy();
    }
    return outcome;
  }

  private static async send(path: string, method: http.RequestMethod, body: string,
    session: AccountSession | null): Promise<HttpOutcome> {
    const headers = session === null ? OsmiumApi.baseHeaders() : OsmiumApi.ltokenHeaders(session);
    return OsmiumApi.request(BASE_URL + path, method, body, headers);
  }

  private static envelope(body: string): ApiEnvelope | null {
    if (body.length === 0) {
      return null;
    }
    try {
      return JSON.parse(body) as ApiEnvelope;
    } catch (e) {
      return null;
    }
  }

  private static serverCode(envelope: ApiEnvelope): number {
    return envelope.code === undefined ? 0 : envelope.code;
  }

  private static describeError(code: number, httpCode: number, serverMessage: string): string {
    switch (code) {
      case 1003:
        return '请求内容过大';
      case 1004:
        return '邮箱格式不正确';
      case 1005:
        return '密码不正确';
      case 1006:
        return '验证码格式不正确';
      case 1007:
        return '用户名不合法';
      case 1009:
        return '设备 ID 无效，请在设置中重置本机设备 ID';
      case 2001:
      case 2010:
        return '登录状态已失效，请重新登录';
      case 2002:
        return '邮箱或密码不正确';
      case 2004:
        return '账号不存在';
      case 2005:
        return '账号已被锁定，请先解锁';
      case 2011:
        return '本机已被主机端拉黑';
      case 2012:
        return '账号资料不完整，请先在手机上完善';
      case 2013:
        return '请先绑定邮箱';
      case 3029:
      case 3011:
        return '验证已过期，请重新登录';
      case 4023:
        return '客户端版本过旧，请更新后再试';
    }
    if (httpCode === 426) {
      return '客户端版本过旧，请更新后再试';
    }
    if (httpCode === 423) {
      return '账号已被锁定，请先解锁';
    }
    if (httpCode === 429) {
      return '请求过于频繁，请稍后再试';
    }
    if (serverMessage.length > 0 && serverMessage !== 'error') {
      return serverMessage;
    }
    return '请求失败，请稍后重试';
  }

  private static errorMessage(envelope: ApiEnvelope, httpCode: number, fallback: string): string {
    let message = '';
    if (envelope.message !== undefined && envelope.message.length > 0) {
      message = envelope.message;
    } else if (envelope.error !== undefined && envelope.error.length > 0) {
      message = envelope.error;
    }
    const code = OsmiumApi.serverCode(envelope);
    if (code !== 0) {
      const described = OsmiumApi.describeError(code, httpCode, message);
      if (described.length > 0) {
        return described;
      }
    }
    if (httpCode >= 500) {
      return 'Osmium 服务器暂时不可用，请稍后再试';
    }
    return message.length > 0 ? message : fallback;
  }

  private static sessionFromLoginData(email: string, data: LoginData): AccountSession {
    const session = new AccountSession();
    session.email = data.email !== undefined && data.email.length > 0 ? data.email : email;
    session.username = data.username === undefined ? '' : data.username;
    session.userId = data.user_id === undefined ? '' : data.user_id;
    session.avatarData = data.avatar_data === undefined ? '' : data.avatar_data;
    session.stoken = data.stoken === undefined ? '' : data.stoken;
    session.ltoken = data.ltoken === undefined ? '' : data.ltoken;
    const now = Math.floor(Date.now() / 1000);
    session.stokenExpiresAt = now + (data.stoken_expires_in === undefined ? 3600 : data.stoken_expires_in);
    session.ltokenExpiresAt = now + (data.ltoken_expires_in === undefined ? 2592000 : data.ltoken_expires_in);
    return session;
  }

  static async login(email: string, password: string, deviceId: string, deviceName: string,
    osVersion: string, deviceSecret: string): Promise<LoginOutcome> {
    const outcome = new LoginOutcome();
    const payload: Record<string, string> = {
      'email': email,
      'password': password,
      'device_id': deviceId,
      'device_name': deviceName,
      'os_version': osVersion,
      'device_secret': deviceSecret
    };
    const res = await OsmiumApi.send('/api/auth/login', http.RequestMethod.POST, JSON.stringify(payload), null);
    if (!res.reachable) {
      outcome.message = res.error.length > 0 ? res.error : '无法连接 Osmium 服务器';
      return outcome;
    }
    const envelope = OsmiumApi.envelope(res.body);
    if (envelope === null) {
      outcome.message = '服务器返回了无法解析的数据';
      return outcome;
    }

    const code = OsmiumApi.serverCode(envelope);
    if (code === 100) {
      const challenge = ChallengeInfo.fromJson(envelope.data as ChallengeJson);
      if (!challenge.isValid()) {
        outcome.message = '安全验证信息不完整，请重试';
        return outcome;
      }
      outcome.challenge = challenge;
      outcome.message = '需要完成安全验证';
      return outcome;
    }
    if (code === 101) {
      outcome.message = '安全验证尚未完成，请重试';
      return outcome;
    }
    if (code === 102) {
      outcome.need2fa = true;
      outcome.twoFaToken = '';
      outcome.message = '该账号已开启两步验证，请使用 Osmium 手机完成登录';
      return outcome;
    }
    if (envelope.ok !== true) {
      outcome.message = OsmiumApi.errorMessage(envelope, res.code, '邮箱或密码不正确');
      return outcome;
    }

    const data = envelope.data as LoginData;
    if (data === undefined || data === null) {
      outcome.message = '服务器未返回登录数据，请稍后重试';
      return outcome;
    }
    const session = OsmiumApi.sessionFromLoginData(email, data);
    if (session.stoken.length === 0) {
      outcome.message = '服务器未返回登录令牌，请稍后重试';
      return outcome;
    }
    outcome.ok = true;
    outcome.session = session;
    outcome.message = '登录成功';
    return outcome;
  }

  /**
   * Poll the captcha challenge created by a login attempt.
   * Code 101 (or state: pending) means the user is still solving it.
   */
  static async pollChallenge(challenge: ChallengeInfo, email: string): Promise<ChallengeOutcome> {
    const outcome = new ChallengeOutcome();
    if (!challenge.isValid()) {
      outcome.message = '安全验证已失效，请重新登录';
      return outcome;
    }
    const url = BASE_URL + '/api/auth/challenge/status?challenge_id=' +
      encodeURIComponent(challenge.challengeId) + '&wait=1';
    const headers: Record<string, string> = {
      'Accept': 'application/json',
      'X-Client-Version': PROTOCOL_VERSION,
      'X-Challenge-Secret': challenge.challengeSecret
    };
    const res = await OsmiumApi.request(url, http.RequestMethod.GET, '', headers);
    if (!res.reachable) {
      outcome.networkError = true;
      outcome.message = res.error.length > 0 ? res.error : '网络连接中断';
      return outcome;
    }
    const envelope = OsmiumApi.envelope(res.body);
    if (envelope === null) {
      outcome.message = '验证服务返回异常数据';
      return outcome;
    }
    const code = OsmiumApi.serverCode(envelope);
    const rawData = envelope.data as ChallengeJson | undefined;
    const state = rawData === undefined || rawData.state === undefined ? '' : rawData.state;
    if (code === 101 || state === 'pending') {
      outcome.pending = true;
      outcome.message = '等待安全验证完成';
      return outcome;
    }
    if (envelope.ok !== true || code !== 0) {
      outcome.message = OsmiumApi.errorMessage(envelope, res.code, '安全验证失败，请重试');
      return outcome;
    }
    const data = envelope.data as LoginData;
    if (data === undefined || data === null) {
      outcome.message = '验证服务未返回登录数据';
      return outcome;
    }
    const session = OsmiumApi.sessionFromLoginData(email, data);
    if (session.stoken.length === 0) {
      outcome.message = '安全验证已通过，但未获取到登录令牌';
      return outcome;
    }
    outcome.ok = true;
    outcome.session = session;
    outcome.message = '登录成功';
    return outcome;
  }

  static async refreshLtoken(session: AccountSession, force: boolean): Promise<boolean> {
    OsmiumApi.lastRefreshError = '';
    if (session.isDemo || session.stoken.length === 0) {
      return false;
    }
    if (!force && session.isLtokenValid()) {
      return true;
    }
    if (Date.now() < OsmiumApi.refreshBlockedUntil) {
      OsmiumApi.lastRefreshError = '请求过于频繁，请稍后再试';
      return false;
    }
    const previousToken = session.ltoken;
    const res = await OsmiumApi.request(
      BASE_URL + '/api/auth/ltoken',
      http.RequestMethod.POST,
      '{}',
      OsmiumApi.stokenHeaders(session)
    );
    if (!res.reachable) {
      OsmiumApi.lastRefreshError = '网络连接中断';
      return false;
    }
    if (res.code === 429) {
      // The server usually asks for ~7 minutes; a 2 minute local backoff is
      // enough to stop the refresh storm without freezing the whole session.
      OsmiumApi.refreshBlockedUntil = Date.now() + 120000;
      OsmiumApi.lastRefreshError = '请求过于频繁，请稍后再试';
      return false;
    }
    const envelope = OsmiumApi.envelope(res.body);
    if (envelope === null || envelope.ok !== true || OsmiumApi.serverCode(envelope) !== 0) {
      return false;
    }
    // A late refresh must not restore a revoked or replaced login.
    if (Store.loadSession()?.ltoken !== previousToken) return false;
    const data = envelope.data as LtokenData;
    const now = Math.floor(Date.now() / 1000);
    if (data.ltoken !== undefined && data.ltoken.length > 0) {
      session.ltoken = data.ltoken;
    }
    if (data.stoken !== undefined && data.stoken.length > 0) {
      session.stoken = data.stoken;
    }
    if (data.ltoken_expires_in !== undefined) {
      session.ltokenExpiresAt = now + data.ltoken_expires_in;
    } else {
      // Some server builds omit expires_in; assume one day so the local check
      // does not immediately force another refresh on the next screen.
      session.ltokenExpiresAt = now + 86400;
    }
    if (data.stoken_expires_in !== undefined) {
      session.stokenExpiresAt = now + data.stoken_expires_in;
    } else if (session.stokenExpiresAt <= now) {
      session.stokenExpiresAt = now + 86400;
    }
    if (session.ltoken.length > 0) {
      Store.saveSession(session);
      return true;
    }
    return false;
  }

  private static async authedSend(path: string, method: http.RequestMethod, body: string,
    session: AccountSession): Promise<HttpOutcome> {
    let res = await OsmiumApi.send(path, method, body, session);
    const expired = res.reachable && (res.code === 401 || res.code === 403);
    if (expired) {
      const rotated = await OsmiumApi.refreshLtoken(session, true);
      if (rotated) {
        res = await OsmiumApi.send(path, method, body, session);
      }
    }
    // A 2xx proves the server still accepts this ltoken. Heal a stale local
    // expiry so the connect flow does not try to refresh on every launch.
    if (res.reachable && res.code >= 200 && res.code < 300 && !session.isLtokenValid() &&
      Store.loadSession()?.ltoken === session.ltoken) {
      session.ltokenExpiresAt = Math.floor(Date.now() / 1000) + 86400;
      Store.saveSession(session);
    }
    return res;
  }

  static async fetchDevices(session: AccountSession): Promise<DeviceListOutcome> {
    const outcome = new DeviceListOutcome();
    if (session.isDemo) {
      outcome.ok = true;
      outcome.devices = Device.demoList();
      outcome.message = '演示设备';
      return outcome;
    }
    // Do not pre-emptively refresh based on the locally stored expiry: the
    // refresh endpoint is rate limited, and the server is the authority on
    // whether an ltoken is still good. A real 401 triggers a refresh below.
    if (session.ltoken.length === 0) {
      outcome.message = '登录状态已过期，请重新登录';
      return outcome;
    }
    const res = await OsmiumApi.authedSend('/api/account/devices', http.RequestMethod.GET, '', session);
    outcome.rateLimited = res.code === 429;
    if (!res.reachable) {
      outcome.message = res.error.length > 0 ? res.error : '无法获取设备列表';
      return outcome;
    }
    const envelope = OsmiumApi.envelope(res.body);
    if (envelope === null) {
      outcome.message = '设备数据格式异常';
      return outcome;
    }
    if (envelope.ok !== true) {
      outcome.message = OsmiumApi.errorMessage(envelope, res.code, '无法获取设备列表');
      return outcome;
    }
    let raw: Object | undefined = undefined;
    if (envelope.data !== undefined) {
      const data = envelope.data as DevicesData;
      if (data.devices !== undefined) {
        raw = data.devices;
      }
    }
    if (raw === undefined && envelope.devices !== undefined) {
      raw = envelope.devices;
    }
    const list: Device[] = [];
    if (raw !== undefined && Array.isArray(raw)) {
      const items = raw as Object[];
      for (let i = 0; i < items.length; i++) {
        list.push(Device.fromJson(items[i] as DeviceJson));
      }
    }
    outcome.ok = true;
    outcome.devices = list;
    return outcome;
  }

  static async fetchQuickApps(session: AccountSession): Promise<QuickAppOutcome> {
    const outcome = new QuickAppOutcome();
    if (session.isDemo) {
      outcome.ok = true;
      outcome.apps = QuickApp.demoList();
      return outcome;
    }
    if (session.ltoken.length === 0) {
      outcome.message = '登录状态已过期，请重新登录';
      return outcome;
    }
    const res = await OsmiumApi.authedSend('/api/account/quick-launch/apps', http.RequestMethod.GET, '', session);
    outcome.rateLimited = res.code === 429;
    if (!res.reachable) {
      outcome.message = res.error.length > 0 ? res.error : '无法获取快捷启动列表';
      return outcome;
    }
    const envelope = OsmiumApi.envelope(res.body);
    if (envelope === null) {
      outcome.message = '快捷启动数据格式异常';
      return outcome;
    }
    if (envelope.ok !== true) {
      outcome.message = OsmiumApi.errorMessage(envelope, res.code, '无法获取快捷启动列表');
      return outcome;
    }
    let raw: Object | undefined = undefined;
    if (envelope.data !== undefined) {
      const data = envelope.data as AppsData;
      if (data.apps !== undefined) {
        raw = data.apps;
      }
    }
    if (raw === undefined && envelope.apps !== undefined) {
      raw = envelope.apps;
    }
    const apps: QuickApp[] = [];
    if (raw !== undefined && Array.isArray(raw)) {
      const items = raw as Object[];
      for (let i = 0; i < items.length; i++) {
        const item = items[i] as QuickAppJson;
        const app = new QuickApp();
        app.id = item.id?.toString() ?? '';
        app.userId = session.userId;
        app.exePath = (item.exe_path ?? item.exePath ?? '').trim();
        app.allowed = (item.allow_quick_launch ?? item.allowQuickLaunch) !== false &&
          (item.allow_remote ?? item.allowRemote) !== false;
        app.name = item.name === undefined || item.name === null ? '未命名应用' : item.name.toString();
        const deviceId = item.device_id !== undefined ? item.device_id : item.deviceId;
        app.deviceId = deviceId === undefined || deviceId === null ? '' : deviceId.toString();
        const deviceName = item.device_name !== undefined ? item.device_name : item.deviceName;
        app.deviceName = deviceName === undefined || deviceName === null ? '' : deviceName.toString();
        const online = item.device_online !== undefined ? item.device_online : item.deviceOnline;
        app.online = online === true;
        app.category = '快捷启动';
        app.icon = 'bolt';
        app.glyph = app.name.length > 0 ? app.name.substring(0, 1).toUpperCase() : 'A';
        app.colorA = '#0A59F7';
        app.colorB = '#0A59F7';
        apps.push(app);
      }
    }
    outcome.ok = true;
    outcome.apps = apps;
    return outcome;
  }

  static async renameDevice(session: AccountSession, deviceId: string, name: string): Promise<ActionResult> {
    if (session.isDemo) {
      return ActionResult.success();
    }
    const payload: Record<string, string> = {
      'device_id': deviceId,
      'custom_name': name
    };
    return OsmiumApi.action('/api/account/devices/rename', payload, session, '重命名失败');
  }

  static async updateDeviceAnnotations(session: AccountSession, deviceId: string, note: string,
    tagColor: string): Promise<ActionResult> {
    if (session.isDemo) return ActionResult.failure('保存失败，请稍后重试');
    const payload: Record<string, string | null> = {
      'device_id': deviceId,
      'note': note,
      'tag_color': tagColor.length > 0 ? tagColor : null
    };
    return OsmiumApi.action('/api/account/devices/annotations', payload, session, '保存失败，请稍后重试');
  }

  static async removeDevice(session: AccountSession, deviceId: string): Promise<ActionResult> {
    if (session.isDemo) {
      return ActionResult.success();
    }
    const payload: Record<string, string> = {
      'device_id': deviceId
    };
    return OsmiumApi.action('/api/account/devices/remove', payload, session, '移除设备失败');
  }

  static async requestDeviceUpdate(session: AccountSession, deviceId: string): Promise<string> {
    if (session.isDemo) return 'unavailable';
    const payload: Record<string, string> = { 'device_id': deviceId };
    const reply = await OsmiumApi.authedSend('/api/account/devices/update', http.RequestMethod.POST,
      JSON.stringify(payload), session);
    if (!reply.reachable) return 'unconfirmed';
    const envelope = OsmiumApi.envelope(reply.body);
    if (envelope === null || envelope.ok !== true || envelope.data === undefined) return 'failed';
    return (envelope.data as DeviceUpdateData).status ?? 'failed';
  }

  static async powerDevice(session: AccountSession, deviceId: string, action: string): Promise<ActionResult> {
    if (session.isDemo) {
      return ActionResult.success();
    }
    const payload: Record<string, string> = {
      'device_id': deviceId,
      'action': action
    };
    return OsmiumApi.action('/api/account/devices/power', payload, session, '电源操作失败');
  }

  private static async action(path: string, payload: Record<string, string | null>,
    session: AccountSession, fallback: string): Promise<ActionResult> {
    const res = await OsmiumApi.authedSend(path, http.RequestMethod.POST, JSON.stringify(payload), session);
    if (!res.reachable) {
      return ActionResult.failure(res.error.length > 0 ? res.error : '网络不可用');
    }
    const envelope = OsmiumApi.envelope(res.body);
    if (envelope === null) {
      return ActionResult.failure('服务器返回异常');
    }
    if (envelope.ok !== true || OsmiumApi.serverCode(envelope) !== 0) {
      return ActionResult.failure(OsmiumApi.errorMessage(envelope, res.code, fallback));
    }
    return ActionResult.success();
  }
}
