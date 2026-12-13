import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PROTOCOL_VERSION } from '../../common/ProtocolVersion';
import { RouteIpv4Resolver } from './RouteIpv4';
import { Candidate, WireCodec } from './Wire';
import { QuickApp } from '../../models/Models';
import { Store } from '../Store';
import { DeviceIdentity } from '../DeviceIdentity';

/** Events surfaced by the Osmium signaling socket. */

export class RegisteredInfo {
  accountAuthenticated: boolean = false;
  encryptionRequired: boolean = true;
  deviceId: string = '';
  deviceIdReassigned: boolean = false;
  useFallbackSecret: boolean = false;
  stunHost: string = '';
  stunPort: number = 0;
  cooldownRemainingMs: number = 0;
}

export class ConnectChallengeInfo {
  sessionId: string = '';
  hostDeviceId: string = '';
  hostName: string = 'Osmium Host';
  hostPublicKey: string = '';
  hostChallengeNonce: string = '';
  enableEncryption: boolean = true;
  boundAuth: boolean = false;
  viewOnly: boolean = false;
  relayOnly: boolean = false;
  sameAccountAuthSecret: string = '';
  stunHost: string = '';
  stunPort: number = 0;
}

export class BridgeReadyInfo {
  sessionId: string = '';
  peerDeviceId: string = '';
  candidates: Object[] = [];
  audioCandidates: Object[] = [];
  stunHost: string = '';
  stunPort: number = 0;
  relayToken: string = '';
  relayPath: string = '/relay';
  kcpEnabled: boolean = false;
  samePublicNetwork: boolean = false;
  punchDelayMs: number = 0;
}

export class ConnectRejectInfo {
  sessionId: string = '';
  code: string = '';
  message: string = '';
  cooldownMs: number = 0;
}

/** The controller's answer to our `connect_challenge`. */
export class ConnectAuthInfo {
  sessionId: string = '';
  clientDeviceId: string = '';
  authTag: string = '';
  boundAuth: boolean = false;
}

/** A remote controller asking this device to act as the host. */
export class HostIncomingInfo {
  sessionId: string = '';
  clientDeviceId: string = '';
  clientName: string = 'Osmium';
  clientPublicKey: string = '';
  sameAccountVerified: boolean = false;
  sameAccountAuthSecret: string = '';
  viewOnlyRequested: boolean = false;
  enableEncryption: boolean = true;
}

interface SignalMessage {
  channel?: string;
  candidate?: Object;
  requestId?: string;
  status?: string;
  ok?: boolean;
  userId?: string;
  type?: string;
  sessionId?: string;
  deviceId?: string;
  peerDeviceId?: string;
  hostDeviceId?: string;
  hostName?: string;
  hostPublicKey?: string;
  hostChallengeNonce?: string;
  accountAuthenticated?: boolean;
  encryptionRequired?: boolean;
  deviceIdReassigned?: boolean;
  useFallbackSecret?: boolean;
  enableEncryption?: boolean;
  boundAuth?: boolean;
  sameAccountAuthSecret?: string;
  stunHost?: string;
  stunPort?: number;
  cooldownRemainingMs?: number;
  cooldownMs?: number;
  candidates?: Object[];
  audioCandidates?: Object[];
  relayToken?: string;
  relayPath?: string;
  kcpEnabled?: boolean;
  samePublicNetwork?: boolean;
  punchDelayMs?: number;
  code?: string;
  message?: string;
  reason?: string;
  peerOffline?: boolean;
  sessionEndAck?: boolean;
  clientDeviceId?: string;
  clientName?: string;
  clientPublicKey?: string;
  authTag?: string;
  sameAccountVerified?: boolean;
  viewOnlyRequested?: boolean;
  hostVersion?: string;
  viewOnly?: boolean;
  relayOnly?: boolean;
  targetDeviceId?: string;
  appId?: string;
  exePath?: string;
  appName?: string;
}

