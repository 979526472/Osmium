import { connection } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AccountSession, QuickApp, SessionParams } from '../models/Models';
import { Store } from './Store';
import { DeviceIdentity } from './DeviceIdentity';
import { OsmiumApi } from './OsmiumApi';
import { Bytes } from './proto/Bytes';
import { Crypto, EcdhKeyPair } from './proto/Crypto';
import {
  BridgeReadyInfo,
  ConnectChallengeInfo,
  ConnectRejectInfo,
  RegisteredInfo,
  SignalClient
} from './proto/SignalClient';
import { Candidate, HostFpsLimit, VideoChunkInfo, Wire, WireCodec, WireFrame } from './proto/Wire';
import { UdpTransport } from './proto/UdpTransport';

/** Live numbers surfaced to the session HUD. */
export class SessionSnapshot {
  phase: string = 'idle';
  detail: string = '';
  route: string = '';
  encrypted: boolean = true;
  latencyMs: number = 0;
  fps: number = 0;
  bitrateKbps: number = 0;
  width: number = 0;
  height: number = 0;
  codecId: number = 0;
  framesDecoded: number = 0;
  droppedFrames: number = 0;
  keyFrames: number = 0;
  rttSamples: number = 0;
}

class ConnectConfig {
  deviceId: string = '';
  deviceName: string = '';
  accessCode: string = '';
  sameAccount: boolean = true;
  viewOnly: boolean = false;
  width: number = 1920;
  height: number = 1080;
  fps: number = 60;
  bitrateKbps: number = 0;
  codecPreference: number = 0;
}

const CONNECT_TIMEOUT_MS = 20000;
const REGISTER_TIMEOUT_MS = 10000;
const BRIDGE_TIMEOUT_MS = 18000;
const PUNCH_TIMEOUT_MS = 9000;
const AUTH_TIMEOUT_MS = 6000;
/* A host that is still tearing down its previous session answers same-account
   requests with a challenge that omits the bypass secret. Keep asking for a
   short window instead of surfacing a misleading "invalid access code". */
const CHALLENGE_BUSY_WINDOW_MS = 30000;
const CHALLENGE_RETRY_DELAY_MS = 1500;

function nowUs(): number {
  return Date.now() * 1000;
}

function withTimeout<T>(promise: Promise<T>, timeoutMs: number, fallback: T): Promise<T> {
  return new Promise<T>((resolve) => {
    let settled = false;
    setTimeout(() => {
      if (!settled) {
        settled = true;
        resolve(fallback);
      }
    }, timeoutMs);
    promise.then((value: T) => {
      if (!settled) {
        settled = true;
        resolve(value);
      }
    }).catch((err: Error) => {
      if (!settled) {
        settled = true;
        resolve(fallback);
      }
    });
  });
}

function delay(ms: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(resolve, ms);
  });
}

/**
 * End-to-end Osmium session: signaling handshake, ECDH, UDP punching and the
 * encrypted video stream. Video payloads are reassembled here and handed to
 * the ArkTS side, which feeds the native low latency decoder.
 */
export class SessionController {
  private static activeSession: SessionController | null = null;

  /** Human-readable text for the signaling server's reject codes. */
  private static rejectText(info: ConnectRejectInfo): string {
    if (info.message.length > 0) {
      return info.message;
    }
    switch (info.code) {
      case '4005':
        return '连接过于频繁，请稍后再试';
      case '4006':
        return '主机已离线';
      case '4007':
        return '该主机已关闭远程控制';
      case '4008':
        return '不能连接到本机';
      case '4009':
        return '该主机会话已在进行中';
      case '4023':
        return '主机版本过低，请升级 Osmium 主机端';
    }
    return '连接被拒绝（' + info.code + '）';
  }

  /** Reject codes a same-account retry may clear once the host finishes teardown. */
  private static retryableReject(info: ConnectRejectInfo): boolean {
    return info.code === '4005' || info.code === '4009';
  }

  onPhase: ((phase: string, detail: string) => void) | null = null;
  onSnapshot: ((snapshot: SessionSnapshot) => void) | null = null;
  onVideoConfig: ((codecId: number, width: number, height: number) => void) | null = null;
  onVideoFrame: ((data: Uint8Array, isKeyFrame: boolean, captureTimeUs: number) => void) | null = null;
  onWindowsFpsLimit: ((requested: number, max: number) => void) | null = null;
  onError: ((message: string) => void) | null = null;
  onEnded: ((reason: string) => void) | null = null;

  private config: ConnectConfig = new ConnectConfig();
  private signal: SignalClient | null = null;
  private transport: UdpTransport | null = null;
  private audioEnabled: boolean = Store.getBool('audio', true);
  private session: AccountSession | null = null;
  private keyPair: EcdhKeyPair | null = null;
  private token: Uint8Array = new Uint8Array(16);
  private sessionId: string = '';
  private aesKey: Uint8Array = new Uint8Array(0);
  private authTag: Uint8Array = new Uint8Array(0);
  private authError: string = '';
  private closing: boolean = false;
  private requestSubmitted: boolean = false;
  private challengeBusy: boolean = false;
  private rejectInfo: ConnectRejectInfo | null = null;

  private challengeResolver: ((info: ConnectChallengeInfo | null) => void) | null = null;
  private bridgeResolver: ((info: BridgeReadyInfo | null) => void) | null = null;
  private establishedResolver: ((ok: boolean) => void) | null = null;
  private authResolver: ((ok: boolean) => void) | null = null;
  private registeredResolver: ((ok: boolean) => void) | null = null;

  private bridgeResendTimer: number = -1;
  private authRetryTimer: number = -1;
  private pingTimer: number = -1;
  private statsTimer: number = -1;
  private idrTimer: number = -1;
  private idrRepeatTimer: number = -1;
  private lastPongTimestampUs: number = 0;
  private feedbackRttMs: number = 0;
  private lastAudioPingUs: number = 0;

