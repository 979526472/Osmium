import { Bytes } from './Bytes';
import { Crypto } from './Crypto';

/** Wire-level constants mirrored from OsmiumProtocol.h. */
export class Wire {
  static readonly MAGIC_0: number = 0x4f; // O
  static readonly MAGIC_1: number = 0x53; // S
  static readonly MAGIC_2: number = 0x4d; // M
  static readonly MAGIC_3: number = 0x31; // 1
  static readonly VERSION: number = 2;

  static readonly MSG_PUNCH: number = 0x06;
  static readonly MSG_PUNCH_ACK: number = 0x07;
  static readonly MSG_ENCRYPTED: number = 0x10;
  static readonly MSG_PLAIN: number = 0x11;

  static readonly ROLE_CLIENT: number = 1;
  static readonly ROLE_HOST: number = 2;

  static readonly HEADER_SIZE: number = 40;
  static readonly AAD_SIZE: number = 12;
  static readonly TAG_SIZE: number = 16;
  static readonly PUNCH_SIZE: number = 24;

  static readonly APP_AUTH_REQUEST: number = 0x10;
  static readonly APP_AUTH_RESPONSE: number = 0x11;
  static readonly APP_PING: number = 0x12;
  static readonly APP_AUDIO_FRAME: number = 0x22;
  static readonly APP_AUDIO_PING: number = 0x24;
  static readonly APP_AUDIO_CONTROL: number = 0x26;
  static readonly APP_PONG: number = 0x13;
  static readonly APP_DISCONNECT: number = 0x14;
  static readonly APP_VIDEO_CHUNK: number = 0x20;
  static readonly APP_VIDEO_IDR_REQUEST: number = 0x21;
  static readonly APP_VIDEO_KEY_CHUNK_NACK: number = 0x27;
  static readonly APP_VIDEO_FEC: number = 0x28;
  static readonly APP_INPUT_KEY: number = 0x30;
  static readonly APP_INPUT_MOUSE_MOVE: number = 0x31;
  static readonly APP_INPUT_MOUSE_BUTTON: number = 0x32;
  static readonly APP_INPUT_MOUSE_WHEEL: number = 0x33;
  static readonly APP_INPUT_UNICODE_TEXT: number = 0x34;
  static readonly APP_INPUT_TOUCH: number = 0x37;
  static readonly APP_CONTROL_VIDEO_PARAMS: number = 0x39;
  static readonly APP_HOST_CURSOR_SHAPE: number = 0x42;
  static readonly APP_HOST_STATUS_JSON: number = 0x3F;

  static readonly CAP_VIDEO_FEC: number = 0x80;
  static readonly CAP_INPUT_STATE_SYNC: number = 0x40;
  static readonly CAP_P2P_UPGRADE: number = 0x20;
  static readonly CAP_GAMEPAD_RUMBLE: number = 0x10;
  static readonly CAP_ADAPTIVE_ROUTE: number = 0x08;
}

/** Parsed encrypted frame. */
export class WireFrame {
  msgType: number = 0;
  sequence: number = 0;
  role: number = 0;
  payload: Uint8Array = new Uint8Array(0);

  constructor(msgType: number, sequence: number, role: number, payload: Uint8Array) {
    this.msgType = msgType;
    this.sequence = sequence;
    this.role = role;
    this.payload = payload;
  }
}

export class Candidate {
  ip: string = '';
  port: number = 0;
  type: string = 'lan4';
}

interface CandidateJson {
  ip?: string;
  port?: number;
  type?: string;
}

export class VideoChunkInfo {
  frameId: number = 0;
  chunkIndex: number = 0;
  totalChunks: number = 0;
  codecId: number = 0;
  isKeyFrame: boolean = false;
  width: number = 0;
  height: number = 0;
  colorFlags: number = 0;
  captureTimeUs: number = 0;
  payload: Uint8Array = new Uint8Array(0);
}

export class AuthResponseInfo {
  accepted: boolean = false;
  errorCode: number = 0;
  message: string = '';
}

export interface HostFpsLimit {
  requested: number;
  max: number;
}

interface HostStatusJson {
  windowsFpsLimit?: HostFpsLimit;
}

export class InputTouchPoint {
  id: number = 0;
  phase: number = 0;
  x: number = 0;
  y: number = 0;
}

/** Decoded controller → host input packets. */
export class MouseMoveInfo {
  absolute: boolean = false;
  x: number = 0;
  y: number = 0;
}

export class MouseButtonInfo {
  button: number = 0;
  down: boolean = false;
}

export class MouseWheelInfo {
  deltaX: number = 0;
  deltaY: number = 0;
}