interface RegisterMessage {
  routeIpv4: string;
  type: string;
  deviceId: string;
  deviceSecret: string;
  fallbackDeviceSecret: string;
  instanceId: string;
  supportsDeviceIdReassign: boolean;
  deviceName: string;
  allowRemote: boolean;
  clientVersion: string;
  osVersion: string;
  ltoken: string;
}

interface AuthUpdateMessage {
  type: string;
  ltoken: string;
}

interface PingMessage {
  routeIpv4?: string;
  type: string;
  clientTs: number;
  sessionIds: string[];
}

interface QuickLaunchStartMessage {
  type: string;
  requestId: string;
  targetDeviceId: string;
  appId: string;
  exePath: string;
  appName: string;
}

interface QuickLaunchCancelMessage {
  type: string;
  requestId: string;
  targetDeviceId: string;
}

interface ConnectRequestMessage {
  routeIpv4: string;
  type: string;
  sessionId: string;
  targetDeviceId: string;
  clientName: string;
  clientPublicKey: string;
  boundAuth: boolean;
  enableEncryption: boolean;
  ltoken: string;
  sameAccountConnect: boolean;
  viewOnly: boolean;
  candidates: Object[];
}

interface ConnectAuthMessage {
  routeIpv4: string;
  type: string;
  sessionId: string;
  targetDeviceId: string;
  authTag: string;
  candidates: Object[];
  audioCandidates: Object[];
  transportCaps: string[];
}

interface ConnectChallengeOutMessage {
  type: string;
  sessionId: string;
  targetClientDeviceId: string;
  hostPublicKey: string;
  hostChallengeNonce: string;
  boundAuth: boolean;
  enableEncryption: boolean;
  webrtcSupported: boolean;
  relayOnly: boolean;
}

interface ConnectAuthVerifiedMessage {
  routeIpv4: string;
  type: string;
  sessionId: string;
  targetClientDeviceId: string;
  hostVersion: string;
  candidates: Object[];
  audioCandidates: Object[];
  transportCaps: string[];
}

interface SessionEndMessage {
  type: string;
  sessionId: string;
  reason: string;
  failed: boolean;
  ack: boolean;
}

interface BridgeCandidatesMessage {
  routeIpv4: string;
  type: string;
  sessionId: string;
  candidates: Object[];
  audioCandidates: Object[];
  transportCaps: string[];
}

interface SessionConfirmMessage {
  type: string;
  sessionId: string;
}

interface HostRejectMessage {
  type: string;
  sessionId: string;
  targetClientDeviceId: string;
  code: string;
  reason: string;
}

const SIGNAL_URL: string = 'wss://api.osmiumremote.org';
const PING_INTERVAL_MS: number = 10000;
const REGISTER_TIMEOUT_MS: number = 5000;
const MAX_RECONNECT_DELAY_MS: number = 15000;

/**
 * WebSocket client for api.osmiumremote.org. Mirrors the Flutter
 * SignalingClient: register this device, keep it alive with a 10s ping and
 * surface the messages the session controller needs.
 */
export class SignalClient {
  private static readonly routeIpv4: RouteIpv4Resolver = new RouteIpv4Resolver();
  private ws: webSocket.WebSocket | null = null;
  private deviceId: string;
  private deviceSecret: string;
  private deviceName: string;
  private ltoken: string;
  private readonly instanceId: string = DeviceIdentity.randomHex(24);
  private running: boolean = false;
  private registered: boolean = false;
  private connecting: boolean = false;
  private registeredLtoken: string = '';
  private reconnectAttempt: number = 0;
  private reconnectDelay: number = 1000;
  private liveSessionId: string = '';
  private supportsSessionEndAck: boolean = false;
  private pendingLaunch: ((reply: SignalMessage | null) => void) | null = null;
  private pendingEnd: SessionEndMessage | null = null;
  private endTimer: number = -1;

  private heartbeatTimer: number = -1;
  private reconnectTimer: number = -1;
  private registerTimer: number = -1;
  private lastPingAt: number = 0;
  private awaitingPong: boolean = false;
  private lastRttMs: number = 0;

