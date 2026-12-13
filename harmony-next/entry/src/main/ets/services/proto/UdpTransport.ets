import { connection, socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Bytes } from './Bytes';
import { Crypto } from './Crypto';
import { StunIpv4 } from './StunIpv4';
import { isPublicIpv4 } from './RouteIpv4';
import { Candidate, Wire, WireCodec, WireFrame } from './Wire';

export class UdpEndpoint {
  address: string = '';
  port: number = 0;
  family: string = 'IPv4';
}

/**
 * One Osmium UDP transport: binds a local port, punches through NAT and then
 * carries AES-GCM encrypted application packets.
 */
export class UdpTransport {
  private udp: socket.UDPSocket | null = null;
  private codec: WireCodec | null = null;
  private token: Uint8Array = new Uint8Array(16);
  private role: number = Wire.ROLE_CLIENT;
  private sequence: number = 0;
  private localPort: number = 0;
  private binding: Promise<boolean> | null = null;
  private stun: StunIpv4 | null = null;
  private mapped: Candidate | null = null;
  private onMapped: ((candidate: Candidate) => void) | null = null;
  private remote: UdpEndpoint | null = null;
  private candidates: Candidate[] = [];
  private established: boolean = false;
  private closed: boolean = false;
  private punchTimer: number = -1;
  private punchSent: number = 0;
  private nominated: boolean = false;

  private maxRecvSeq: number = 0;
  private recvSeen: Uint8Array = new Uint8Array(64);
  private lossBoundary: number = -1;
  private receivedForLoss: number = 0;

  onFrame: ((frame: WireFrame) => void) | null = null;
  onEstablished: ((endpoint: string) => void) | null = null;
  onError: ((message: string) => void) | null = null;

  bind(): Promise<boolean> {
    if (this.binding === null) this.binding = this.bindSocket();
    return this.binding;
  }

  async prepare(host: string, port: number): Promise<void> {
    try {
      if (!await this.bind() || this.closed || host.length === 0 || host.length > 253 ||
        !Number.isInteger(port) || port < 1024 || port > 65535) return;
      const addresses = await connection.getAddressesByName(host);
      for (let i = 0; i < addresses.length; i++) {
        if (this.closed || this.established) return;
        const address = addresses[i].address;
        if (!isPublicIpv4(address)) continue;
        const probe = new StunIpv4(address, port);
        this.stun = probe;
        this.sendTo(probe.packet, address, port);
        return;
      }
    } catch (_) {}
  }

  private async bindSocket(): Promise<boolean> {
    const udp = socket.constructUDPSocketInstance();
    this.udp = udp;
    udp.on('message', (info: socket.SocketMessageInfo) => {
      this.handleDatagram(new Uint8Array(info.message), info.remoteInfo.address, info.remoteInfo.port);
    });
    udp.on('error', (err: BusinessError) => {
      if (this.onError !== null) {
        this.onError(err.message === undefined ? 'UDP 错误' : err.message);
      }
    });
    try {
      const addr: socket.NetAddress = { address: '0.0.0.0', port: 0, family: 1 };
      await udp.bind(addr);
      const local = await udp.getLocalAddress();
      this.localPort = local.port === undefined ? 0 : local.port;
      return this.localPort > 0;
    } catch (e) {
      const err = e as BusinessError;
      if (this.onError !== null) {
        this.onError(err.message === undefined ? '无法绑定本地 UDP 端口' : err.message);
      }
      return false;
    }
  }

  localCandidates(ip: string, publish: (items: Object[]) => void): Object[] {
    const c = new Candidate();
    c.ip = ip;
    c.port = this.localPort;
    c.type = 'lan4';
    const items: Object[] = [c];
    if (this.mapped !== null) {
      items.push(this.mapped);
    } else {
      this.onMapped = (mapped: Candidate) => {
        items.push(mapped);
        publish(items);
      };
    }
    return items;
  }

  /** `Wire.ROLE_CLIENT` (default) or `Wire.ROLE_HOST`. Must precede setKeys(). */
  setRole(role: number): void {
    if (this.codec !== null) {
      return;
    }
    this.role = role;
  }

  roleValue(): number {
    return this.role;
  }

