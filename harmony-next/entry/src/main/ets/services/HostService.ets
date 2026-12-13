import { hilog } from '@kit.PerformanceAnalysisKit';
import { display } from '@kit.ArkUI';
import { connection } from '@kit.NetworkKit';
import { AccountSession } from '../models/Models';
import { Store } from './Store';
import { DeviceIdentity } from './DeviceIdentity';
import { PROTOCOL_VERSION } from '../common/ProtocolVersion';
import {
  BridgeReadyInfo,
  ConnectAuthInfo,
  HostIncomingInfo,
  SignalClient
} from './proto/SignalClient';
import { Bytes } from './proto/Bytes';
import { Crypto, EcdhKeyPair } from './proto/Crypto';
import { UdpTransport } from './proto/UdpTransport';
import {
  Candidate,
  InputTouchPoint,
  MouseButtonInfo,
  MouseMoveInfo,
  MouseWheelInfo,
  PingInfo,
  Wire,
  WireCodec,
  WireFrame
} from './proto/Wire';
import { requestHostLongPress, requestHostSwipe, requestHostTap, requestHostText } from './AccessibilityBridge';
import { EncodedFrame, HostVideo } from './HostVideo';

const HOST_CAPS: number = 0xe8;
const VIDEO_CHUNK_BYTES: number = 1200;
const AUTH_WAIT_MS: number = 15000;
const BRIDGE_WAIT_MS: number = 20000;
const PUNCH_WAIT_MS: number = 15000;
const STREAM_AUTH_WAIT_MS: number = 12000;
const MIN_SWIPE_PX: number = 14;
/* A real controller pings every couple of seconds. If the stream goes quiet
   for this long the peer is gone (sleep, crash, network drop) and the host
   must release the session, otherwise every later connection is refused. */
const CONTROLLER_IDLE_TIMEOUT_MS: number = 20000;
/* A new incoming request may take over a session whose controller has already
   been silent this long, instead of answering HOST_BUSY. */
const CONTROLLER_STALE_MS: number = 10000;
const CONTROLLER_WATCH_MS: number = 3000;

function nowUs(): number {
  return Date.now() * 1000;
}

/**
 * Host half of an Osmium session.
 *
 * Flow (mirrors P2PCoordinator.HostSession on the Windows side):
 *   incoming_connect → connect_challenge → controller connect_auth
 *   → bind UDP + connect_auth_verified → bridge_ready → punch
 *   → APP_AUTH_REQUEST/APP_AUTH_RESPONSE → H.264 video + input.
 */
export class HostService {
  private static instance: HostService | null = null;

  static shared(): HostService {
    if (HostService.instance === null) {
      HostService.instance = new HostService();
    }
    return HostService.instance;
  }

  private signal: SignalClient | null = null;
  private session: AccountSession | null = null;
  private allowed: boolean = false;

  // One host session at a time; runId guards every async continuation.
  private runId: number = 0;
  private transport: UdpTransport | null = null;
  private video: HostVideo | null = null;

  private sessionId: string = '';
  private clientId: string = '';
  private clientName: string = '';
  private sessionToken: Uint8Array | null = null;
  private aesKey: Uint8Array | null = null;
  private tempTag: Uint8Array | null = null;

  private hostKey: EcdhKeyPair | null = null;
  private challengeNonce: Uint8Array | null = null;

  private pendingClientPub: Uint8Array | null = null;
  private pendingPrimaryCode: string = '';
  private awaitingAuth: boolean = false;
  private awaitingBridge: boolean = false;
  private awaitingPunch: boolean = false;
  private streaming: boolean = false;

  private authTimer: number = -1;
  private bridgeTimer: number = -1;
  private punchTimer: number = -1;
  private streamTimer: number = -1;
  private statsTimer: number = -1;
  private controllerWatchTimer: number = -1;
  private lastControllerAt: number = 0;

  private frameId: number = 0;
  private framesWindow: number = 0;
  private bytesWindow: number = 0;
  private lastStatsAt: number = 0;
  private repeatingKey: boolean = false;

  // Controller pointer state, normalized to the captured display.
  private mouseX: number = 0.5;
  private mouseY: number = 0.5;
  private mouseDown: boolean = false;
  private mouseButton: number = 0;
  private downX: number = 0.5;
  private downY: number = 0.5;
  private screenW: number = 0;
  private screenH: number = 0;
  private wheelBusy: boolean = false;
  private touchDown: boolean = false;
  private touchDownX: number = 0.5;
  private touchDownY: number = 0.5;