  private lastStunHost: string = '';
  private lastStunPort: number = 0;
  private allowRemote: boolean = false;

  onStateChange: ((connected: boolean, text: string) => void) | null = null;
  onRegistered: ((info: RegisteredInfo) => void) | null = null;
  onChallenge: ((info: ConnectChallengeInfo) => void) | null = null;
  onBridgeReady: ((info: BridgeReadyInfo) => void) | null = null;
  onCandidate: ((sessionId: string, candidate: Candidate) => void) | null = null;
  onConnectReject: ((info: ConnectRejectInfo) => void) | null = null;
  onSessionEstablished: ((sessionId: string) => void) | null = null;
  onSessionEnd: ((sessionId: string, reason: string, peerOffline: boolean) => void) | null = null;
  onFatal: ((message: string) => void) | null = null;
  onIncomingConnect: ((info: HostIncomingInfo) => void) | null = null;
  onAccountRevoked: ((userId: string) => void) | null = null;
  onConnectAuth: ((info: ConnectAuthInfo) => void) | null = null;

  constructor(deviceId: string, deviceSecret: string, deviceName: string, ltoken: string) {
    this.deviceId = DeviceIdentity.normalize(deviceId);
    this.deviceSecret = deviceSecret;
    this.deviceName = deviceName;
    this.ltoken = ltoken;
  }

  isRegistered(): boolean {
    return this.registered;
  }

  get stunHost(): string {
    return this.lastStunHost;
  }

  get stunPort(): number {
    return this.lastStunPort;
  }

  setLtoken(ltoken: string): void {
    if (ltoken.length === 0 || ltoken === this.ltoken) {
      return;
    }
    this.ltoken = ltoken;
    if (this.registered) {
      this.registeredLtoken = ltoken;
      this.sendJson(new AuthUpdateMessageWith('auth_update', ltoken));
    }
  }

  /** Advertises this device as a host that accepts incoming sessions. */
  setAllowRemote(value: boolean): void {
    this.allowRemote = value;
  }

  /** Tells the server that this device must not be controlled right now. */
  sendConnectRejectToClient(sessionId: string, targetClientDeviceId: string, code: string,
    reason: string): boolean {
    const message: HostRejectMessage = {
      type: 'connect_reject',
      sessionId: sessionId,
      targetClientDeviceId: targetClientDeviceId,
      code: code,
      reason: reason
    };
    return this.sendJson(message);
  }

  start(): void {
    if (this.running) {
      return;
    }
    this.running = true;
    this.reconnectDelay = 1000;
    this.open();
  }

  stop(): void {
    this.pendingLaunch?.(null);
    this.running = false;
    this.registered = false;
    this.clearTimers();
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    if (this.endTimer !== -1) {
      clearTimeout(this.endTimer);
      this.endTimer = -1;
    }
    this.pendingEnd = null;
    this.liveSessionId = '';
    const ws = this.ws;
    this.ws = null;
    if (ws !== null) {
      try {
        ws.close();
      } catch (e) {
      }
    }
    if (this.onStateChange !== null) {
      this.onStateChange(false, '已断开');
    }
  }

  launchApp(requestId: string, targetDeviceId: string, app: QuickApp): Promise<boolean> {
    if (!this.registered || this.pendingLaunch !== null) return Promise.resolve(false);
    const message: QuickLaunchStartMessage = {
      type: 'quick_launch_start_req', requestId: requestId, targetDeviceId: targetDeviceId,
      appId: app.id, exePath: app.exePath, appName: app.name
    };
    return new Promise<boolean>((resolve) => {
      const timer = setTimeout(() => this.pendingLaunch?.(null), 42000);
      this.pendingLaunch = (reply: SignalMessage | null) => {
        if (reply !== null && (reply.requestId !== requestId || reply.status === 'launching' ||
          (reply.hostDeviceId !== undefined && reply.hostDeviceId !== targetDeviceId))) return;
        this.pendingLaunch = null;
        clearTimeout(timer);
        if (reply === null) {
          const cancel: QuickLaunchCancelMessage = {
            type: 'quick_launch_cancel', requestId: requestId, targetDeviceId: targetDeviceId
          };
          this.sendJson(cancel);
        }
        resolve(reply !== null && reply.hostDeviceId === targetDeviceId && reply.ok === true && reply.status === 'ready');
      };
      if (!this.sendJson(message)) this.pendingLaunch?.(null);
    });
  }