  private snapshot: SessionSnapshot = new SessionSnapshot();
  private negotiated: boolean = false;
  private firstFrameSeen: boolean = false;
  private windowsFpsLimit: HostFpsLimit | null = null;
  private frameCountWindow: number = 0;
  private byteCountWindow: number = 0;
  private lastStatsAt: number = 0;
  private lastPeerPacketAt: number = 0;
  private pingSamples: number = 0;
  private rttSumMs: number = 0;

  private chunkFrameId: number = -1;
  private chunkTotal: number = 0;
  private chunkGot: number = 0;
  private chunkCodec: number = 0;
  private chunkWidth: number = 0;
  private chunkHeight: number = 0;
  private chunkCaptureUs: number = 0;
  private chunks: Array<Uint8Array | null> = [];

  /** Key frames are assembled separately so NACK repair can outlive a frame gap. */
  private keyFrameId: number = -1;
  private keyTotal: number = 0;
  private keyGot: number = 0;
  private keyCodec: number = 0;
  private keyWidth: number = 0;
  private keyHeight: number = 0;
  private keyCaptureUs: number = 0;
  private keyChunks: Array<Uint8Array | null> = [];
  private keyLastChunkAt: number = 0;
  private keyNackAttempts: number = 0;
  private keyLastNackAt: number = 0;
  private keyNackTimer: number = -1;
  private keyDelivered: number = 0;
  private lastCompletedKeyId: number = -1;
  private newestFrameId: number = -1;

  isRunning(): boolean {
    return this.signal !== null;
  }

  currentSnapshot(): SessionSnapshot {
    return this.snapshot;
  }

  private phase(phase: string, detail: string): void {
    this.snapshot.phase = phase;
    this.snapshot.detail = detail;
    const cb = this.onPhase;
    if (cb !== null) {
      cb(phase, detail);
    }
    const snap = this.onSnapshot;
    if (snap !== null) {
      snap(this.snapshot);
    }
  }

  private fail(message: string): void {
    if (this.closing) return;
    this.closing = true;
    if (SessionController.activeSession === this) SessionController.activeSession = null;
    this.shutdown(true, true);
    this.snapshot.phase = 'failed';
    this.snapshot.detail = message;
    const cb = this.onPhase;
    if (cb !== null) {
      cb('failed', message);
    }
    const errCb = this.onError;
    if (errCb !== null) {
      errCb(message);
    }
    this.emitSnapshot();
  }

  private end(reason: string, notifyServer: boolean): void {
    if (this.closing) return;
    this.closing = true;
    if (SessionController.activeSession === this) SessionController.activeSession = null;
    this.shutdown(notifyServer, true);
    const ended = this.onEnded;
    if (ended !== null) ended(reason);
  }

  private emitSnapshot(): void {
    const cb = this.onSnapshot;
    if (cb !== null) {
      cb(this.snapshot);
    }
  }

  private static localIpv4(): string {
    try {
      const handle = connection.getDefaultNetSync();
      const props = connection.getConnectionPropertiesSync(handle);
      const links = props.linkAddresses;
      for (let i = 0; i < links.length; i++) {
        const addr = links[i].address;
        const text = addr.address;
        if (text.indexOf(':') < 0 && text.indexOf('127.') !== 0 && text !== '0.0.0.0') {
          return text;
        }
      }
    } catch (e) {
    }
    return '0.0.0.0';
  }

  private static recommendedBitrateKbps(width: number, height: number, fps: number): number {
    const effW = width > 0 ? width : 1920;
    const effH = height > 0 ? height : 1080;
    const pixels = effW * effH;
    const highResWeight = Math.min(1, Math.max(0, (pixels - 1920 * 1080) / (2560 * 1440 - 1920 * 1080)));
    const linearFpsLimit = 60 + 120 * highResWeight;
    const fpsFactor = fps <= linearFpsLimit ? fps / 30 :
      linearFpsLimit / 30 * Math.pow(fps / linearFpsLimit, 0.75);
    const limits: number[] = [640 * 360, 854 * 480, 1280 * 720, 1920 * 1080,
      2560 * 1440, 3840 * 2160, 5120 * 2880, 7680 * 4320];
    const factors: number[] = [1, 2, 5, 10, 20, 40, 65, 120];
    let resFactor = factors[factors.length - 1];
    for (let i = 0; i < limits.length; i++) {
      if (pixels <= limits[i]) {
        if (i === 0 || pixels === limits[i]) {
          resFactor = factors[i];
        } else {
          const t = (pixels - limits[i - 1]) / (limits[i] - limits[i - 1]);
          resFactor = factors[i - 1] + t * (factors[i] - factors[i - 1]);
        }
        break;
      }
    }
    let kbps = Math.round(resFactor * fpsFactor) * 1000;
    if (kbps < 1000) {
      kbps = 1000;
    }
    if (kbps > 500000) {
      kbps = 500000;
    }
    return kbps;
  }