  /** Must be called after the ECDH key exchange, before connect_auth. */
  setKeys(aesKey32: Uint8Array, sessionToken: Uint8Array, noncePrefix: Uint8Array): void {
    this.token = sessionToken;
    const c2h = Crypto.deriveDirectionalSubkey(aesKey32, 'OSM1-C2H-AES256-GCM');
    const h2c = Crypto.deriveDirectionalSubkey(aesKey32, 'OSM1-H2C-AES256-GCM');
    if (this.role === Wire.ROLE_HOST) {
      this.codec = new WireCodec(h2c, c2h, noncePrefix, this.role);
    } else {
      this.codec = new WireCodec(c2h, h2c, noncePrefix, this.role);
    }
  }

  setRemoteCandidates(candidates: Candidate[]): void {
    this.candidates = candidates;
  }

  addRemoteCandidate(candidate: Candidate): void {
    if (this.closed || this.established || this.candidates.length >= 24 ||
      candidate.type !== 'srflx' || !isPublicIpv4(candidate.ip) ||
      !Number.isInteger(candidate.port) || candidate.port < 1 || candidate.port > 65535) return;
    if (!this.candidates.some((c: Candidate): boolean => c.ip === candidate.ip && c.port === candidate.port)) {
      this.candidates.push(candidate);
    }
  }

  isEstablished(): boolean {
    return this.established;
  }

  remoteDebug(): string {
    const r = this.remote;
    return r === null ? 'none' : (r.address + ':' + r.port.toString());
  }

  /** Sends Punch to every candidate until an ack arrives. */
  punch(): void {
    if (this.udp === null || this.closed) {
      return;
    }
    this.punchSent = 0;
    this.stopPunchTimer();
    this.punchTimer = setInterval(() => {
      if (this.closed || this.established) {
        this.stopPunchTimer();
        return;
      }
      this.punchSent++;
      if (this.punchSent > 40) {
        this.stopPunchTimer();
        if (this.onError !== null) {
          this.onError('UDP 打洞超时');
        }
        return;
      }
      const packet = WireCodec.buildPunch(this.role, this.token, false, false);
      const lanFirst = this.punchSent <= 2 && this.candidates.some((item: Candidate): boolean => item.type === 'lan4');
      for (let i = 0; i < this.candidates.length; i++) {
        const c = this.candidates[i];
        if (lanFirst && c.type === 'srflx') continue;
        if (c.type === 'srflx' || c.type === 'lan4' || c.type === 'vpn4' || c.type === 'loopback') {
          this.sendTo(packet, c.ip, c.port);
        }
      }
    }, 100);
  }

  sendApp(payload: Uint8Array): boolean {
    const codec = this.codec;
    const remote = this.remote;
    if (codec === null || remote === null || this.closed) {
      return false;
    }
    this.sequence++;
    const datagram = codec.encode(this.sequence, Wire.MSG_ENCRYPTED, payload);
    this.sendTo(datagram, remote.address, remote.port);
    return true;
  }