  sendConnectRequest(sessionId: string, targetDeviceId: string, clientPublicKey: string,
    enableEncryption: boolean, sameAccountConnect: boolean, viewOnly: boolean): boolean {
    const message: ConnectRequestMessage = {
      type: 'connect_request',
      routeIpv4: SignalClient.routeIpv4.address(),
      sessionId: sessionId,
      targetDeviceId: DeviceIdentity.normalize(targetDeviceId),
      clientName: this.deviceName,
      clientPublicKey: clientPublicKey,
      boundAuth: true,
      enableEncryption: enableEncryption,
      ltoken: this.ltoken,
      sameAccountConnect: sameAccountConnect,
      viewOnly: viewOnly,
      candidates: []
    };
    return this.sendJson(message);
  }

  /** Registers this device as a host for a controller: host half of the ECDH handshake. */
  sendConnectChallenge(sessionId: string, targetClientDeviceId: string, hostPublicKeyBase64: string,
    hostChallengeNonceBase64: string, enableEncryption: boolean): boolean {
    const message: ConnectChallengeOutMessage = {
      type: 'connect_challenge',
      sessionId: sessionId,
      targetClientDeviceId: DeviceIdentity.normalize(targetClientDeviceId),
      hostPublicKey: hostPublicKeyBase64,
      hostChallengeNonce: hostChallengeNonceBase64,
      boundAuth: true,
      enableEncryption: enableEncryption,
      webrtcSupported: false,
      relayOnly: false
    };
    return this.sendJson(message);
  }

  /** Confirms the access tag and publishes this host's UDP candidates. */
  sendConnectAuthVerified(sessionId: string, targetClientDeviceId: string, hostVersion: string,
    candidates: Object[], audioCandidates: Object[]): boolean {
    const message: ConnectAuthVerifiedMessage = {
      type: 'connect_auth_verified',
      routeIpv4: SignalClient.routeIpv4.address(),
      sessionId: sessionId,
      targetClientDeviceId: DeviceIdentity.normalize(targetClientDeviceId),
      hostVersion: hostVersion,
      candidates: candidates,
      audioCandidates: audioCandidates,
      transportCaps: ['community-relay-v2', 'community-relay-queue', 'chat-v1']
    };
    return this.sendJson(message);
  }

  sendConnectAuth(sessionId: string, targetDeviceId: string, authTagBase64: string,
    candidates: Object[], audioCandidates: Object[]): boolean {
    const message: ConnectAuthMessage = {
      type: 'connect_auth',
      routeIpv4: SignalClient.routeIpv4.address(),
      sessionId: sessionId,
      targetDeviceId: DeviceIdentity.normalize(targetDeviceId),
      authTag: authTagBase64,
      candidates: candidates,
      audioCandidates: audioCandidates,
      transportCaps: ['community-relay-v2', 'community-relay-queue', 'chat-v1']
    };
    return this.sendJson(message);
  }

  sendBridgeCandidates(sessionId: string, candidates: Object[], audioCandidates: Object[]): boolean {
    const message: BridgeCandidatesMessage = {
      type: 'bridge_candidates',
      routeIpv4: SignalClient.routeIpv4.address(),
      sessionId: sessionId,
      candidates: candidates,
      audioCandidates: audioCandidates,
      transportCaps: ['community-relay-v2', 'community-relay-queue', 'chat-v1']
    };
    return this.sendJson(message);
  }

  sendSessionConfirm(sessionId: string): boolean {
    if (sessionId.length === 0 || this.pendingEnd !== null) return false;
    this.liveSessionId = sessionId;
    if (!this.registered) return false;
    const message: SessionConfirmMessage = { type: 'session_confirm', sessionId: sessionId };
    return this.sendJson(message);
  }