  async start(params: SessionParams, width: number, height: number, fps: number, codecPreference: number,
    bitrateKbps: number = 0, viewOnly: boolean = false): Promise<void> {
    /* A host accepts only one session; drop any previous controller first so a
       stale instance cannot keep the host busy. */
    const previous = SessionController.activeSession;
    if (previous !== null && previous !== this) {
      previous.stop();
    }
    SessionController.activeSession = this;
    this.config.deviceId = DeviceIdentity.normalize(params.deviceId);
    this.config.deviceName = params.deviceName;
    this.config.accessCode = params.accessCode;
    this.config.sameAccount = params.sameAccount;
    this.config.viewOnly = viewOnly;
    this.config.width = width > 0 ? width : 1920;
    this.config.height = height > 0 ? height : 1080;
    this.config.fps = fps > 0 ? fps : 60;
    this.config.codecPreference = codecPreference;
    this.config.bitrateKbps = bitrateKbps > 0 ? bitrateKbps : 0;
    this.closing = false;
    this.requestSubmitted = false;
    this.challengeBusy = false;
    this.rejectInfo = null;
    this.snapshot = new SessionSnapshot();

    if (this.config.deviceId.length === 0) {
      this.fail('设备 ID 无效');
      return;
    }

    // Scanned codes and manually entered IDs can bypass the device card.
    const known = DeviceIdentity.findOnlineDevice(Store.loadDevices(), this.config.deviceId);
    if (known?.allowRemote === false) {
      this.fail('远程控制已关闭');
      return;
    }
    this.config.viewOnly = viewOnly || known?.allowInput === false;

    // Never bypass a saved relay-only preference with a direct connection.
    if (Store.getBool('relayOnly', false)) {
      this.fail('此版本仅支持直连，请在设置中关闭“仅使用中继”后重试');
      return;
    }
    this.phase('requesting', '正在确认账号状态');
    let session = Store.loadSession();
    if (session === null || session.isDemo || session.ltoken.length === 0) {
      this.fail('需要登录 Osmium 账号后才能连接真实设备');
      return;
    }
    if (!session.isLtokenValid()) {
      this.phase('requesting', '正在刷新登录状态');
      const refreshed = await OsmiumApi.refreshLtoken(session, true);
      if (this.closing) return;
      const current = Store.loadSession();
      if (current === null || current.ltoken.length === 0 ||
        (params.quickApp !== null && !this.sameLaunchLogin(session, current))) {
        this.fail('登录状态已失效，请重新登录');
        return;
      }
      session = current;
      if (!refreshed && !session.isLtokenValid()) {
        const reason = OsmiumApi.lastRefreshFailure();
        this.fail(reason.length > 0 ? reason : '登录状态刷新失败，请稍后重试');
        return;
      }
    }
    this.session = session;

    this.token = Crypto.randomBytes(16);
    this.sessionId = Bytes.hex(this.token, true);
    const keyPair = Crypto.generateEcdhKeyPair();
    this.keyPair = keyPair;

    this.phase('requesting', '正在联络目标主机');
    const registeredPromise = new Promise<boolean>((resolve) => {
      this.registeredResolver = resolve;
    });

    const signal = new SignalClient(DeviceIdentity.getDeviceId(), DeviceIdentity.getDeviceSecret(),
      DeviceIdentity.getDeviceName(), session.ltoken);
    this.signal = signal;
    signal.onRegistered = (info: RegisteredInfo) => {
      this.handleRegistered(info);
    };
    signal.onChallenge = (info: ConnectChallengeInfo) => {
      const resolve = this.challengeResolver;
      this.challengeResolver = null;
      if (resolve !== null) {
        resolve(info);
      }
    };
    signal.onBridgeReady = (info: BridgeReadyInfo) => {
      const resolve = this.bridgeResolver;
      this.bridgeResolver = null;
      if (resolve !== null) {
        resolve(info);
      }
    };
    signal.onCandidate = (sessionId: string, candidate: Candidate) => {
      if (this.signal === signal && this.sessionId === sessionId && !this.closing) {
        this.transport?.addRemoteCandidate(candidate);
      }
    };
    signal.onConnectReject = (info: ConnectRejectInfo) => {
      const resolve = this.challengeResolver;
      if (resolve !== null) {
        /* A reject that arrives while we are waiting for a challenge is part
           of the connect handshake; let the retry loop decide what to do. */
        this.challengeResolver = null;
        this.rejectInfo = info;
        resolve(null);
        return;
      }
      this.fail(SessionController.rejectText(info));
    };
    signal.onSessionEnd = (sessionId: string, reason: string, peerOffline: boolean) => {
      if (sessionId !== this.sessionId || (peerOffline && this.negotiated)) return;
      this.end(reason.length > 0 ? reason : 'SESSION_ENDED', false);
    };
    signal.onFatal = (message: string) => {
      this.fail(message);
    };
    signal.onStateChange = (connected: boolean, text: string) => {
      if (!connected && this.snapshot.phase === 'streaming') {
        this.phase('reconnecting', text);
      } else if (connected && this.negotiated && this.snapshot.phase === 'reconnecting') {
        this.phase('streaming', text);
      }
    };
    signal.start();

    const registered = await withTimeout(registeredPromise, REGISTER_TIMEOUT_MS, false);
    if (this.closing) {
      this.stop();
      return;
    }
    if (!registered) {
      this.fail('无法连接 Osmium 信令服务器');
      return;
    }

    const app = params.quickApp;
    if (app !== null) {
      if (!params.sameAccount || !known || !QuickApp.canLaunch(app, known, session.userId) ||
        DeviceIdentity.normalize(app.deviceId) !== this.config.deviceId || !this.syncLaunchLogin(signal)) {
        this.fail('无法启动所选应用');
        return;
      }
      this.phase('requesting', '正在等待应用就绪');
      const ready = await signal.launchApp(Bytes.hex(Crypto.randomBytes(16), true), this.config.deviceId, app);
      if (this.closing) return;
      if (!ready || !this.syncLaunchLogin(signal)) {
        this.fail('无法启动所选应用');
        return;
      }
      // Retrying the desktop handshake must not start a second instance.
      params.quickApp = null;
      this.phase('requesting', '正在联络目标主机');
    }

    const publicKey = Bytes.base64(keyPair.pubSpki);
    const transport = new UdpTransport();
    this.transport = transport;
    transport.prepare(signal.stunHost, signal.stunPort);
    const challenge = await this.requestChallengeWithRetry(signal, publicKey);
    if (this.closing) {
      this.stop();
      return;
    }
    if (challenge === null) {
      this.fail(this.challengeBusy
        ? '主机正忙，可能仍在结束上一次会话，请稍后重试'
        : '目标主机未响应连接请求');
      return;
    }
    await this.continueWithChallenge(challenge);
  }

