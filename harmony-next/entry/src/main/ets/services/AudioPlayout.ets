import { audio } from '@kit.AudioKit';
import codec from 'libosmiumaudio.so';
import { Bytes } from './proto/Bytes';
import { Wire } from './proto/Wire';

class AudioSlot {
  readonly data: ArrayBuffer;
  readonly frames: number;
  readonly flags: number;
  readonly redundant: boolean;

  constructor(data: Uint8Array, frames: number, flags: number, redundant: boolean) {
    this.data = new ArrayBuffer(data.byteLength);
    new Uint8Array(this.data).set(data);
    this.frames = frames;
    this.flags = flags;
    this.redundant = redundant;
  }
}

export class AudioPlayout {
  private readonly slots: Map<number, AudioSlot> = new Map<number, AudioSlot>();
  private decoder: Object | null = null;
  private renderer: audio.AudioRenderer | null = null;
  private starting: boolean = false;
  private failed: boolean = false;
  private disposed: boolean = false;
  private enabled: boolean = true;
  private expected: number = 0;
  private active: boolean = false;
  private primed: boolean = false;
  private chunk: Uint8Array = new Uint8Array(0);
  private offset: number = 0;
  private lastCapture: number = 0;
  private lastArrival: number = 0;
  private jitterUs: number = 0;
  private peakUs: number = 0;
  private lastFrames: number = 960;
  private concealed: number = 0;
  private lost: number = 0;
  private count: number = 0;

  private clear(): void {
    this.slots.clear();
    this.active = false;
    this.primed = false;
    this.chunk = new Uint8Array(0);
    this.offset = 0;
    this.concealed = 0;
    const decoder = this.decoder;
    if (decoder !== null) codec.reset(decoder);
  }

  setEnabled(enabled: boolean): void {
    if (this.enabled === enabled) return;
    this.enabled = enabled;
    this.lastCapture = 0;
    this.lastArrival = 0;
    this.count = 0;
    this.lost = 0;
    this.clear();
    if (enabled) this.failed = false;
  }

  private targetFrames(): number {
    return Math.max(2, Math.min(6, Math.ceil(
      Math.max(this.jitterUs * 3 + 20_000, this.peakUs * 0.75 + 22_000) / 20_000
    )));
  }

  private add(sequence: number, data: Uint8Array, frames: number, flags: number, redundant: boolean): void {
    if (((sequence - this.expected) | 0) < 0) return;
    const slot = this.slots.get(sequence);
    if (slot !== undefined && (!slot.redundant || redundant)) return;
    this.slots.set(sequence, new AudioSlot(data, frames, flags, redundant));
  }

  push(packet: Uint8Array): void {
    if (!this.enabled || this.disposed || packet.byteLength < 28) return;
    const flags = packet[1];
    const sequence = Bytes.readU32le(packet, 4);
    const capture = Bytes.readU64le(packet, 8);
    const frames = Bytes.readU16le(packet, 20);
    const primaryBytes = Bytes.readU16le(packet, 22);
    const previousBytes = Bytes.readU16le(packet, 24);
    const earlierBytes = Bytes.readU16le(packet, 26);
    const end = 28 + primaryBytes;
    if (Bytes.readU16le(packet, 16) !== 48000 || (packet[18] !== 1 && packet[18] !== 2) ||
      frames < 120 || frames > 5760 || frames % 120 !== 0 || !primaryBytes ||
      primaryBytes > 4096 || end > packet.byteLength) return;
    if (this.active && ((sequence - this.expected) | 0) < 0) return;

    const now = Date.now() * 1000;
    if (this.lastCapture && capture > this.lastCapture && capture - this.lastCapture < 250_000 &&
      (flags & 1) === 0) {
      const late = now - this.lastArrival - (capture - this.lastCapture);
      this.jitterUs += (Math.min(150_000, Math.abs(late)) - this.jitterUs) / 16;
      this.peakUs = Math.max(this.peakUs * 0.98, Math.min(150_000, late));
    }
    if (capture > this.lastCapture) {
      this.lastCapture = capture;
      this.lastArrival = now;
    }
    if (!this.active || (flags & 1) !== 0 || ((sequence - this.expected) | 0) > 10) {
      this.clear();
      this.expected = sequence;
      this.active = true;
    }
    if ((flags & 4) !== 0 && previousBytes && previousBytes <= 4096 &&
      end + previousBytes <= packet.byteLength) {
      const previousEnd = end + previousBytes;
      if ((flags & 8) !== 0 && earlierBytes && earlierBytes <= 4096 &&
        previousEnd + earlierBytes <= packet.byteLength) {
        this.add((sequence - 2) >>> 0, packet.subarray(previousEnd, previousEnd + earlierBytes), frames, 0, true);
      }
      this.add((sequence - 1) >>> 0, packet.subarray(end, previousEnd), frames, 0, true);
    }
    this.add(sequence, packet.subarray(28, end), frames, flags, false);
    if (this.slots.size > this.targetFrames() + 3) {
      this.slots.delete(this.expected);
      this.expected = (this.expected + 1) >>> 0;
      const decoder = this.decoder;
      if (decoder !== null) codec.reset(decoder);
    }
    if (this.renderer === null && !this.starting && !this.failed) this.start();
  }