  private publish(state: string, detail: string): void {
    AppStorage.setOrCreate('hostState', state);
    AppStorage.setOrCreate('hostDetail', detail);
  }

  isRunning(): boolean {
    return this.signal !== null;
  }

  isStreaming(): boolean {
    return this.streaming;
  }

  /** Six digit code shown on the host page for cross-account controllers. */
  accessCode(): string {
    let code = Store.getString('host_access_code', '');
    if (code.length !== 6) {
      code = HostService.newAccessCode();
      Store.setString('host_access_code', code);
    }
    AppStorage.setOrCreate('hostAccessCode', code);
    return code;
  }

  private static newAccessCode(): string {
    const r = Crypto.randomBytes(4);
    const v = (((r[0] << 24) | (r[1] << 16) | (r[2] << 8) | r[3]) >>> 0);
    return (100000 + (v % 900000)).toString();
  }

  regenerateAccessCode(): string {
    const code = HostService.newAccessCode();
    Store.setString('host_access_code', code);
    AppStorage.setOrCreate('hostAccessCode', code);
    return code;
  }

  /** Opens (or refreshes) the host registration. Safe to call repeatedly. */
  start(): void {
    const session = Store.loadSession();
    this.session = session;
    this.allowed = Store.getBool('host_allowed', false);

    if (session === null || session.isDemo) {
      this.publish('unavailable', '请先登录 Osmium 账号');
      return;
    }
    if (!this.allowed) {
      this.publish('off', '远程控制未开启');
      this.stop(true);
      return;
    }
    this.accessCode();
    if (this.signal !== null) {
      return;
    }

    const signal = new SignalClient(DeviceIdentity.getDeviceId(), DeviceIdentity.getDeviceSecret(),
      DeviceIdentity.getDeviceName(), session.ltoken);
    signal.setAllowRemote(true);
    this.signal = signal;

    signal.onRegistered = (info) => {
      if (!info.accountAuthenticated) {
        this.publish('error', '账号鉴权失败，请回到首页刷新登录状态');
        return;
      }
      const code = DeviceIdentity.format(DeviceIdentity.getDeviceId());
      AppStorage.setOrCreate('hostDeviceCode', code);
      this.publish('online', '等待远程连接');
    };
    signal.onStateChange = (connected: boolean, text: string) => {
      if (connected) {
        return;
      }
      if (this.signal === signal) {
        this.publish('connecting', text);
      }
    };
    signal.onIncomingConnect = (info: HostIncomingInfo) => {
      this.handleIncoming(signal, info);
    };
    signal.onConnectAuth = (info: ConnectAuthInfo) => {
      this.handleConnectAuth(signal, info);
    };
    signal.onBridgeReady = (info: BridgeReadyInfo) => {
      this.handleBridgeReady(signal, info);
    };
    signal.onCandidate = (sessionId: string, candidate: Candidate) => {
      if (this.signal === signal && this.sessionId === sessionId && this.awaitingPunch) {
        this.transport?.addRemoteCandidate(candidate);
      }
    };
    signal.onSessionEnd = (sessionId: string, reason: string, peerOffline: boolean) => {
      if (this.sessionId.length > 0 && sessionId === this.sessionId) {
        this.endSession('控制器已断开');
      }
    };
    signal.onFatal = (message: string) => {
      if (this.signal === signal) {
        this.publish('error', message);
      }
    };
    this.publish('connecting', '正在连接信令服务器');
    signal.start();
  }

  /** Stops the host socket. Keeps `host_allowed` so the next start resumes. */
  stop(silent: boolean = false): void {
    this.endSession('');
    const signal = this.signal;
    this.signal = null;
    if (signal !== null) {
      try {
        signal.stop();
      } catch (e) {
      }
    }
    if (!silent) {
      this.publish('off', this.allowed ? '远程控制已暂停' : '远程控制未开启');
    }
  }

  setAllowed(value: boolean): void {
    this.allowed = value;
    Store.setBool('host_allowed', value);
    if (value) {
      // allowRemote is part of the register frame, so a reconnect is required.
      this.stop(true);
      this.start();
    } else {
      this.stop(true);
      this.publish('off', '远程控制未开启');
    }
  }