  /**
   * Sends connect requests until the host returns a usable challenge.
   *
   * When a host has just ended a session it briefly answers same-account
   * requests with a challenge that has no `sameAccountAuthSecret`. Treating
   * that as an invalid access code (the old behaviour) is both wrong and
   * confusing, so keep asking for a short while until the host settles.
   */
  private async requestChallengeWithRetry(signal: SignalClient,
    publicKey: string): Promise<ConnectChallengeInfo | null> {
    const deadline = Date.now() + CHALLENGE_BUSY_WINDOW_MS;
    let attempt = 0;
    while (!this.closing) {
      if (attempt > 0) {
        this.phase('requesting', '目标主机正在结束上一次会话，稍候自动重试');
        await delay(CHALLENGE_RETRY_DELAY_MS);
        if (this.closing) {
          return null;
        }
        if (Date.now() > deadline) {
          this.challengeBusy = true;
          return null;
        }
        /* A fresh session token per attempt keeps the host from treating the
           retry as a duplicate of the previous request. */
        this.token = Crypto.randomBytes(16);
        this.sessionId = Bytes.hex(this.token, true);
      }
      attempt++;
      const challengePromise = new Promise<ConnectChallengeInfo | null>((resolve) => {
        this.challengeResolver = resolve;
      });
      this.requestSubmitted = signal.sendConnectRequest(this.sessionId, this.config.deviceId,
        publicKey, true, this.config.sameAccount, this.config.viewOnly);
      if (!this.requestSubmitted) {
        this.challengeResolver = null;
        return null;
      }
      const challenge = await withTimeout(challengePromise, CONNECT_TIMEOUT_MS, null);
      this.challengeResolver = null;
      if (this.closing) {
        return null;
      }
      const reject = this.rejectInfo;
      this.rejectInfo = null;
      if (reject !== null) {
        if (this.config.sameAccount && SessionController.retryableReject(reject)) {
          if (Date.now() >= deadline) {
            this.challengeBusy = true;
            return null;
          }
          continue;
        }
        this.fail(SessionController.rejectText(reject));
        return null;
      }
      if (challenge === null) {
        return null;
      }
      if (!this.config.sameAccount || challenge.sameAccountAuthSecret.length > 0 ||
        this.config.accessCode.trim().length > 0) {
        /* A manually entered access code is used as-is, so a challenge
           without the account secret is fine in that case. */
        return challenge;
      }
      if (Date.now() >= deadline) {
        this.challengeBusy = true;
        return null;
      }
    }
    return null;
  }

  private sameLaunchLogin(started: AccountSession, current: AccountSession): boolean {
    return !current.isDemo && current.userId === started.userId &&
      (current.ltoken === started.ltoken || (started.stoken.length > 0 && current.stoken === started.stoken));
  }

  private syncLaunchLogin(signal: SignalClient): boolean {
    const current = Store.loadSession();
    const started = this.session;
    if (!current || !started || !current.ltoken || !this.sameLaunchLogin(started, current)) return false;
    // A refresh rotates the short-lived token. A new sign-in replaces the long-lived one too.
    if (current.ltoken !== started.ltoken) {
      this.session = current;
      signal.setLtoken(current.ltoken);
    }
    return true;
  }

  private handleRegistered(info: RegisteredInfo): void {
    const resolve = this.registeredResolver;
    this.registeredResolver = null;
    if (!info.accountAuthenticated) {
      this.fail('官方账号鉴权失败，请重新登录');
      if (resolve !== null) {
        resolve(false);
      }
      return;
    }
    if (resolve !== null) {
      resolve(true);
    }
  }