export class KeyInputInfo {
  vk: number = 0;
  scan: number = 0;
  down: boolean = false;
  extended: boolean = false;
}

export class TouchInputInfo {
  seq: number = 0;
  contacts: InputTouchPoint[] = [];
}

export class PingInfo {
  timestampUs: number = 0;
}

/**
 * Builds and parses Osmium UDP datagrams. Frames use AES-256-GCM with the
 * per-direction subkey and the 12-byte header prefix as AAD.
 */
export class WireCodec {
  private encryptKey: Uint8Array;
  private decryptKey: Uint8Array;
  private noncePrefix: Uint8Array;
  private role: number;

  /** noncePrefix is random per transport; role is our peer role. */
  constructor(encryptKey: Uint8Array, decryptKey: Uint8Array,
    noncePrefix: Uint8Array, role: number) {
    this.encryptKey = encryptKey;
    this.decryptKey = decryptKey;
    this.noncePrefix = noncePrefix;
    this.role = role;
  }

  private nonceFor(sequence: number): Uint8Array {
    const nonce = new Uint8Array(12);
    nonce.set(this.noncePrefix.subarray(0, 4), 0);
    nonce[4] = this.role;
    // Low 7 bytes of the 64-bit sequence, little endian.
    let rest = sequence;
    for (let i = 0; i < 7; i++) {
      nonce[5 + i] = rest % 256;
      rest = Math.floor(rest / 256);
    }
    return nonce;
  }

  /** Returns the full datagram: 40-byte header + ciphertext. */
  encode(sequence: number, msgType: number, appPayload: Uint8Array): Uint8Array {
    const header = new Uint8Array(Wire.HEADER_SIZE);
    header[0] = Wire.MAGIC_0;
    header[1] = Wire.MAGIC_1;
    header[2] = Wire.MAGIC_2;
    header[3] = Wire.MAGIC_3;
    header[4] = Wire.VERSION;
    header[5] = msgType;
    const high = Math.floor(sequence / 0x100000000) & 0xffff;
    header[6] = high & 0xff;
    header[7] = (high >> 8) & 0xff;
    const low = sequence % 0x100000000;
    header[8] = low & 0xff;
    header[9] = (low >>> 8) & 0xff;
    header[10] = (low >>> 16) & 0xff;
    header[11] = (low >>> 24) & 0xff;
    const nonce = this.nonceFor(sequence);
    header.set(nonce, 12);

    const aad = header.subarray(0, Wire.AAD_SIZE);
    const result = Crypto.aesGcmEncrypt(this.encryptKey, nonce, aad, appPayload);
    header.set(result.tag, 24);
    return Bytes.concat([header, result.cipher]);
  }

  /** Returns null when the datagram is not a valid frame for this transport. */
  decode(datagram: Uint8Array): WireFrame | null {
    if (datagram.length < Wire.HEADER_SIZE) {
      return null;
    }
    if (datagram[0] !== Wire.MAGIC_0 || datagram[1] !== Wire.MAGIC_1 ||
      datagram[2] !== Wire.MAGIC_2 || datagram[3] !== Wire.MAGIC_3 ||
      datagram[4] !== Wire.VERSION) {
      return null;
    }
    const msgType = datagram[5];
    if (msgType !== Wire.MSG_ENCRYPTED && msgType !== Wire.MSG_PLAIN) {
      return null;
    }
    const role = datagram[16];
    if (role === this.role) {
      return null;
    }
    const high = (datagram[6] & 0xff) | ((datagram[7] & 0xff) << 8);
    const low = Bytes.readU32le(datagram, 8);
    const sequence = high * 0x100000000 + low;
    const nonce = datagram.subarray(12, 24);
    const tag = datagram.subarray(24, 40);
    const cipher = datagram.subarray(40);
    try {
      const payload = Crypto.aesGcmDecrypt(this.decryptKey, nonce,
        datagram.subarray(0, Wire.AAD_SIZE), cipher, tag);
      return new WireFrame(msgType, sequence, role, payload);
    } catch (e) {
      return null;
    }
  }

  static buildPunch(role: number, sessionToken: Uint8Array, nominate: boolean,
    isAck: boolean): Uint8Array {
    const out = new Uint8Array(Wire.PUNCH_SIZE);
    out[0] = Wire.MAGIC_0;
    out[1] = Wire.MAGIC_1;
    out[2] = Wire.MAGIC_2;
    out[3] = Wire.MAGIC_3;
    out[4] = Wire.VERSION;
    out[5] = isAck ? Wire.MSG_PUNCH_ACK : Wire.MSG_PUNCH;
    out[6] = role;
    out[7] = nominate ? 0x01 : 0x00;
    out.set(sessionToken.subarray(0, 16), 8);
    return out;
  }