  private sendTo(data: Uint8Array, address: string, port: number): void {
    const udp = this.udp;
    if (udp === null || this.closed) {
      return;
    }
    const options: socket.UDPSendOptions = {
      data: data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength),
      address: { address: address, port: port, family: 1 }
    };
    try {
      udp.send(options, (err: BusinessError, ok: void) => {
      });
    } catch (e) {
    }
  }

  private handleDatagram(data: Uint8Array, fromAddress: string, fromPort: number): void {
    if (this.closed) {
      return;
    }
    if (this.stun !== null && fromAddress === this.stun.address && fromPort === this.stun.port) {
      const mapped = this.stun.read(data, fromAddress, fromPort);
      if (mapped !== null && !this.established) {
        this.mapped = mapped;
        this.stun = null;
        this.onMapped?.(mapped);
        this.onMapped = null;
      }
      return;
    }
    if (this.codec === null) return;
    const punch = WireCodec.parsePunch(data, this.token);
    if (punch !== null) {
      if (this.established && this.remote !== null && !isPublicIpv4(this.remote.address) &&
        isPublicIpv4(fromAddress)) return;
      if (punch.role === this.role) {
        return;
      }
      const nominate = (punch.payload.length > 0) && ((punch.payload[0] & 0x01) !== 0);
      if (punch.msgType === Wire.MSG_PUNCH) {
        // Peer reached us first: acknowledge, and nominate once we know it.
        const ack = WireCodec.buildPunch(this.role, this.token, this.established, true);
        this.sendTo(ack, fromAddress, fromPort);
        this.adoptPeer(fromAddress, fromPort);
        if (!this.established) {
          this.markEstablished();
          const nom = WireCodec.buildPunch(this.role, this.token, true, true);
          this.sendTo(nom, fromAddress, fromPort);
        }
      } else {
        this.adoptPeer(fromAddress, fromPort);
        if (nominate && !this.nominated) {
          this.nominated = true;
          this.markEstablished();
        } else if (!this.established) {
          // First ack: nominate this path and consider it usable immediately.
          this.markEstablished();
          const nom = WireCodec.buildPunch(this.role, this.token, true, true);
          this.sendTo(nom, fromAddress, fromPort);
        }
      }
      return;
    }

    const codec = this.codec;
    if (codec === null) {
      return;
    }
    const frame = codec.decode(data);
    if (frame === null) {
      return;
    }
    if (this.established && this.remote !== null &&
      (this.remote.address !== fromAddress || this.remote.port !== fromPort)) {
      // The host may legitimately answer from the nominated candidate; adopt it.
      this.remote.address = fromAddress;
      this.remote.port = fromPort;
    }
    if (!this.acceptSequence(frame.sequence)) {
      return;
    }
    if (this.lossBoundary < 0) this.lossBoundary = frame.sequence - 1;
    if (frame.sequence > this.lossBoundary) this.receivedForLoss++;
    if (this.onFrame !== null) {
      this.onFrame(frame);
    }
  }

  sampleLossPermille(): number {
    const grace = 16;
    const boundary = this.maxRecvSeq - grace;
    const expected = boundary - this.lossBoundary;
    if (this.lossBoundary < 0 || expected < 32) return 0;
    let pending = 0;
    for (let i = 0; i < grace; i++) pending += this.recvSeen[i];
    const received = this.receivedForLoss - pending;
    this.receivedForLoss = pending;
    this.lossBoundary = boundary;
    if (expected > 65536) return 0;
    return Math.ceil(Math.max(0, expected - received) * 1000 / expected);
  }

  private adoptPeer(address: string, port: number): void {
    if (this.remote === null) {
      this.remote = new UdpEndpoint();
    }
    this.remote.address = address;
    this.remote.port = port;
    this.remote.family = 'IPv4';
  }

  private markEstablished(): void {
    if (this.established) {
      return;
    }
    this.established = true;
    this.stopPunchTimer();
    if (this.onEstablished !== null && this.remote !== null) {
      this.onEstablished(this.remote.address + ':' + this.remote.port.toString());
    }
  }

  /** 64-packet sliding replay window, mirrors OsmiumTransport. */
  private acceptSequence(seq: number): boolean {
    if (seq === 0) {
      return false;
    }
    if (this.maxRecvSeq === 0) {
      this.maxRecvSeq = seq;
      this.recvSeen.fill(0);
      this.recvSeen[0] = 1;
      return true;
    }
    if (seq > this.maxRecvSeq) {
      const adv = seq - this.maxRecvSeq;
      if (adv >= 64) {
        this.recvSeen.fill(0);
      } else {
        this.recvSeen.copyWithin(adv, 0, 64 - adv);
        this.recvSeen.fill(0, 0, adv);
      }
      this.recvSeen[0] = 1;
      this.maxRecvSeq = seq;
      return true;
    }
    const diff = this.maxRecvSeq - seq;
    if (diff >= 64) {
      return false;
    }
    if (this.recvSeen[diff] === 1) {
      return false;
    }
    this.recvSeen[diff] = 1;
    return true;
  }

  private stopPunchTimer(): void {
    if (this.punchTimer !== -1) {
      clearInterval(this.punchTimer);
      this.punchTimer = -1;
    }
  }

  close(): void {
    this.closed = true;
    this.stun = null;
    this.onMapped = null;
    this.established = false;
    this.stopPunchTimer();
    const udp = this.udp;
    this.udp = null;
    if (udp !== null) {
      try {
        udp.off('message');
      } catch (e) {
      }
      try {
        udp.close();
      } catch (e) {
      }
    }
  }
}