  private async continueWithChallenge(challenge: ConnectChallengeInfo): Promise<void> {
    // A challenge can tighten the requested mode, never grant input for this session.
    this.config.viewOnly = this.config.viewOnly || challenge.viewOnly;
    if (challenge.relayOnly) {
      this.fail('此版本仅支持直连，无法使用中继');
      return;
    }
    if (!challenge.enableEncryption) {
      this.fail('主机未启用加密传输，暂不支持');
      return;
    }
    if (challenge.sessionId.length > 0) {
      this.sessionId = challenge.sessionId;
    }
    const keyPair = this.keyPair;
    if (keyPair === null) {
      this.fail('密钥状态异常');
      return;
    }

    this.phase('authenticating', '正在验证安全密钥');
    let hostPublicKey: Uint8Array;
    let challengeNonce: Uint8Array;
    try {
      hostPublicKey = Bytes.normalizeP256PublicKey(Bytes.fromBase64(challenge.hostPublicKey));
    } catch (e) {
      this.fail('主机公钥格式错误：' + (e as Error).message + ' len=' + challenge.hostPublicKey.length);
      return;
    }
    try {
      challengeNonce = Bytes.fromBase64(challenge.hostChallengeNonce);
    } catch (e) {
      this.fail('主机随机数格式错误：' + (e as Error).message + ' len=' + challenge.hostChallengeNonce.length);
      return;
    }
    hilog.info(0x0000, 'OsmiumSession', 'hostKey=%{public}d nonce=%{public}d head=%{public}s',
      hostPublicKey.length, challengeNonce.length,
      Bytes.hex(Bytes.slice(hostPublicKey, 0, 8), false));
    if (hostPublicKey.length === 0) {
      this.fail('主机公钥为空');
      return;
    }

    let code = this.config.accessCode;
    if (this.config.sameAccount && challenge.sameAccountAuthSecret.length > 0) {
      code = challenge.sameAccountAuthSecret;
    }
    const normalized = code.trim().toUpperCase();
    if (normalized.length === 0) {
      this.fail(this.config.sameAccount
        ? '主机正忙，可能仍在结束上一次会话，请稍后重试'
        : '访问码无效');
      return;
    }

    try {
      const shared = Crypto.ecdh(keyPair.priKey, hostPublicKey);
      hilog.info(0x0000, 'OsmiumSession', 'ecdh ok len=%{public}d', shared.length);
      this.aesKey = Crypto.deriveSessionKey(shared, this.token);
      const codeHash = Crypto.sha256(Bytes.utf8(normalized));
      this.authTag = Crypto.hmacSha256(codeHash, Bytes.concat([
        this.token, challengeNonce, keyPair.pubSpki, hostPublicKey
      ]));
    } catch (e) {
      hilog.error(0x0000, 'OsmiumSession', 'key agreement failed: %{public}s', (e as Error).message);
      this.fail('密钥协商失败：' + (e as Error).message);
      return;
    }

    this.phase('negotiating', '正在探测网络直连');
    const transport = this.transport;
    if (transport === null || this.closing) return;
    transport.onError = (message: string) => {
      this.fail(message);
    };
    transport.onEstablished = (endpoint: string) => {
      this.snapshot.route = 'P2P ' + endpoint;
      const resolve = this.establishedResolver;
      this.establishedResolver = null;
      if (resolve !== null) {
        resolve(true);
      }
    };
    transport.onFrame = (frame: WireFrame) => {
      this.handleAppFrame(frame);
    };

    const bound = await transport.bind();
    if (this.closing || this.transport !== transport) return;
    if (!bound) {
      this.fail('无法绑定本地 UDP 端口');
      return;
    }
    transport.setKeys(this.aesKey, this.token, Crypto.randomBytes(4));

    const localIp = SessionController.localIpv4();
    const candidateObjects = transport.localCandidates(localIp, (items: Object[]) => {
      if (this.transport === transport && !this.closing && !transport.isEstablished()) {
        this.signal?.sendBridgeCandidates(this.sessionId, items, []);
      }
    });

    let signalingTag = this.authTag;
    if (challenge.boundAuth) {
      signalingTag = Crypto.hmacSha256(this.aesKey, Bytes.concat([
        Bytes.ascii('OSM1-CONNECT-AUTH-V2'), this.authTag
      ]));
    }
    const signal = this.signal;
    if (signal === null) {
      this.fail('信令连接已断开，请重试');
      return;
    }
    if (!signal.sendConnectAuth(this.sessionId, this.config.deviceId,
      Bytes.base64(signalingTag), candidateObjects, [])) {
      this.fail('信令连接已断开，请重试');
      return;
    }

    const bridgePromise = new Promise<BridgeReadyInfo | null>((resolve) => {
      this.bridgeResolver = resolve;
    });
    this.bridgeResendTimer = setInterval(() => {
      const active = this.signal;
      if (active !== null) {
        active.sendBridgeCandidates(this.sessionId, candidateObjects, []);
      }
    }, 4000);

    const bridge = await withTimeout(bridgePromise, BRIDGE_TIMEOUT_MS, null);
    if (this.bridgeResendTimer !== -1) {
      clearInterval(this.bridgeResendTimer);
      this.bridgeResendTimer = -1;
    }
    if (this.closing) {
      this.stop();
      return;
    }
    if (bridge === null) {
      this.fail('主机未建立传输桥接');
      return;
    }

    this.snapshot.encrypted = true;
    const peerCandidates = WireCodec.parseCandidates(bridge.candidates);
    if (peerCandidates.length === 0) {
      this.fail('未获得可用直连候选地址');
      return;
    }
    transport.setRemoteCandidates(peerCandidates);

    this.phase('connecting', '正在建立网络直连');
    const establishedPromise = new Promise<boolean>((resolve) => {
      this.establishedResolver = resolve;
    });
    transport.punch();
    const established = await withTimeout(establishedPromise, PUNCH_TIMEOUT_MS, false);
    if (this.closing) {
      this.stop();
      return;
    }
    if (!established) {
      this.fail('P2P 直连失败（未打通主机 UDP 端口）');
      return;
    }

    await this.authenticateTransport();
  }

  private async authenticateTransport(): Promise<void> {
    const transport = this.transport;
    if (transport === null) {
      this.fail('传输已释放');
      return;
    }
    const autoBitrate = SessionController.recommendedBitrateKbps(this.config.width,
      this.config.height, this.config.fps);
    const bitrate = this.config.bitrateKbps > 0 ? this.config.bitrateKbps : autoBitrate;
    this.phase('authenticating', '正在协商视频参数');
    const authPayload = WireCodec.buildAuthRequest(this.authTag, this.config.width,
      this.config.height, this.config.fps, bitrate, this.config.codecPreference, false, 0);

    const authPromise = new Promise<boolean>((resolve) => {
      this.authResolver = resolve;
    });
    transport.sendApp(authPayload);
    this.authRetryTimer = setInterval(() => {
      transport.sendApp(authPayload);
    }, 500);

    const accepted = await withTimeout(authPromise, AUTH_TIMEOUT_MS, false);
    if (this.authRetryTimer !== -1) {
      clearInterval(this.authRetryTimer);
      this.authRetryTimer = -1;
    }
    if (this.closing) {
      this.stop();
      return;
    }
    if (!accepted) {
      this.fail(this.authError.length > 0 ? this.authError : '流媒体鉴权失败');
      return;
    }

    this.negotiated = true;
    this.setAudioEnabled(this.audioEnabled);
    this.phase('streaming', '已连接');
    this.startRuntime();
  }