  /** Returns null if this is not a punch packet for the given token. */
  static parsePunch(data: Uint8Array, sessionToken: Uint8Array): WireFrame | null {
    if (data.length < Wire.PUNCH_SIZE ||
      data[0] !== Wire.MAGIC_0 || data[1] !== Wire.MAGIC_1 ||
      data[2] !== Wire.MAGIC_2 || data[3] !== Wire.MAGIC_3 || data[4] !== Wire.VERSION) {
      return null;
    }
    const type = data[5];
    if (type !== Wire.MSG_PUNCH && type !== Wire.MSG_PUNCH_ACK) {
      return null;
    }
    for (let i = 0; i < 16; i++) {
      if (data[8 + i] !== sessionToken[i]) {
        return null;
      }
    }
    return new WireFrame(type, 0, data[6], data.subarray(7, 8));
  }

  static appHeader(type: number, flags: number): Uint8Array {
    const out = new Uint8Array(4);
    out[0] = type;
    out[1] = flags;
    out[2] = 0;
    out[3] = 0;
    return out;
  }

  static buildAuthRequest(authTag: Uint8Array, width: number, height: number, fps: number,
    bitrateKbps: number, codecPreference: number, enableHdr: boolean, caps: number): Uint8Array {
    return Bytes.concat([
      WireCodec.appHeader(Wire.APP_AUTH_REQUEST, caps),
      authTag,
      Bytes.i32le(width),
      Bytes.i32le(height),
      Bytes.i32le(fps),
      Bytes.i32le(bitrateKbps),
      Bytes.i32le(codecPreference),
      Bytes.i32le(enableHdr ? 1 : 0)
    ]);
  }

  static buildVideoParams(width: number, height: number, fps: number, bitrateKbps: number): Uint8Array {
    return Bytes.concat([
      WireCodec.appHeader(Wire.APP_CONTROL_VIDEO_PARAMS, 0),
      Bytes.i32le(width), Bytes.i32le(height), Bytes.i32le(fps),
      Bytes.i32le(bitrateKbps), Bytes.i32le(0), Bytes.i32le(0)
    ]);
  }

  static buildPing(timestampUs: number, rttMs: number, lossPermille: number): Uint8Array {
    const lossSteps = Math.min(63, Math.max(0, Math.ceil(lossPermille / 2)));
    const flags = rttMs > 0 || lossSteps > 0 ? 0x80 | (lossSteps << 1) : 0;
    const header = WireCodec.appHeader(Wire.APP_PING, flags);
    header.set(Bytes.u16le(Math.min(65535, Math.max(0, Math.round(rttMs)))), 2);
    return Bytes.concat([header, Bytes.u64le(timestampUs), Bytes.u64le(0)]);
  }

  static buildIdrRequest(): Uint8Array {
    return WireCodec.appHeader(Wire.APP_VIDEO_IDR_REQUEST, 0);
  }

  /**
   * Asks the host to retransmit missing chunks of a key frame. The host keeps
   * the most recent key frame for a short window, so this must be sent soon
   * after the key frame starts arriving.
   */
  static buildKeyChunkNack(frameId: number, totalChunks: number, missing: number[]): Uint8Array {
    const count = Math.min(missing.length, 64);
    const out = new Uint8Array(12 + count * 2);
    out.set(WireCodec.appHeader(Wire.APP_VIDEO_KEY_CHUNK_NACK, 0), 0);
    out.set(Bytes.u32le(frameId), 4);
    out.set(Bytes.u16le(totalChunks), 8);
    out.set(Bytes.u16le(count), 10);
    for (let i = 0; i < count; i++) {
      out[12 + i * 2] = missing[i] & 0xff;
      out[13 + i * 2] = (missing[i] >> 8) & 0xff;
    }
    return out;
  }

  static buildDisconnect(): Uint8Array {
    return WireCodec.appHeader(Wire.APP_DISCONNECT, 0);
  }

  static buildVideoIdrRequest(): Uint8Array {
    return WireCodec.appHeader(Wire.APP_VIDEO_IDR_REQUEST, 0);
  }

  static buildKey(vk: number, scan: number, down: boolean, extended: boolean): Uint8Array {
    const b = new Uint8Array(12);
    b.set(WireCodec.appHeader(Wire.APP_INPUT_KEY, 0), 0);
    b[4] = vk & 0xff;
    b[5] = (vk >> 8) & 0xff;
    b[6] = scan & 0xff;
    b[7] = (scan >> 8) & 0xff;
    b[8] = down ? 1 : 0;
    b[9] = extended ? 1 : 0;
    return b;
  }