  finishSession(sessionId: string, reason: string, failed: boolean): void {
    this.liveSessionId = '';
    this.pendingEnd = { type: 'session_end', sessionId: sessionId, reason: reason, failed: failed, ack: false };
    this.endTimer = setTimeout(() => this.stop(), 20_000);
    this.flushSessionEnd();
  }

  private flushSessionEnd(): void {
    const message = this.pendingEnd;
    const ws = this.ws;
    if (!this.registered || ws === null || message === null) return;
    message.ack = this.supportsSessionEndAck;
    try {
      ws.send(JSON.stringify(message), (err: BusinessError, ok: boolean) => {
        if (this.ws !== ws || this.pendingEnd !== message) return;
        if ((err !== undefined && err !== null && err.code !== 0) || !ok) {
          this.handleLost();
        } else if (!message.ack) {
          this.stop();
        }
      });
    } catch (_) {
      this.handleLost();
    }
  }

  private open(): void {
    if (!this.running || this.connecting) {
      return;
    }
    this.connecting = true;
    SignalClient.routeIpv4.refresh(true);
    this.registered = false;
    this.awaitingPong = false;
    this.clearTimers();
    if (this.onStateChange !== null) {
      this.onStateChange(false, '正在连接信令服务器');
    }

    const ws = webSocket.createWebSocket();
    this.ws = ws;
    ws.on('open', (err: BusinessError, value: Object) => {
      if (!this.running || this.ws !== ws) return;
      if (err !== undefined && err !== null && err.code !== 0) {
        hilog.warn(0x0000, 'OsmiumSignal', 'open error %{public}d', err.code);
        this.handleLost();
        return;
      }
      hilog.info(0x0000, 'OsmiumSignal', 'ws open');
      this.connecting = false;
      this.reconnectAttempt = 0;
      this.registeredLtoken = this.ltoken;
      this.sendRegister();
      this.registerTimer = setTimeout(() => {
        if (!this.registered) {
          this.handleLost();
        }
      }, REGISTER_TIMEOUT_MS);
      this.startHeartbeat();
    });
    ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
      if (this.ws !== ws) return;
      if (err !== undefined && err !== null && err.code !== 0) {
        return;
      }
      if (typeof value === 'string') {
        this.onMessage(value);
      }
    });
    ws.on('close', (err: BusinessError, value: webSocket.CloseResult) => {
      if (this.ws !== ws) return;
      hilog.warn(0x0000, 'OsmiumSignal', 'ws close code=%{public}d reason=%{public}s',
        value === undefined || value === null ? -1 : value.code,
        value === undefined || value === null ? '' : value.reason);
      this.handleLost();
    });
    ws.on('error', (err: BusinessError) => {
      if (this.ws !== ws) return;
      hilog.warn(0x0000, 'OsmiumSignal', 'ws error code=%{public}d msg=%{public}s',
        err === undefined || err === null ? -1 : err.code,
        err === undefined || err === null ? '' : err.message);
      this.handleLost();
    });

    ws.connect(SIGNAL_URL, (err: BusinessError, ok: boolean) => {
      if (this.ws !== ws) return;
      if (err !== undefined && err !== null && err.code !== 0) {
        hilog.warn(0x0000, 'OsmiumSignal', 'connect fail code=%{public}d msg=%{public}s',
          err.code, err.message);
        this.handleLost();
      } else {
        hilog.info(0x0000, 'OsmiumSignal', 'connect ok=%{public}s', String(ok));
      }
    });
  }

  private sendRegister(): void {
    const message: RegisterMessage = {
      type: 'register',
      routeIpv4: SignalClient.routeIpv4.address(),
      deviceId: this.deviceId,
      deviceSecret: this.deviceSecret,
      fallbackDeviceSecret: Store.getString('device_fallback_secret', DeviceIdentity.randomHex(32)),
      instanceId: this.instanceId,
      supportsDeviceIdReassign: true,
      deviceName: this.deviceName,
      allowRemote: this.allowRemote,
      clientVersion: PROTOCOL_VERSION,
      osVersion: DeviceIdentity.osVersion(),
      ltoken: this.ltoken
    };
    // Persist the fallback secret so the server can rotate to it later.
    Store.setString('device_fallback_secret', message.fallbackDeviceSecret);
    this.sendJson(message);
  }

  private startHeartbeat(): void {
    if (this.heartbeatTimer !== -1) {
      clearInterval(this.heartbeatTimer);
    }
    this.heartbeatTimer = setInterval(() => {
      if (!this.running) {
        return;
      }
      if (!this.registered) {
        return;
      }
      if (this.awaitingPong && Date.now() - this.lastPingAt >= 12000) {
        this.handleLost();
        return;
      }
      const now = Date.now();
      this.flushSessionEnd();
      SignalClient.routeIpv4.refresh();
      const message: PingMessage = {
        routeIpv4: SignalClient.routeIpv4.address(),
        type: 'ping', clientTs: now, sessionIds: this.liveSessionId.length > 0 ? [this.liveSessionId] : []
      };
      if (this.sendJson(message)) {
        if (!this.awaitingPong) {
          this.awaitingPong = true;
          this.lastPingAt = now;
        }
      } else {
        this.handleLost();
      }
    }, PING_INTERVAL_MS);
  }

  private sendJson(message: Object): boolean {
    const ws = this.ws;
    if (ws === null) {
      return false;
    }
    try {
      ws.send(JSON.stringify(message), (err: BusinessError, ok: boolean) => {
      });
      return true;
    } catch (e) {
      return false;
    }
  }

  private onMessage(raw: string): void {
    let root: SignalMessage;
    try {
      root = JSON.parse(raw) as SignalMessage;
    } catch (e) {
      return;
    }
    const type = root.type === undefined ? '' : root.type;
    hilog.info(0x0000, 'OsmiumSignal', 'rx type=%{public}s', type);
    if (type === 'connect_challenge') {
      hilog.info(0x0000, 'OsmiumSignal', 'challenge %{public}s', raw);
    }
    if (type === 'error') {
      hilog.warn(0x0000, 'OsmiumSignal', 'server error %{public}s', raw);
    }
    switch (type) {
      case 'pong': {
        this.awaitingPong = false;
        break;
      }
      case 'registered': {
        const info = new RegisteredInfo();
        info.accountAuthenticated = root.accountAuthenticated === true;
        info.encryptionRequired = root.encryptionRequired !== false;
        info.deviceId = root.deviceId === undefined ? this.deviceId : DeviceIdentity.normalize(root.deviceId);
        info.deviceIdReassigned = root.deviceIdReassigned === true;
        info.useFallbackSecret = root.useFallbackSecret === true;
        info.stunHost = root.stunHost === undefined ? '' : root.stunHost;
        info.stunPort = root.stunPort === undefined ? 0 : root.stunPort;
        info.cooldownRemainingMs = root.cooldownRemainingMs === undefined ? 0 : root.cooldownRemainingMs;
        if (info.stunHost.length > 0) {
          this.lastStunHost = info.stunHost;
          this.lastStunPort = info.stunPort;
        }
        if (info.deviceId.length >= 6 && (info.deviceIdReassigned || info.deviceId !== this.deviceId)) {
          const fallback = root.useFallbackSecret === true
            ? Store.getString('device_fallback_secret', '')
            : '';
          this.deviceId = info.deviceId;
          Store.setString('device_id', info.deviceId);
          if (fallback.length >= 16) {
            this.deviceSecret = fallback;
            Store.setString('device_secret', fallback);
          }
        }
        this.registered = true;
        this.supportsSessionEndAck = root.sessionEndAck === true;
        if (this.pendingEnd !== null) {
          this.flushSessionEnd();
          break;
        }
        if (this.liveSessionId.length > 0) {
          const ping: PingMessage = { type: 'ping', clientTs: Date.now(), sessionIds: [this.liveSessionId] };
          this.sendJson(ping);
        }
        this.reconnectAttempt = 0;
        this.reconnectDelay = 1000;
        if (this.registerTimer !== -1) {
          clearTimeout(this.registerTimer);
          this.registerTimer = -1;
        }
        if (this.ltoken !== this.registeredLtoken) {
          this.registeredLtoken = this.ltoken;
          this.sendJson(new AuthUpdateMessageWith('auth_update', this.ltoken));
        }
        if (this.onStateChange !== null) {
          this.onStateChange(true, '信令已连接');
        }
        if (this.onRegistered !== null) {
          this.onRegistered(info);
        }
        break;
      }
      case 'auth_updated': {
        break;
      }
      case 'quick_launch_start_res': {
        this.pendingLaunch?.(root);
        break;
      }
      case 'incoming_connect': {
        const incoming = new HostIncomingInfo();
        incoming.sessionId = root.sessionId === undefined ? '' : root.sessionId;
        incoming.clientDeviceId = root.clientDeviceId === undefined ? '' : root.clientDeviceId;
        incoming.clientName = root.clientName === undefined ? 'Osmium' : root.clientName;
        incoming.clientPublicKey = root.clientPublicKey === undefined ? '' : root.clientPublicKey;
        incoming.sameAccountVerified = root.sameAccountVerified === true;
        incoming.sameAccountAuthSecret =
          root.sameAccountAuthSecret === undefined ? '' : root.sameAccountAuthSecret;
        incoming.viewOnlyRequested = root.viewOnlyRequested === true;
        incoming.enableEncryption = root.enableEncryption !== false;
        if (this.onIncomingConnect !== null) {
          this.onIncomingConnect(incoming);
        }
        break;
      }
      case 'account_revoked': {
        this.onAccountRevoked?.(root.userId ?? '');
        break;
      }
      case 'connect_auth': {
        const info = new ConnectAuthInfo();
        info.sessionId = root.sessionId === undefined ? '' : root.sessionId;
        info.clientDeviceId = root.clientDeviceId === undefined ? '' : root.clientDeviceId;
        info.authTag = root.authTag === undefined ? '' : root.authTag;
        info.boundAuth = root.boundAuth === true;
        hilog.info(0x0000, 'OsmiumSignal', 'connect_auth session=%{public}s bound=%{public}s',
          info.sessionId, String(info.boundAuth));
        if (this.onConnectAuth !== null) {
          this.onConnectAuth(info);
        }
        break;
      }
      case 'connect_challenge': {
        const info = new ConnectChallengeInfo();
        info.sessionId = root.sessionId === undefined ? '' : root.sessionId;
        info.hostDeviceId = root.hostDeviceId === undefined ? '' : root.hostDeviceId;
        info.hostName = root.hostName === undefined ? 'Osmium Host' : root.hostName;
        info.hostPublicKey = root.hostPublicKey === undefined ? '' : root.hostPublicKey;
        info.hostChallengeNonce = root.hostChallengeNonce === undefined ? '' : root.hostChallengeNonce;
        info.enableEncryption = root.enableEncryption !== false;
        info.boundAuth = root.boundAuth === true;
        info.viewOnly = root.viewOnly === true;
        info.relayOnly = root.relayOnly === true;
        info.sameAccountAuthSecret = root.sameAccountAuthSecret === undefined ? '' : root.sameAccountAuthSecret;
        info.stunHost = root.stunHost === undefined || root.stunHost.length === 0 ? this.lastStunHost : root.stunHost;
        info.stunPort = root.stunPort === undefined || root.stunPort === 0 ? this.lastStunPort : root.stunPort;
        if (this.onChallenge !== null) {
          this.onChallenge(info);
        }
        break;
      }
      case 'candidate_trickle': {
        if (root.channel === 'video' && root.sessionId && root.candidate) {
          const items = WireCodec.parseCandidates([root.candidate]);
          if (items.length === 1) this.onCandidate?.(root.sessionId, items[0]);
        }
        break;
      }
      case 'bridge_ready': {
        const info = new BridgeReadyInfo();
        info.sessionId = root.sessionId === undefined ? '' : root.sessionId;
        info.peerDeviceId = root.peerDeviceId === undefined ? '' : root.peerDeviceId;
        info.candidates = root.candidates === undefined ? [] : root.candidates;
        info.audioCandidates = root.audioCandidates === undefined ? [] : root.audioCandidates;
        info.stunHost = root.stunHost === undefined || root.stunHost.length === 0 ? this.lastStunHost : root.stunHost;
        info.stunPort = root.stunPort === undefined || root.stunPort === 0 ? this.lastStunPort : root.stunPort;
        info.relayToken = root.relayToken === undefined ? '' : root.relayToken;
        info.relayPath = root.relayPath === undefined || root.relayPath.length === 0 ? '/relay' : root.relayPath;
        info.kcpEnabled = root.kcpEnabled === true;
        info.samePublicNetwork = root.samePublicNetwork === true;
        info.punchDelayMs = root.punchDelayMs === undefined ? 0 : root.punchDelayMs;
        if (this.onBridgeReady !== null) {
          this.onBridgeReady(info);
        }
        break;
      }
      case 'session_established': {
        const sessionId = root.sessionId === undefined ? '' : root.sessionId;
        if (this.pendingEnd !== null) break;
        this.liveSessionId = sessionId;
        if (this.onSessionEstablished !== null) {
          this.onSessionEstablished(sessionId);
        }
        break;
      }
      case 'session_end': {
        const sessionId = root.sessionId === undefined ? '' : root.sessionId;
        if (this.pendingEnd?.sessionId === sessionId) {
          this.stop();
          break;
        }
        if (this.liveSessionId === sessionId) this.liveSessionId = '';
        const reason = root.reason === undefined ? '' : root.reason;
        if (this.onSessionEnd !== null) {
          this.onSessionEnd(sessionId, reason, root.peerOffline === true);
        }
        break;
      }
      case 'session_end_ack':
        if (this.pendingEnd !== null && this.pendingEnd.sessionId === root.sessionId) this.stop();
        break;
      case 'connect_reject': {
        const info = new ConnectRejectInfo();
        info.sessionId = root.sessionId === undefined ? '' : root.sessionId;
        info.code = root.code === undefined ? '' : root.code.toString();
        info.message = root.message === undefined ? '' : root.message;
        info.cooldownMs = root.cooldownMs === undefined ? 0 : root.cooldownMs;
        if (this.onConnectReject !== null) {
          this.onConnectReject(info);
        }
        break;
      }
      case 'error': {
        if (this.onFatal !== null) {
          this.onFatal(root.message === undefined ? '信令服务器返回错误' : root.message);
        }
        break;
      }
    }
  }

  private handleLost(): void {
    this.connecting = false;
    this.registered = false;
    this.awaitingPong = false;
    this.clearTimers();
    const ws = this.ws;
    this.ws = null;
    if (ws !== null) {
      try {
        ws.close();
      } catch (e) {
      }
    }
    if (!this.running) {
      return;
    }
    if (this.onStateChange !== null) {
      this.onStateChange(false, '信令已断开，正在重连');
    }
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
    }
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      this.reconnectAttempt++;
      this.reconnectDelay = Math.min(MAX_RECONNECT_DELAY_MS, 1000 * Math.pow(2, Math.min(4, this.reconnectAttempt)));
      this.open();
    }, this.reconnectDelay);
  }

  private clearTimers(): void {
    if (this.heartbeatTimer !== -1) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
    if (this.registerTimer !== -1) {
      clearTimeout(this.registerTimer);
      this.registerTimer = -1;
    }
  }
}

/** Tiny helper so auth_update can reuse the interface shape. */
class AuthUpdateMessageWith implements AuthUpdateMessage {
  type: string;
  ltoken: string;

  constructor(type: string, ltoken: string) {
    this.type = type;
    this.ltoken = ltoken;
  }
}