  private startRuntime(): void {
    this.lastStatsAt = Date.now();
    this.lastPeerPacketAt = this.lastStatsAt;
    this.lastPongTimestampUs = 0;
    this.feedbackRttMs = 0;
    this.lastAudioPingUs = 0;
    this.frameCountWindow = 0;
    this.byteCountWindow = 0;
    this.sendPing();
    this.pingTimer = setInterval(() => {
      this.sendPing();
    }, 250);
    this.statsTimer = setInterval(() => {
      this.publishStats();
    }, 1000);
    this.idrTimer = setTimeout(() => {
      if (!this.firstFrameSeen) {
        this.requestKeyFrame();
        this.idrRepeatTimer = setInterval(() => {
          if (this.firstFrameSeen) {
            if (this.idrRepeatTimer !== -1) {
              clearInterval(this.idrRepeatTimer);
              this.idrRepeatTimer = -1;
            }
            return;
          }
          this.requestKeyFrame();
        }, 2500);
      }
    }, 1200);
  }

  private sendPing(): void {
    const transport = this.transport;
    if (transport === null || this.closing) {
      return;
    }
    const sentAt = nowUs();
    transport.sendApp(WireCodec.buildPing(sentAt, this.feedbackRttMs, transport.sampleLossPermille()));
    this.feedbackRttMs = 0;
  }

  private requestKeyFrame(): void {
    const transport = this.transport;
    if (transport !== null && !this.closing) {
      transport.sendApp(WireCodec.buildIdrRequest());
    }
  }

  private publishStats(): void {
    const now = Date.now();
    if (now - this.lastPeerPacketAt > 20_000) {
      this.end('MEDIA_TIMEOUT', true);
      return;
    }
    const elapsed = Math.max(1, now - this.lastStatsAt);
    this.snapshot.fps = Math.round(this.frameCountWindow * 1000 / elapsed);
    this.snapshot.bitrateKbps = Math.round(this.byteCountWindow * 8 / elapsed);
    this.frameCountWindow = 0;
    this.byteCountWindow = 0;
    this.lastStatsAt = now;
    if (this.pingSamples > 0) {
      this.snapshot.latencyMs = Math.round(this.rttSumMs / this.pingSamples);
      this.rttSumMs = 0;
      this.pingSamples = 0;
    }
    this.emitSnapshot();
  }

  private handleAppFrame(frame: WireFrame): void {
    const payload = frame.payload;
    if (this.closing || payload.length < 4) {
      return;
    }
    this.lastPeerPacketAt = Date.now();
    const type = payload[0];
    if (type === Wire.APP_AUDIO_FRAME) {
      // Audio playback needs the native Opus decoder (libosmiumaudio.so),
      // which is not part of this build yet. Drop the frame but keep the
      // session alive so video and input are unaffected.
      return;
    }
    if (type === Wire.APP_VIDEO_CHUNK) {
      this.handleVideoChunk(payload);
      return;
    }
    if (type === Wire.APP_AUTH_RESPONSE) {
      const response = WireCodec.parseAuthResponse(payload);
      if (response !== null) {
        this.authError = response.accepted ? '' : (response.message.length > 0
          ? response.message : ('鉴权错误 ' + response.errorCode.toString()));
        const resolve = this.authResolver;
        this.authResolver = null;
        if (resolve !== null) {
          resolve(response.accepted);
        }
      }
      return;
    }
    if (type === Wire.APP_PONG) {
      if (payload.length >= 12) {
        const sentAt = Bytes.readU64le(payload, 4);
        const rtt = (nowUs() - sentAt) / 1000;
        if (sentAt > this.lastPongTimestampUs && rtt >= 0 && rtt < 5000) {
          this.lastPongTimestampUs = sentAt;
          this.feedbackRttMs = Math.max(1, Math.round(rtt));
          this.rttSumMs += this.feedbackRttMs;
          this.pingSamples++;
        }
      }
      return;
    }
    if (type === Wire.APP_PING) {
      // Echo the host timestamp so its RTT sampling keeps working.
      if (payload.length >= 12) {
        const transport = this.transport;
        if (transport !== null) {
          const pong = new Uint8Array(20);
          pong.set(WireCodec.appHeader(Wire.APP_PONG, 0), 0);
          pong.set(payload.subarray(4, 12), 4);
          pong.set(Bytes.u64le(nowUs()), 12);
          transport.sendApp(pong);
        }
      }
      return;
    }
    if (type === Wire.APP_DISCONNECT) {
      this.end('HOST_ENDED', true);
      return;
    }
    if (type === Wire.APP_HOST_STATUS_JSON) {
      const limit = WireCodec.parseWindowsFpsLimit(payload);
      if (limit?.requested !== this.windowsFpsLimit?.requested || limit?.max !== this.windowsFpsLimit?.max) {
        this.windowsFpsLimit = limit;
        if (this.firstFrameSeen) this.notifyWindowsFpsLimit();
      }
      return;
    }
    if (type === Wire.APP_VIDEO_FEC) {
      return;
    }
  }

  private handleVideoChunk(payload: Uint8Array): void {
    const info: VideoChunkInfo | null = WireCodec.parseVideoChunk(payload);
    if (info === null) {
      return;
    }
    if (info.frameId > this.newestFrameId) {
      this.newestFrameId = info.frameId;
    }

    if (info.isKeyFrame) {
      this.handleKeyChunk(info);
      return;
    }

    if (info.frameId !== this.chunkFrameId) {
      this.chunkFrameId = info.frameId;
      this.chunkTotal = info.totalChunks;
      this.chunkGot = 0;
      this.chunkCodec = info.codecId;
      this.chunkWidth = info.width;
      this.chunkHeight = info.height;
      this.chunkCaptureUs = info.captureTimeUs;
      this.chunks = [];
      for (let i = 0; i < info.totalChunks; i++) {
        this.chunks.push(null);
      }
    }
    if (info.totalChunks !== this.chunkTotal || info.chunkIndex >= this.chunkTotal) {
      return;
    }
    if (this.chunks[info.chunkIndex] === null) {
      this.chunks[info.chunkIndex] = info.payload;
      this.chunkGot++;
    }
    if (this.chunkGot < this.chunkTotal) {
      return;
    }

    const parts = this.chunks;
    const codecId = this.chunkCodec;
    const width = this.chunkWidth;
    const height = this.chunkHeight;
    const captureUs = this.chunkCaptureUs;
    this.chunkFrameId = -1;
    this.chunks = [];
    this.chunkGot = 0;
    this.chunkTotal = 0;
    this.deliverFrame(parts, false, codecId, width, height, captureUs);
  }