  static buildMouseMove(absolute: boolean, x: number, y: number): Uint8Array {
    return Bytes.concat([
      WireCodec.appHeader(Wire.APP_INPUT_MOUSE_MOVE, 0),
      new Uint8Array([absolute ? 1 : 0, 0, 0, 0]),
      Bytes.f32le(x),
      Bytes.f32le(y)
    ]);
  }

  static buildMouseButton(button: number, down: boolean): Uint8Array {
    return Bytes.concat([
      WireCodec.appHeader(Wire.APP_INPUT_MOUSE_BUTTON, 0),
      new Uint8Array([button & 0xff, down ? 1 : 0, 0, 0])
    ]);
  }

  static buildMouseWheel(dx: number, dy: number): Uint8Array {
    const b = new Uint8Array(8);
    b.set(WireCodec.appHeader(Wire.APP_INPUT_MOUSE_WHEEL, 0), 0);
    const vx = dx & 0xffff;
    const vy = dy & 0xffff;
    b[4] = vx & 0xff;
    b[5] = (vx >> 8) & 0xff;
    b[6] = vy & 0xff;
    b[7] = (vy >> 8) & 0xff;
    return b;
  }

  static buildUnicodeText(text: string): Uint8Array {
    const encoded = Bytes.utf8(text);
    return Bytes.concat([WireCodec.appHeader(Wire.APP_INPUT_UNICODE_TEXT, 0), encoded]);
  }

  static buildTouch(points: InputTouchPoint[], seq: number): Uint8Array {
    const contacts = new Uint8Array(10 * 10);
    const count = Math.min(points.length, 10);
    for (let i = 0; i < count; i++) {
      const p = points[i];
      const off = i * 10;
      contacts[off] = p.id & 0xff;
      contacts[off + 1] = p.phase & 0xff;
      contacts[off + 2] = 0;
      contacts[off + 3] = 0;
      contacts.set(Bytes.f32le(p.x), off + 4);
      contacts.set(Bytes.f32le(p.y), off + 8);
    }
    const head = new Uint8Array(8);
    head.set(WireCodec.appHeader(Wire.APP_INPUT_TOUCH, 0), 0);
    head[4] = count;
    head[5] = 0;
    head[6] = seq & 0xff;
    head[7] = (seq >> 8) & 0xff;
    return Bytes.concat([head, contacts]);
  }

  /** Host → controller answer to APP_AUTH_REQUEST (108 bytes). */
  static buildAuthResponse(accepted: boolean, errorCode: number, message: string, caps: number): Uint8Array {
    const text = new Uint8Array(96);
    const encoded = Bytes.utf8(message);
    const n = Math.min(encoded.length, 95);
    text.set(encoded.subarray(0, n), 0);
    return Bytes.concat([
      WireCodec.appHeader(Wire.APP_AUTH_RESPONSE, caps),
      Bytes.i32le(accepted ? 1 : 0),
      Bytes.i32le(errorCode),
      text
    ]);
  }

  /** Host → controller ping echo (echoTimestampUs is the controller's value). */
  static buildPong(timestampUs: number, hostTimeUs: number): Uint8Array {
    return Bytes.concat([
      WireCodec.appHeader(Wire.APP_PONG, 0),
      Bytes.u64le(timestampUs),
      Bytes.u64le(hostTimeUs)
    ]);
  }

  /**
   * One slice of an encoded Annex-B access unit. Frame ids wrap at 32 bits;
   * the controller reorders and de-duplicates by chunkIndex.
   */
  static buildVideoChunk(frameId: number, chunkIndex: number, totalChunks: number, codecId: number,
    isKey: boolean, width: number, height: number, captureTimeUs: number,
    payload: Uint8Array): Uint8Array {
    const head = new Uint8Array(28);
    head.set(WireCodec.appHeader(Wire.APP_VIDEO_CHUNK, 0), 0);
    head.set(Bytes.u32le(frameId), 4);
    head.set(Bytes.u16le(chunkIndex), 8);
    head.set(Bytes.u16le(totalChunks), 10);
    head[12] = codecId & 0xff;
    head[13] = isKey ? 1 : 0;
    head.set(Bytes.u16le(width), 14);
    head.set(Bytes.u16le(height), 16);
    head[18] = 0;
    head[19] = 0;
    head.set(Bytes.u64le(captureTimeUs), 20);
    return Bytes.concat([head, payload]);
  }