  private handleIncoming(signal: SignalClient, info: HostIncomingInfo): void {
    hilog.info(0x0000, 'OsmiumHost', 'incoming session from %{public}s', info.clientDeviceId);
    AppStorage.setOrCreate('hostLastClient', info.clientName);
    AppStorage.setOrCreate('hostLastClientId', DeviceIdentity.format(info.clientDeviceId));

    if (this.sessionId.length > 0) {
      const idleMs = this.lastControllerAt > 0 ? Date.now() - this.lastControllerAt : 0;
      if (this.streaming && idleMs > CONTROLLER_STALE_MS) {
        /* The previous controller stopped answering pings. Release the dead
           session so a new controller is not locked out by HOST_BUSY. */
        hilog.warn(0x0000, 'OsmiumHost', 'replacing idle controller (silent %{public}dms)', idleMs);
        this.endSession('控制器已离线');
      } else {
        signal.sendConnectRejectToClient(info.sessionId, info.clientDeviceId, 'HOST_BUSY',
          'Host is already in a remote session');
        return;
      }
    }

    const token = Bytes.fromHex(info.sessionId);
    if (token.length !== 16) {
      signal.sendConnectRejectToClient(info.sessionId, info.clientDeviceId, 'BAD_TOKEN',
        'Invalid session token');
      return;
    }

    let clientPub: Uint8Array;
    try {
      clientPub = Bytes.normalizeP256PublicKey(Bytes.fromBase64(info.clientPublicKey));
    } catch (e) {
      signal.sendConnectRejectToClient(info.sessionId, info.clientDeviceId, 'BAD_KEY',
        'Invalid controller public key');
      return;
    }
    if (clientPub.length < 60) {
      signal.sendConnectRejectToClient(info.sessionId, info.clientDeviceId, 'BAD_KEY',
        'Invalid controller public key');
      return;
    }

    const primaryCode = info.sameAccountVerified && info.sameAccountAuthSecret.length > 0
      ? info.sameAccountAuthSecret : this.accessCode();

    let hostKey: EcdhKeyPair;
    let aesKey: Uint8Array;
    try {
      hostKey = Crypto.generateEcdhKeyPair();
      const shared = Crypto.ecdh(hostKey.priKey, clientPub);
      aesKey = Crypto.deriveSessionKey(shared, token);
    } catch (e) {
      hilog.error(0x0000, 'OsmiumHost', 'key agreement failed: %{public}s', (e as Error).message);
      signal.sendConnectRejectToClient(info.sessionId, info.clientDeviceId, 'CRYPTO_ERROR',
        'Key agreement failed');
      return;
    }

    const nonce = Crypto.randomBytes(16);
    const codeHash = Crypto.sha256(Bytes.utf8(primaryCode.trim().toUpperCase()));
    const tempTag = Crypto.hmacSha256(codeHash, Bytes.concat([
      token, nonce, clientPub, hostKey.pubSpki
    ]));

    this.runId++;
    this.sessionId = info.sessionId;
    this.clientId = info.clientDeviceId;
    this.clientName = info.clientName;
    this.sessionToken = token;
    this.aesKey = aesKey;
    this.tempTag = tempTag;
    this.hostKey = hostKey;
    this.challengeNonce = nonce;
    this.pendingClientPub = clientPub;
    this.pendingPrimaryCode = primaryCode;
    this.awaitingAuth = true;
    this.awaitingBridge = false;
    this.awaitingPunch = false;
    this.streaming = false;

    this.publish('request', '正在与「' + info.clientName + '」建立加密会话');
    AppStorage.setOrCreate('hostActiveClient', info.clientName);
    AppStorage.setOrCreate('hostSessionActive', true);

    const transport = new UdpTransport();
    this.transport = transport;
    transport.prepare(signal.stunHost, signal.stunPort);
    if (!signal.sendConnectChallenge(info.sessionId, info.clientDeviceId,
      Bytes.base64(hostKey.pubSpki), Bytes.base64(nonce), true)) {
      this.endSession('信令连接已断开');
      return;
    }

    const run = this.runId;
    this.clearHandshakeTimers();
    this.authTimer = setTimeout(() => {
      if (this.runId === run && this.awaitingAuth) {
        this.rejectSession(signal, 'AUTH_TIMEOUT', 'Access code verification timed out');
      }
    }, AUTH_WAIT_MS);
  }

