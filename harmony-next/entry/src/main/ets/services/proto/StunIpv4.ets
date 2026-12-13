import { Crypto } from './Crypto';
import { isPublicIpv4 } from './RouteIpv4';
import { Candidate } from './Wire';

const STUN_COOKIE: number = 0x2112a442;

export class StunIpv4 {
  readonly address: string;
  readonly port: number;
  readonly packet: Uint8Array = new Uint8Array(20);
  private readonly expires: number = Date.now() + 2500;

  constructor(address: string, port: number) {
    this.address = address;
    this.port = port;
    const view = new DataView(this.packet.buffer);
    view.setUint16(0, 1);
    view.setUint32(4, STUN_COOKIE);
    this.packet.set(Crypto.randomBytes(12), 8);
  }

  read(data: Uint8Array, address: string, port: number): Candidate | null {
    if (address !== this.address || port !== this.port || Date.now() > this.expires ||
      data.length < 32 || data.length > 2048) return null;
    const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
    if (view.getUint16(0) !== 0x0101 || view.getUint16(2) + 20 !== data.length ||
      view.getUint32(4) !== STUN_COOKIE) return null;
    for (let i = 8; i < 20; i++) {
      if (data[i] !== this.packet[i]) return null;
    }
    let offset = 20;
    while (offset + 4 <= data.length) {
      const kind = view.getUint16(offset);
      const size = view.getUint16(offset + 2);
      offset += 4;
      if (offset + size > data.length) return null;
      if ((kind === 0x0020 || kind === 1) && size === 8 && data[offset + 1] === 1) {
        const mask = kind === 0x0020 ? STUN_COOKIE : 0;
        const mapped = new Candidate();
        mapped.port = view.getUint16(offset + 2) ^ (mask >>> 16);
        const ip = view.getUint32(offset + 4) ^ mask;
        mapped.ip = [ip >>> 24, (ip >>> 16) & 255, (ip >>> 8) & 255, ip & 255].join('.');
        mapped.type = 'srflx';
        return mapped.port > 0 && isPublicIpv4(mapped.ip) ? mapped : null;
      }
      offset += (size + 3) & ~3;
    }
    return null;
  }
}
