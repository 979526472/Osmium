import { TextureRegistry, SurfaceTextureEntry, MethodCall } from '@ohos/flutter_ohos'
import displaySync from '@ohos.graphics.displaySync'
import { display } from '@kit.ArkUI'
import { values } from './Channels'

export class VideoSurface {
  private entry?: SurfaceTextureEntry
  private sync?: displaySync.DisplaySync
  private width = 1920
  private height = 1080

  private renderer: TextureRegistry

  constructor(renderer: TextureRegistry) {
    this.renderer = renderer
  }

  create(call: MethodCall): Map<string, Object> {
    this.close()
    const id = this.renderer.getTextureId()
    this.entry = this.renderer.registerTexture(id)
    this.resize(call)
    return values({ 'textureId': id, 'surfaceHandleId': this.entry.getSurfaceId() })
  }

  resize(call: MethodCall): void {
    this.width = Math.min(8192, Math.max(1, call.argument('width') as number))
    this.height = Math.min(8192, Math.max(1, call.argument('height') as number))
    if (this.entry) this.renderer.setTextureBufferSize(this.entry.getTextureId(), this.width, this.height)
  }

  rebind(): number {
    if (!this.entry) return 0
    const id = this.entry.getTextureId()
    const surfaceId = this.renderer.resetExternalTexture(id, true)
    this.renderer.setTextureBufferSize(id, this.width, this.height)
    return surfaceId
  }

  setFrameRate(id: number, fps: number): void {
    if (!this.entry || id !== this.entry.getTextureId()) return
    if (this.sync) {
      this.sync.stop()
      this.sync = undefined
    }
    if (fps <= 0) return
    const rate = Math.min(240, Math.max(30, Math.round(fps)))
    const sync = displaySync.create()
    sync.setExpectedFrameRateRange({ min: Math.min(60, rate), expected: rate, max: rate })
    sync.start()
    this.sync = sync
  }

  close(id?: number): void {
    if (!this.entry || (id !== undefined && this.entry.getTextureId() !== id)) return
    this.sync?.stop()
    this.sync = undefined
    this.entry.release()
    this.entry = undefined
  }

  static metrics(): Map<string, Object> {
    const d = display.getDefaultDisplaySync()
    return values({
      'width': d.width, 'height': d.height, 'widthPx': d.width, 'heightPx': d.height,
      'density': d.densityPixels, 'refreshRate': d.refreshRate, 'isPortrait': d.height > d.width,
      'xdpi': d.xDPI, 'ydpi': d.yDPI,
      'physicalWidthMm': d.xDPI > 0 ? d.width * 25.4 / d.xDPI : 0,
      'physicalHeightMm': d.yDPI > 0 ? d.height * 25.4 / d.yDPI : 0
    })
  }
}