  private handleConnectAuth(signal: SignalClient, info: ConnectAuthInfo): void {
    if (!this.awaitingAuth || info.sessionId !== this.sessionId) {
      return;
    }
    const aesKey = this.aesKey;
    const tempTag = this.tempTag;
    if (aesKey === null || tempTag === null) {
      return;
    }
    this.awaitingAuth = false;
    if (this.authTimer !== -1) {
      clearTimeout(this.authTimer);
      this.authTimer = -1;
    }

    let received: Uint8Array;
    try {
      received = Bytes.fromBase64(info.authTag);
    } catch (e) {
      this.rejectSession(signal, 'INVALID_ACCESS_CODE', 'Invalid remote access code');
      return;
    }
    const expected = info.boundAuth
      ? Crypto.hmacSha256(aesKey, Bytes.concat([Bytes.ascii('OSM1-CONNECT-AUTH-V2'), tempTag]))
      : tempTag;
    if (received.length !== 32 || !Bytes.equal(received, expected)) {
      hilog.warn(0x0000, 'OsmiumHost', 'access tag mismatch from %{public}s', this.clientId);
      this.rejectSession(signal, 'INVALID_ACCESS_CODE', 'Invalid remote access code');
      return;
    }

    hilog.info(0x0000, 'OsmiumHost', 'access tag verified for %{public}s', this.clientId);
    this.publish('request', '访问码校验通过，正在建立直连');
    this.beginTransport(signal);
  }

  private async beginTransport(signal: SignalClient): Promise<void> {
    const run = this.runId;
    const token = this.sessionToken;
    const aesKey = this.aesKey;
    if (token === null || aesKey === null) {
      return;
    }
    const transport = this.transport;
    if (transport === null) return;
    transport.setRole(Wire.ROLE_HOST);
    transport.onFrame = (frame: WireFrame) => {
      this.handleAppFrame(frame);
    };
    transport.onEstablished = (endpoint: string) => {
      if (this.runId !== run) {
        return;
      }
      this.awaitingPunch = false;
      if (this.punchTimer !== -1) {
        clearTimeout(this.punchTimer);
        this.punchTimer = -1;
      }
      AppStorage.setOrCreate('hostRoute', 'P2P ' + endpoint);
      this.publish('request', '直连已建立，等待控制器鉴权');
      this.armStreamAuthTimeout(run);
    };
    transport.onError = (message: string) => {
      if (this.runId === run) {
        hilog.warn(0x0000, 'OsmiumHost', 'transport: %{public}s', message);
      }
    };
    const bound = await transport.bind();
    if (this.runId !== run) {
      transport.close();
      return;
    }
    if (!bound) {
      this.rejectSession(signal, 'TRANSPORT_ERROR', 'Host failed to bind UDP socket');
      return;
    }
    transport.setKeys(aesKey, token, Crypto.randomBytes(4));

    const candidates = transport.localCandidates(HostService.localIpv4(), (items: Object[]) => {
      if (this.runId === run && this.transport === transport && !transport.isEstablished()) {
        signal.sendBridgeCandidates(this.sessionId, items, []);
      }
    });
    this.awaitingBridge = true;
    if (!signal.sendConnectAuthVerified(this.sessionId, this.clientId, PROTOCOL_VERSION, candidates, [])) {
      this.endSession('信令连接已断开');
      return;
    }
    this.bridgeTimer = setTimeout(() => {
      if (this.runId === run && this.awaitingBridge) {
        this.endSession('未收到传输桥接信息');
      }
    }, BRIDGE_WAIT_MS);
  }

  private handleBridgeReady(signal: SignalClient, info: BridgeReadyInfo): void {
    if (info.sessionId !== this.sessionId || !this.awaitingBridge) {
      return;
    }
    this.awaitingBridge = false;
    if (this.bridgeTimer !== -1) {
      clearTimeout(this.bridgeTimer);
      this.bridgeTimer = -1;
    }
    const transport = this.transport;
    if (transport === null) {
      return;
    }
    const peer = WireCodec.parseCandidates(info.candidates);
    if (peer.length === 0) {
      this.endSession('控制器未提供可用候选地址');
      return;
    }
    transport.setRemoteCandidates(peer);
    const run = this.runId;
    this.awaitingPunch = true;
    this.publish('request', '正在打通直连通道');
    transport.punch();
    this.punchTimer = setTimeout(() => {
      if (this.runId === run && this.awaitingPunch) {
        this.endSession('P2P 直连失败');
      }
    }, PUNCH_WAIT_MS);
  }

