/**
 * Native host-side screen capture + H.264 encoder backed by
 * OH_AVScreenCapture and OH_VideoEncoder (surface mode).
 *
 * `start` returns false when the device has no usable H.264 encoder, when the
 * screen capture permission has not been granted yet, or when the capture
 * service refuses to start (for example because another capture is running).
 */
export const start: (width: number, height: number, fps: number, bitrateKbps: number,
  onFrame: (data: ArrayBuffer, isKey: boolean, width: number, height: number,
    ptsUs: number) => void) => boolean;

export const stop: () => void;

/** Asks the encoder for an immediate IDR frame. */
export const requestKeyFrame: () => boolean;

/**
 * Encodes one RGBA8888 frame supplied by the ArkTS screenshot fallback path.
 * Used when the platform capture service does not deliver raw buffers.
 */
export const pushRgba: (data: ArrayBuffer, width: number, height: number, stride: number) => boolean;

/** Ignores platform capture buffers once the ArkTS screenshot fallback takes over. */
export const setFallback: (on: boolean) => boolean;

/** "frames=..,bytes=..,key=..,drop=..,err=..,cap=..,WxH@fps" */
export const stats: () => string;
