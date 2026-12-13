import host from 'libosmiumhost.so';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** One encoded access unit produced by the host screen pipeline. */
export class EncodedFrame {
  data: Uint8Array = new Uint8Array(0);
  isKey: boolean = false;
  width: number = 0;
  height: number = 0;
  captureUs: number = 0;
}

export type FrameSink = (frame: EncodedFrame) => void;

/**
 * Thin ArkTS wrapper around the native screen capture + H.264 encoder.
 *
 * The native side owns the capture/encode thread and delivers Annex-B access
 * units (SPS/PPS already prefixed to key frames) through a thread safe
 * function. Everything protocol related stays in `HostService`.
 *
 * Capture is always the platform screen-capture pipeline (`AVScreenCapture`,
 * either the system encoded stream or the raw buffer stream re-encoded in
 * process). There is deliberately no screenshot based fallback: screenshot
 * snapshots are captured one frame at a time, trigger the system "screen is
 * being captured" notice, and on several images return a blank frame.
 */
export class HostVideo {
  private running: boolean = false;
  private frames: number = 0;
  private keyFrames: number = 0;

  isRunning(): boolean {
    return this.running;
  }

  start(width: number, height: number, fps: number, bitrateKbps: number, sink: FrameSink): boolean {
    if (this.running) {
      this.stop();
    }
    this.frames = 0;
    this.keyFrames = 0;
    this.running = true;
    try {
      const ok: boolean = host.start(width, height, fps, bitrateKbps,
        (data: ArrayBuffer, isKey: boolean, frameWidth: number, frameHeight: number,
          ptsUs: number) => {
          if (!this.running) {
            return;
          }
          const frame = new EncodedFrame();
          frame.data = new Uint8Array(data);
          frame.isKey = isKey;
          frame.width = frameWidth;
          frame.height = frameHeight;
          frame.captureUs = ptsUs;
          this.frames++;
          if (isKey) {
            this.keyFrames++;
          }
          sink(frame);
        });
      if (!ok) {
        this.running = false;
        return false;
      }
    } catch (e) {
      hilog.error(0x0000, 'OsmiumHost', 'encoder start failed: %{public}s', (e as Error).message);
      this.running = false;
      return false;
    }
    return true;
  }

  requestKeyFrame(): void {
    if (!this.running) {
      return;
    }
    try {
      host.requestKeyFrame();
    } catch (e) {
    }
  }

  stats(): string {
    try {
      return host.stats();
    } catch (e) {
      return '';
    }
  }

  stop(): void {
    this.running = false;
    try {
      host.stop();
    } catch (e) {
    }
  }
}