  private armStreamAuthTimeout(run: number): void {
    if (this.streamTimer !== -1) {
      clearTimeout(this.streamTimer);
    }
    this.streamTimer = setTimeout(() => {
      if (this.runId === run && !this.streaming) {
        this.endSession('控制器未完成媒体鉴权');
      }
    }, STREAM_AUTH_WAIT_MS);
  }

  private handleAppFrame(frame: WireFrame): void {
    const payload = frame.payload;
    if (payload.length < 4) {
      return;
    }
    this.lastControllerAt = Date.now();
    const type = payload[0];
    if (type === Wire.APP_AUTH_REQUEST) {
      this.handleStreamAuth(payload);
      return;
    }
    if (!this.streaming) {
      return;
    }
    if (type === Wire.APP_PING) {
      const ping: PingInfo | null = WireCodec.parsePing(payload);
      const transport = this.transport;
      if (ping !== null && transport !== null) {
        transport.sendApp(WireCodec.buildPong(ping.timestampUs, nowUs()));
      }
      return;
    }
    if (type === Wire.APP_VIDEO_IDR_REQUEST) {
      this.requestKeyFrame();
      return;
    }
    if (type === Wire.APP_DISCONNECT) {
      this.endSession('控制器已断开');
      return;
    }
    if (type === Wire.APP_INPUT_MOUSE_MOVE) {
      const move: MouseMoveInfo | null = WireCodec.parseMouseMove(payload);
      if (move !== null) {
        this.applyMouseMove(move);
      }
      return;
    }
    if (type === Wire.APP_INPUT_MOUSE_BUTTON) {
      const button: MouseButtonInfo | null = WireCodec.parseMouseButton(payload);
      if (button !== null) {
        this.handleMouseButton(button);
      }
      return;
    }
    if (type === Wire.APP_INPUT_MOUSE_WHEEL) {
      const wheel: MouseWheelInfo | null = WireCodec.parseMouseWheel(payload);
      if (wheel !== null) {
        this.handleWheel(wheel);
      }
      return;
    }
    if (type === Wire.APP_INPUT_TOUCH) {
      const touch = WireCodec.parseTouch(payload);
      if (touch !== null) {
        this.handleTouch(touch.contacts);
      }
      return;
    }
    if (type === Wire.APP_INPUT_UNICODE_TEXT) {
      const text = Bytes.utf8Text(payload.subarray(4));
      if (text.length > 0) {
        requestHostText(text).catch(() => {
        });
      }
      return;
    }
    if (type === Wire.APP_INPUT_KEY) {
      // HarmonyOS does not expose key injection to third-party apps; the
      // accessibility extension can only replay pointer gestures and setText.
      return;
    }
  }

  private handleStreamAuth(payload: Uint8Array): void {
    const tempTag = this.tempTag;
    const transport = this.transport;
    if (tempTag === null || transport === null) {
      return;
    }
    if (payload.length < 60) {
      return;
    }
    const tag = payload.subarray(4, 36);
    if (!Bytes.equal(tag, tempTag)) {
      hilog.warn(0x0000, 'OsmiumHost', 'media auth tag rejected');
      transport.sendApp(WireCodec.buildAuthResponse(false, 403,
        'Invalid remote access code', HOST_CAPS));
      this.endSession('媒体鉴权失败');
      return;
    }
    let width = Bytes.readI32le(payload, 36);
    let height = Bytes.readI32le(payload, 40);
    let fps = Bytes.readI32le(payload, 44);
    let bitrate = Bytes.readI32le(payload, 48);
    if (width <= 0 || height <= 0) {
      const info = display.getDefaultDisplaySync();
      width = info.width;
      height = info.height;
    }
    if (fps <= 0) {
      fps = 30;
    }
    if (bitrate <= 0) {
      bitrate = 4000;
    }
    transport.sendApp(WireCodec.buildAuthResponse(true, 0, 'Authenticated', HOST_CAPS));
    hilog.info(0x0000, 'OsmiumHost', 'media auth ok %{public}dx%{public}d@%{public}d',
      width, height, fps);

    // Screen stream geometry: keep the panel aspect ratio, cap the long edge
    // so software AES-GCM on the ArkTS side keeps up.
    const capped = HostService.captureSize(width, height, 1280);
    this.streaming = true;
    this.lastControllerAt = Date.now();
    this.startControllerWatch();
    if (this.streamTimer !== -1) {
      clearTimeout(this.streamTimer);
      this.streamTimer = -1;
    }
    this.publish('streaming', '被控会话进行中');
    this.startVideo(capped.width, capped.height, Math.min(fps, 30),
      Math.min(bitrate, 8000), Math.max(1, (fps * 0.6) | 0));
  }