  private handleKeyChunk(info: VideoChunkInfo): void {
    if (info.frameId <= this.lastCompletedKeyId) {
      // Late retransmission of a key frame we already delivered.
      return;
    }
    const now = Date.now();
    if (info.frameId !== this.keyFrameId) {
      if (this.keyFrameId >= 0 && this.keyGot < this.keyTotal) {
        hilog.info(0x0000, 'OsmiumSession',
          'keyframe abandoned id=%{public}d got=%{public}d/%{public}d nack=%{public}d',
          this.keyFrameId, this.keyGot, this.keyTotal, this.keyNackAttempts);
      }
      this.keyFrameId = info.frameId;
      this.keyTotal = info.totalChunks;
      this.keyGot = 0;
      this.keyCodec = info.codecId;
      this.keyWidth = info.width;
      this.keyHeight = info.height;
      this.keyCaptureUs = info.captureTimeUs;
      this.keyChunks = [];
      for (let i = 0; i < info.totalChunks; i++) {
        this.keyChunks.push(null);
      }
      this.keyNackAttempts = 0;
      this.keyLastNackAt = 0;
      hilog.info(0x0000, 'OsmiumSession',
        'keyframe start id=%{public}d chunks=%{public}d %{public}dx%{public}d',
        info.frameId, info.totalChunks, info.width, info.height);
    }
    if (info.totalChunks !== this.keyTotal || info.chunkIndex >= this.keyTotal) {
      return;
    }
    if (this.keyChunks[info.chunkIndex] === null) {
      this.keyChunks[info.chunkIndex] = info.payload;
      this.keyGot++;
    }
    this.keyLastChunkAt = now;
    if (this.keyGot < this.keyTotal) {
      this.ensureKeyNackTimer();
      return;
    }

    const parts = this.keyChunks;
    const codecId = this.keyCodec;
    const width = this.keyWidth;
    const height = this.keyHeight;
    const captureUs = this.keyCaptureUs;
    const frameId = this.keyFrameId;
    const nacks = this.keyNackAttempts;
    this.lastCompletedKeyId = frameId;
    this.keyFrameId = -1;
    this.keyChunks = [];
    this.keyGot = 0;
    this.keyTotal = 0;
    this.stopKeyNackTimer();
    this.keyDelivered++;
    if (this.keyDelivered <= 3) {
      hilog.info(0x0000, 'OsmiumSession',
        'keyframe complete id=%{public}d nack=%{public}d delivered=%{public}d',
        frameId, nacks, this.keyDelivered);
    }
    this.deliverFrame(parts, true, codecId, width, height, captureUs);
  }

  private ensureKeyNackTimer(): void {
    if (this.keyNackTimer !== -1) {
      return;
    }
    this.keyNackTimer = setInterval(() => {
      this.maybeSendKeyNack();
    }, 40);
  }

  private stopKeyNackTimer(): void {
    if (this.keyNackTimer !== -1) {
      clearInterval(this.keyNackTimer);
      this.keyNackTimer = -1;
    }
  }

  private maybeSendKeyNack(): void {
    if (this.keyFrameId < 0 || this.keyGot >= this.keyTotal) {
      this.stopKeyNackTimer();
      return;
    }
    const now = Date.now();
    const idle = now - this.keyLastChunkAt;
    const newer = this.newestFrameId > this.keyFrameId;
    const ready = (newer && idle >= 30) || idle >= 80;
    if (!ready) {
      return;
    }
    if (this.keyNackAttempts >= 6) {
      this.stopKeyNackTimer();
      return;
    }
    if (this.keyLastNackAt !== 0 && now - this.keyLastNackAt < 60) {
      return;
    }
    const missing: number[] = [];
    for (let i = 0; i < this.keyTotal; i++) {
      if (this.keyChunks[i] === null) {
        missing.push(i);
      }
    }
    if (missing.length === 0) {
      this.stopKeyNackTimer();
      return;
    }
    const transport = this.transport;
    if (transport === null || this.closing) {
      this.stopKeyNackTimer();
      return;
    }
    // The host accepts up to 64 indices per packet; cover larger gaps with batches.
    for (let offset = 0; offset < missing.length && offset < 128; offset += 64) {
      const batch = missing.slice(offset, offset + 64);
      transport.sendApp(WireCodec.buildKeyChunkNack(this.keyFrameId, this.keyTotal, batch));
    }
    this.keyNackAttempts++;
    this.keyLastNackAt = now;
    if (this.keyNackAttempts <= 3) {
      hilog.info(0x0000, 'OsmiumSession',
        'keyframe nack id=%{public}d missing=%{public}d/%{public}d attempt=%{public}d',
        this.keyFrameId, missing.length, this.keyTotal, this.keyNackAttempts);
    }
  }

  private deliverFrame(parts: Array<Uint8Array | null>, isKey: boolean, codecId: number,
    width: number, height: number, captureUs: number): void {
    let total = 0;
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      if (part === null) {
        return;
      }
      total += part.length;
    }
    const first = parts[0];
    if (first === null || total === 0) return;
    let frameData = first;
    if (parts.length > 1) {
      frameData = new Uint8Array(total);
      let offset = 0;
      for (let i = 0; i < parts.length; i++) {
        const part = parts[i];
        if (part === null) return;
        frameData.set(part, offset);
        offset += part.length;
      }
    }