  static parseMouseMove(payload: Uint8Array): MouseMoveInfo | null {
    if (payload.length < 16) return null;
    const info = new MouseMoveInfo();
    info.absolute = payload[4] !== 0;
    info.x = Bytes.readF32le(payload, 8);
    info.y = Bytes.readF32le(payload, 12);
    return info;
  }

  static parseMouseButton(payload: Uint8Array): MouseButtonInfo | null {
    if (payload.length < 8) return null;
    const info = new MouseButtonInfo();
    info.button = payload[4];
    info.down = payload[5] !== 0;
    return info;
  }

  static parseMouseWheel(payload: Uint8Array): MouseWheelInfo | null {
    if (payload.length < 8) return null;
    const info = new MouseWheelInfo();
    const x = Bytes.readU16le(payload, 4);
    const y = Bytes.readU16le(payload, 6);
    info.deltaX = x > 0x7fff ? x - 0x10000 : x;
    info.deltaY = y > 0x7fff ? y - 0x10000 : y;
    return info;
  }

  static parseKey(payload: Uint8Array): KeyInputInfo | null {
    if (payload.length < 12) return null;
    const info = new KeyInputInfo();
    info.vk = Bytes.readU16le(payload, 4);
    info.scan = Bytes.readU16le(payload, 6);
    info.down = payload[8] !== 0;
    info.extended = payload[9] !== 0;
    return info;
  }

  static parseTouch(payload: Uint8Array): TouchInputInfo | null {
    if (payload.length < 8) return null;
    const info = new TouchInputInfo();
    const count = Math.min(payload[4], 10);
    info.seq = Bytes.readU16le(payload, 6);
    if (payload.length < 8 + count * 10) return null;
    for (let i = 0; i < count; i++) {
      const off = 8 + i * 10;
      const p = new InputTouchPoint();
      p.id = payload[off];
      p.phase = payload[off + 1];
      p.x = Bytes.readF32le(payload, off + 4);
      p.y = Bytes.readF32le(payload, off + 8);
      info.contacts.push(p);
    }
    return info;
  }

  static parsePing(payload: Uint8Array): PingInfo | null {
    if (payload.length < 12) return null;
    const info = new PingInfo();
    info.timestampUs = Bytes.readU64le(payload, 4);
    return info;
  }

  static parseWindowsFpsLimit(payload: Uint8Array): HostFpsLimit | null {
    if (payload.length <= 4) return null;
    try {
      const status = JSON.parse(Bytes.utf8Text(payload.subarray(4))) as HostStatusJson | null;
      const limit = status?.windowsFpsLimit;
      if (limit == null || !Number.isInteger(limit.requested) || !Number.isInteger(limit.max) ||
        limit.max <= 0 || limit.requested <= limit.max) {
        return null;
      }
      return limit;
    } catch (e) {
      return null;
    }
  }

  static parseVideoChunk(payload: Uint8Array): VideoChunkInfo | null {
    if (payload.length < 28) {
      return null;
    }
    const info = new VideoChunkInfo();
    info.frameId = Bytes.readU32le(payload, 4);
    info.chunkIndex = Bytes.readU16le(payload, 8);
    info.totalChunks = Bytes.readU16le(payload, 10);
    info.codecId = payload[12];
    info.isKeyFrame = payload[13] !== 0;
    info.width = Bytes.readU16le(payload, 14);
    info.height = Bytes.readU16le(payload, 16);
    info.colorFlags = payload[18];
    info.captureTimeUs = Bytes.readU64le(payload, 20);
    info.payload = payload.subarray(28);
    return info;
  }

  static parseAuthResponse(payload: Uint8Array): AuthResponseInfo | null {
    if (payload.length < 12) {
      return null;
    }
    const info = new AuthResponseInfo();
    info.accepted = Bytes.readI32le(payload, 4) !== 0;
    info.errorCode = Bytes.readI32le(payload, 8);
    if (payload.length > 12) {
      info.message = Bytes.readCString(payload, 12, payload.length - 12);
    }
    return info;
  }

  static parseCandidates(list: Object[]): Candidate[] {
    const out: Candidate[] = [];
    for (let i = 0; i < list.length; i++) {
      const raw = list[i] as CandidateJson;
      if (raw === null || raw === undefined) {
        continue;
      }
      const ip = raw.ip === undefined ? '' : raw.ip;
      const port = raw.port === undefined ? 0 : raw.port;
      if (ip.length === 0 || port <= 0 || port > 65535) {
        continue;
      }
      const item = new Candidate();
      item.ip = ip;
      item.port = port;
      item.type = raw.type === undefined ? 'lan4' : raw.type;
      out.push(item);
    }
    return out;
  }

  static namesAscii(name: string): Uint8Array {
    return Bytes.utf8(name);
  }
}