  private static captureSize(width: number, height: number, maxEdge: number): CaptureSize {
    const out = new CaptureSize();
    const longEdge = Math.max(width, height);
    if (longEdge <= maxEdge) {
      out.width = width & ~1;
      out.height = height & ~1;
    } else {
      const scale = maxEdge / longEdge;
      out.width = (Math.round(width * scale) + 1) & ~1;
      out.height = (Math.round(height * scale) + 1) & ~1;
    }
    if (out.width < 2) out.width = 2;
    if (out.height < 2) out.height = 2;
    return out;
  }

  private startVideo(width: number, height: number, fps: number, bitrateKbps: number, gopSeconds: number): void {
    this.stopVideo();
    this.frameId = 0;
    this.framesWindow = 0;
    this.bytesWindow = 0;
    this.lastStatsAt = Date.now();
    this.repeatingKey = false;
    const video = new HostVideo();
    this.video = video;
    const started = video.start(width, height, fps, bitrateKbps, (frame: EncodedFrame) => {
      this.onEncodedFrame(frame);
    });
    if (!started) {
      this.publish('error', '屏幕编码器启动失败');
      this.endSession('屏幕编码器启动失败');
      return;
    }
    AppStorage.setOrCreate('hostVideoSize', width.toString() + 'x' + height.toString());
    this.startStats();
    hilog.info(0x0000, 'OsmiumHost', 'video started %{public}dx%{public}d@%{public}d',
      width, height, fps);
  }

  private onEncodedFrame(frame: EncodedFrame): void {
    const transport = this.transport;
    if (transport === null || !this.streaming) {
      return;
    }
    const data = frame.data;
    if (data.length === 0) {
      return;
    }
    this.frameId = (this.frameId + 1) >>> 0;
    if (this.frameId === 0) {
      this.frameId = 1;
    }
    const total = Math.ceil(data.length / VIDEO_CHUNK_BYTES);
    const frameId = this.frameId;
    const w = frame.width > 0 ? frame.width : 0;
    const h = frame.height > 0 ? frame.height : 0;
    const passes = frame.isKey ? 2 : 1;
    for (let pass = 0; pass < passes; pass++) {
      for (let i = 0; i < total; i++) {
        const off = i * VIDEO_CHUNK_BYTES;
        const end = Math.min(off + VIDEO_CHUNK_BYTES, data.length);
        const packet = WireCodec.buildVideoChunk(frameId, i, total, 1, frame.isKey,
          w, h, frame.captureUs, data.subarray(off, end));
        transport.sendApp(packet);
      }
    }
    this.framesWindow++;
    this.bytesWindow += data.length;
    if (frame.isKey) {
      this.repeatingKey = false;
    }
  }

  private startStats(): void {
    if (this.statsTimer !== -1) {
      clearInterval(this.statsTimer);
    }
    this.statsTimer = setInterval(() => {
      const now = Date.now();
      const elapsed = Math.max(1, now - this.lastStatsAt);
      const fps = Math.round(this.framesWindow * 1000 / elapsed);
      const kbps = Math.round(this.bytesWindow * 8 / elapsed);
      this.framesWindow = 0;
      this.bytesWindow = 0;
      this.lastStatsAt = now;
      AppStorage.setOrCreate('hostVideoFps', fps);
      AppStorage.setOrCreate('hostVideoKbps', kbps);
      if (this.streaming) {
        this.publish('streaming', '被控会话进行中 · ' + fps.toString() + ' fps · ' +
          kbps.toString() + ' kbps');
      }
    }, 1000);
  }