  private nextPcm(): Uint8Array {
    const decoder = this.decoder;
    if (decoder === null || !this.active) return new Uint8Array(0);
    if (!this.primed) {
      if (this.slots.size < this.targetFrames()) return new Uint8Array(0);
      this.primed = true;
    }

    const slot = this.slots.get(this.expected);
    const next = this.slots.get((this.expected + 1) >>> 0);
    if (slot === undefined && next === undefined && this.concealed >= 3) {
      this.primed = false;
      return new Uint8Array(0);
    }

    this.count++;
    this.expected = (this.expected + 1) >>> 0;
    let pcm: ArrayBuffer | null = null;
    if (slot !== undefined) {
      this.slots.delete((this.expected - 1) >>> 0);
      this.lastFrames = slot.frames;
      this.concealed = 0;
      if (slot.redundant) this.lost++;
      pcm = codec.decode(decoder, slot.data, slot.frames, false);
      if ((slot.flags & 2) !== 0) {
        this.active = false;
        this.primed = false;
      }
    } else {
      this.lost++;
      this.concealed++;
      const fec = next !== undefined && (next.flags & 1) === 0 && next.frames === this.lastFrames;
      pcm = codec.decode(decoder, fec && next !== undefined ? next.data : null, this.lastFrames, fec);
    }
    return pcm === null ? new Uint8Array(this.lastFrames * 4) : new Uint8Array(pcm);
  }

  private fill(buffer: ArrayBuffer): void {
    const output = new Uint8Array(buffer);
    output.fill(0);
    if (!this.enabled || this.disposed) return;
    let written = 0;
    while (written < output.length) {
      if (this.offset >= this.chunk.length) {
        this.chunk = this.nextPcm();
        this.offset = 0;
        if (this.chunk.length === 0) break;
      }
      const count = Math.min(output.length - written, this.chunk.length - this.offset);
      output.set(this.chunk.subarray(this.offset, this.offset + count), written);
      this.offset += count;
      written += count;
    }
  }

  private async start(): Promise<void> {
    this.starting = true;
    try {
      this.decoder = codec.create();
      if (this.decoder === null) {
        this.failed = true;
        return;
      }
      const options: audio.AudioRendererOptions = {
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_48000,
          channels: audio.AudioChannel.CHANNEL_2,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        rendererInfo: { usage: audio.StreamUsage.STREAM_USAGE_GAME, rendererFlags: 0 }
      };
      const renderer = await audio.createAudioRenderer(options);
      if (this.disposed) {
        await renderer.release();
        return;
      }
      this.renderer = renderer;
      renderer.on('writeData', (data: ArrayBuffer) => { this.fill(data); });
      await renderer.start();
    } catch (_) {
      this.failed = true;
      await this.stopRenderer();
      const decoder = this.decoder;
      this.decoder = null;
      if (decoder !== null) codec.close(decoder);
    } finally {
      this.starting = false;
    }
  }

  feedback(timeUs: number): Uint8Array {
    const result = new Uint8Array(24);
    result[0] = Wire.APP_AUDIO_PING;
    result[1] = 1;
    result.set(Bytes.u16le(Math.round(Math.max(this.jitterUs, this.peakUs / 2) / 1000)), 2);
    result.set(Bytes.u64le(timeUs), 4);
    const loss = this.count === 0 ? 0 : Math.round(this.lost * 1000 / this.count);
    result.set(Bytes.u16le(loss), 20);
    result.set(Bytes.u16le(this.slots.size * 20), 22);
    this.count = 0;
    this.lost = 0;
    return result;
  }

  private async stopRenderer(): Promise<void> {
    const renderer = this.renderer;
    this.renderer = null;
    if (renderer === null) return;
    try {
      renderer.off('writeData');
      if (renderer.state === audio.AudioState.STATE_RUNNING ||
        renderer.state === audio.AudioState.STATE_PAUSED) await renderer.stop();
    } catch (_) {}
    try { await renderer.release(); } catch (_) {}
  }

  close(): void {
    this.disposed = true;
    this.clear();
    const decoder = this.decoder;
    this.decoder = null;
    if (decoder !== null) codec.close(decoder);
    this.stopRenderer();
  }
}