    if (this.snapshot.width !== width || this.snapshot.height !== height ||
      this.snapshot.codecId !== codecId) {
      this.snapshot.width = width;
      this.snapshot.height = height;
      this.snapshot.codecId = codecId;
      const configCb = this.onVideoConfig;
      if (configCb !== null) {
        configCb(codecId, width, height);
      }
    }

    this.frameCountWindow++;
    this.byteCountWindow += total;
    this.snapshot.framesDecoded++;
    if (isKey) {
      this.snapshot.keyFrames++;
    }
    const firstFrame = !this.firstFrameSeen && (isKey || total > 0);
    if (firstFrame) {
      this.firstFrameSeen = true;
      const signal = this.signal;
      if (signal !== null) {
        signal.sendSessionConfirm(this.sessionId);
      }
      if (this.idrRepeatTimer !== -1) {
        clearInterval(this.idrRepeatTimer);
        this.idrRepeatTimer = -1;
      }
    }

    const frameCb = this.onVideoFrame;
    if (frameCb !== null) {
      frameCb(frameData, isKey, captureUs);
    }
    if (firstFrame) this.notifyWindowsFpsLimit();
  }

  private notifyWindowsFpsLimit(): void {
    const limit = this.windowsFpsLimit;
    if (limit !== null && limit.requested === this.config.fps) {
      this.onWindowsFpsLimit?.(limit.requested, limit.max);
    }
  }

  mouseMove(x: number, y: number): void {
    const transport = this.transport;
    if (transport !== null && this.negotiated) {
      transport.sendApp(WireCodec.buildMouseMove(true, x, y));
    }
  }

  mouseButton(button: number, down: boolean): void {
    const transport = this.transport;
    if (transport !== null && this.negotiated) {
      transport.sendApp(WireCodec.buildMouseButton(button, down));
    }
  }

  mouseWheel(dx: number, dy: number): void {
    const transport = this.transport;
    if (transport !== null && this.negotiated) {
      transport.sendApp(WireCodec.buildMouseWheel(dx, dy));
    }
  }

  sendText(text: string): void {
    const transport = this.transport;
    if (transport !== null && this.negotiated && text.length > 0) {
      transport.sendApp(WireCodec.buildUnicodeText(text));
    }
  }

  sendKey(vk: number, scan: number, down: boolean, extended: boolean): void {
    const transport = this.transport;
    if (transport !== null && this.negotiated) {
      transport.sendApp(WireCodec.buildKey(vk, scan, down, extended));
    }
  }

  /** Ask the host for a fresh key frame (e.g. after a decoder reset). */
  requestIdr(): void {
    this.requestKeyFrame();
  }

  setVideoMode(width: number, height: number, fps: number): boolean {
    const transport = this.transport;
    if (transport === null || this.closing || !this.negotiated) return false;
    const bitrate = this.config.bitrateKbps > 0 ? this.config.bitrateKbps :
      SessionController.recommendedBitrateKbps(width, height, fps);
    if (!transport.sendApp(WireCodec.buildVideoParams(width, height, fps, bitrate))) return false;
    this.config.width = width;
    this.config.height = height;
    this.config.fps = fps;
    return true;
  }

  setAudioEnabled(enabled: boolean): void {
    this.audioEnabled = enabled;
    // No native audio decoder in this build; keep the host muted so it does
    // not spend bandwidth on frames we cannot render.
    const transport = this.transport;
    if (transport === null || this.closing || !this.negotiated) return;
    const command = new Uint8Array(8);
    command[0] = Wire.APP_AUDIO_CONTROL;
    command[4] = 1;
    transport.sendApp(command);
  }

  stop(): void {
    if (this.closing) return;
    this.closing = true;
    if (SessionController.activeSession === this) {
      SessionController.activeSession = null;
    }
    this.shutdown(true, false);
  }

  private shutdown(notifyServer: boolean, failed: boolean): void {
    this.negotiated = false;
    if (this.bridgeResendTimer !== -1) {
      clearInterval(this.bridgeResendTimer);
      this.bridgeResendTimer = -1;
    }
    if (this.authRetryTimer !== -1) {
      clearInterval(this.authRetryTimer);
      this.authRetryTimer = -1;
    }
    if (this.pingTimer !== -1) {
      clearInterval(this.pingTimer);
      this.pingTimer = -1;
    }
    if (this.statsTimer !== -1) {
      clearInterval(this.statsTimer);
      this.statsTimer = -1;
    }
    if (this.idrTimer !== -1) {
      clearTimeout(this.idrTimer);
      this.idrTimer = -1;
    }
    if (this.idrRepeatTimer !== -1) {
      clearInterval(this.idrRepeatTimer);
      this.idrRepeatTimer = -1;
    }
    this.stopKeyNackTimer();
    const transport = this.transport;
    this.transport = null;
    if (transport !== null) {
      transport.close();
    }
    const signal = this.signal;
    this.signal = null;
    if (signal !== null) {
      signal.onStateChange = null;
      signal.onSessionEnd = null;
      signal.onFatal = null;
      if (notifyServer && this.requestSubmitted) {
        signal.finishSession(this.sessionId, 'CLIENT_CLOSED', failed);
      } else {
        signal.stop();
      }
    }
    this.requestSubmitted = false;
    this.challengeResolver?.(null);
    this.bridgeResolver?.(null);
    this.establishedResolver?.(false);
    this.authResolver?.(false);
    this.registeredResolver?.(false);
    this.challengeResolver = null;
    this.bridgeResolver = null;
    this.establishedResolver = null;
    this.authResolver = null;
    this.registeredResolver = null;
    this.firstFrameSeen = false;
    this.windowsFpsLimit = null;
    this.chunks = [];
    this.keyChunks = [];
    this.keyFrameId = -1;
    this.keyGot = 0;
    this.keyTotal = 0;
    this.lastCompletedKeyId = -1;
    this.newestFrameId = -1;
    this.snapshot.phase = 'closed';
  }
}