  private requestKeyFrame(): void {
    const video = this.video;
    if (video !== null && !this.repeatingKey) {
      this.repeatingKey = true;
      video.requestKeyFrame();
    }
  }

  private applyMouseMove(move: MouseMoveInfo): void {
    if (this.screenW <= 0 || this.screenH <= 0) {
      const size = HostService.displaySize();
      this.screenW = size.width;
      this.screenH = size.height;
    }
    if (move.absolute) {
      this.mouseX = HostService.clamp01(move.x);
      this.mouseY = HostService.clamp01(move.y);
      return;
    }
    // Relative mode: the controller sends pixel deltas. Normalise them so the
    // accumulated position still maps onto the captured display.
    this.mouseX = HostService.clamp01(this.mouseX + move.x / this.screenW * 1.6);
    this.mouseY = HostService.clamp01(this.mouseY + move.y / this.screenH * 1.6);
  }

  private static clamp01(value: number): number {
    if (value < 0) return 0;
    if (value > 1) return 1;
    return value;
  }

  private handleMouseButton(button: MouseButtonInfo): void {
    if (button.button !== 0 && button.button !== 1) {
      return;
    }
    if (button.down) {
      this.mouseDown = true;
      this.mouseButton = button.button;
      this.downX = this.mouseX;
      this.downY = this.mouseY;
      return;
    }
    if (!this.mouseDown) {
      return;
    }
    this.mouseDown = false;
    const right = this.mouseButton === 1;
    const endX = this.mouseX;
    const endY = this.mouseY;
    const size = HostService.displaySize();
    const fromX = this.downX * size.width;
    const fromY = this.downY * size.height;
    const toX = endX * size.width;
    const toY = endY * size.height;
    const dx = toX - fromX;
    const dy = toY - fromY;
    if (Math.sqrt(dx * dx + dy * dy) < MIN_SWIPE_PX) {
      if (right) {
        requestHostLongPress(toX, toY).catch(() => {
        });
      } else {
        requestHostTap(toX, toY).catch(() => {
        });
      }
      return;
    }
    if (right) {
      return;
    }
    const duration = Math.max(120, Math.min(700, Math.round(Math.sqrt(dx * dx + dy * dy) * 0.6)));
    requestHostSwipe(fromX, fromY, toX, toY, duration).catch(() => {
    });
  }

  private handleWheel(wheel: MouseWheelInfo): void {
    if (this.wheelBusy || wheel.deltaY === 0) {
      return;
    }
    this.wheelBusy = true;
    setTimeout(() => {
      this.wheelBusy = false;
    }, 160);
    const size = HostService.displaySize();
    const cx = this.mouseX * size.width;
    const cy = this.mouseY * size.height;
    const distance = size.height * 0.22;
    const dy = wheel.deltaY > 0 ? -distance : distance;
    const fromY = Math.max(8, Math.min(size.height - 8, cy - dy / 2));
    const toY = Math.max(8, Math.min(size.height - 8, cy + dy / 2));
    requestHostSwipe(cx, fromY, cx, toY, 200).catch(() => {
    });
  }

  private handleTouch(contacts: InputTouchPoint[]): void {
    if (contacts.length === 0) {
      return;
    }
    const p = contacts[0];
    if (contacts.length > 1) {
      return;
    }
    const size = HostService.displaySize();
    const px = p.x * size.width;
    const py = p.y * size.height;
    if (p.phase === 1) {
      this.touchDown = true;
      this.touchDownX = px;
      this.touchDownY = py;
      this.mouseX = p.x;
      this.mouseY = p.y;
      return;
    }
    if (p.phase === 2) {
      this.mouseX = p.x;
      this.mouseY = p.y;
      return;
    }
    if (p.phase === 3) {
      const endX = this.touchDown ? this.touchDownX : px;
      const endY = this.touchDown ? this.touchDownY : py;
      this.touchDown = false;
      const dx = px - endX;
      const dy = py - endY;
      if (Math.sqrt(dx * dx + dy * dy) < MIN_SWIPE_PX) {
        requestHostTap(px, py).catch(() => {
        });
      } else {
        const duration = Math.max(120, Math.min(800, Math.round(Math.sqrt(dx * dx + dy * dy) * 0.7)));
        requestHostSwipe(endX, endY, px, py, duration).catch(() => {
        });
      }
      return;
    }
    this.touchDown = false;
  }

  private static displaySize(): DisplaySize {
    const out = new DisplaySize();
    try {
      const info = display.getDefaultDisplaySync();
      out.width = info.width;
      out.height = info.height;
    } catch (e) {
      out.width = 1080;
      out.height = 2340;
    }
    if (out.width <= 0 || out.height <= 0) {
      out.width = 1080;
      out.height = 2340;
    }
    return out;
  }

  private static localIpv4(): string {
    try {
      const handle = connection.getDefaultNetSync();
      const props = connection.getConnectionPropertiesSync(handle);
      const links = props.linkAddresses;
      for (let i = 0; i < links.length; i++) {
        const text = links[i].address.address;
        if (text.indexOf(':') < 0 && text.indexOf('127.') !== 0 && text !== '0.0.0.0') {
          return text;
        }
      }
    } catch (e) {
    }
    return '0.0.0.0';
  }

  private rejectSession(signal: SignalClient, code: string, reason: string): void {
    if (this.sessionId.length > 0) {
      signal.sendConnectRejectToClient(this.sessionId, this.clientId, code, reason);
    }
    this.endSession('');
  }

  private endSession(detail: string): void {
    const hadSession = this.sessionId.length > 0;
    this.runId++;
    this.clearHandshakeTimers();
    if (this.controllerWatchTimer !== -1) {
      clearInterval(this.controllerWatchTimer);
      this.controllerWatchTimer = -1;
    }
    this.lastControllerAt = 0;
    this.stopVideo();
    const transport = this.transport;
    this.transport = null;
    if (transport !== null) {
      try {
        transport.close();
      } catch (e) {
      }
    }
    this.sessionId = '';
    this.clientId = '';
    this.clientName = '';
    this.sessionToken = null;
    this.aesKey = null;
    this.tempTag = null;
    this.hostKey = null;
    this.challengeNonce = null;
    this.pendingClientPub = null;
    this.pendingPrimaryCode = '';
    this.awaitingAuth = false;
    this.awaitingBridge = false;
    this.awaitingPunch = false;
    this.streaming = false;
    this.mouseDown = false;
    this.touchDown = false;

    if (hadSession) {
      AppStorage.setOrCreate('hostSessionActive', false);
      AppStorage.setOrCreate('hostVideoFps', 0);
      AppStorage.setOrCreate('hostVideoKbps', 0);
    }
    if (this.signal !== null) {
      this.publish('online', detail.length > 0 ? detail : '等待远程连接');
    }
  }

  private stopVideo(): void {
    const video = this.video;
    this.video = null;
    if (video !== null) {
      try {
        video.stop();
      } catch (e) {
      }
    }
    if (this.statsTimer !== -1) {
      clearInterval(this.statsTimer);
      this.statsTimer = -1;
    }
    if (this.streamTimer !== -1) {
      clearTimeout(this.streamTimer);
      this.streamTimer = -1;
    }
  }

  /** Ends the session when the controller has gone silent for too long. */
  private startControllerWatch(): void {
    if (this.controllerWatchTimer !== -1) {
      clearInterval(this.controllerWatchTimer);
    }
    this.controllerWatchTimer = setInterval(() => {
      if (!this.streaming || this.lastControllerAt <= 0) {
        return;
      }
      const idleMs = Date.now() - this.lastControllerAt;
      if (idleMs > CONTROLLER_IDLE_TIMEOUT_MS) {
        hilog.warn(0x0000, 'OsmiumHost', 'controller silent %{public}dms, ending session', idleMs);
        this.endSession('控制器无响应');
      }
    }, CONTROLLER_WATCH_MS);
  }

  private clearHandshakeTimers(): void {
    if (this.authTimer !== -1) {
      clearTimeout(this.authTimer);
      this.authTimer = -1;
    }
    if (this.bridgeTimer !== -1) {
      clearTimeout(this.bridgeTimer);
      this.bridgeTimer = -1;
    }
    if (this.punchTimer !== -1) {
      clearTimeout(this.punchTimer);
      this.punchTimer = -1;
    }
  }
}

class CaptureSize {
  width: number = 0;
  height: number = 0;
}

class DisplaySize {
  width: number = 0;
  height: number = 0;
}
