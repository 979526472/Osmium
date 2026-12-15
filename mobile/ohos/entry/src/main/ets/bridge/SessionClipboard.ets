import { MethodCall } from '@ohos/flutter_ohos'
import { pasteboard } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import { image } from '@kit.ImageKit'
import { values } from './Channels'

const plain = 'text/plain;charset=utf-8'
const html = 'text/html'
const png = 'image/png'
const encoder = new util.TextEncoder()
const decoder = util.TextDecoder.create('utf-8')

export class SessionClipboard {
  private board = pasteboard.getSystemPasteboard()
  private written = -1
  private owner?: Uint8Array
  private marker = ''
  private cleared = false
  private generation = 0
  private granted?: Promise<boolean>

  private authorize: () => Promise<boolean>

  constructor(authorize: () => Promise<boolean>) {
    this.authorize = authorize
  }

  connect(source: Uint8Array): void {
    this.cancel()
    this.granted = undefined
    if (this.matches(source)) this.cleared = false
  }

  private matches(source: Uint8Array): boolean {
    const owner = this.owner
    return owner !== undefined && source?.length === 16 && source.every((value: number, index: number) =>
      owner[index] === value)
  }

  async clear(source: Uint8Array): Promise<void> {
    if (!this.matches(source)) return
    this.cancel()
    this.cleared = true
    await this.clearPending()
  }

  async clearPending(): Promise<void> {
    if (!this.cleared || this.written !== this.revision() || !this.marker) return
    const token = this.generation
    const data = await this.board.getData()
    if (!this.cleared || this.generation !== token || this.written !== this.revision() ||
      data.getProperty().tag !== this.marker) return
    this.board.clearDataSync()
    this.cleared = false
    this.owner = undefined
    this.written = -1
    this.marker = ''
  }

  cancel(): void {
    this.generation++
  }

  revision(): number {
    return this.board.getChangeCount()
  }

  async read(limit: number): Promise<Map<string, Object> | null> {
    const revision = this.revision()
    if (!await this.board.hasData()) return null
    if (!this.granted) this.granted = this.authorize()
    if (!await this.granted) return null
    const data = await this.board.getData()
    if (revision === this.written && data.getProperty().tag === this.marker) return null
    const formats = new Map<string, Uint8Array>()
    let total = 0
    const text = data.getPrimaryText()
    if (text) {
      const bytes = encoder.encodeInto(text)
      total += bytes.length
      formats.set(plain, bytes)
    }
    const markup = data.getPrimaryHtml()
    if (markup) {
      const bytes = encoder.encodeInto(markup)
      total += bytes.length
      formats.set(html, bytes)
    }
    if (data.hasType(pasteboard.MIMETYPE_PIXELMAP)) {
      const map = data.getPrimaryPixelMap()
      const packer = image.createImagePacker()
      try {
        if (map.getPixelBytesNumber() > 64 * 1024 * 1024) return values({ 'tooLarge': true })
        const encoded = await packer.packToData(map, { format: png, quality: 100 })
        total += encoded.byteLength
        formats.set(png, new Uint8Array(encoded))
      } finally {
        await packer.release()
        await map.release()
      }
    }
    if (total > limit) return values({ 'tooLarge': true })
    if (this.revision() !== revision || !formats.size) return null
    return values({ 'revision': revision, 'formats': formats })
  }

  async write(call: MethodCall): Promise<boolean> {
    const generation = ++this.generation
    const stamp = call.argument('stamp') as Uint8Array
    if (stamp?.length !== 32) return false
    const expected = call.argument('expectedRevision') as number
    const formats = call.argument('formats') as Map<string, Uint8Array>
    const limit = call.argument('maxBytes') as number
    const bytes = formats.get(plain) ?? formats.get('text/plain')
    const markup = formats.get(html)
    const pixels = formats.get(png) ?? formats.get('image/jpeg')
    if ((bytes?.length ?? 0) + (markup?.length ?? 0) + (pixels?.length ?? 0) > limit) return false
    let map: image.PixelMap | undefined
    try {
      const content: Record<string, pasteboard.ValueType> = {}
      if (bytes) content[pasteboard.MIMETYPE_TEXT_PLAIN] = decoder.decodeToString(bytes)
      if (markup) content[pasteboard.MIMETYPE_TEXT_HTML] = decoder.decodeToString(markup)
      if (pixels) {
        const source = image.createImageSource(pixels.buffer)
        try {
          const size = (await source.getImageInfo(0)).size
          if (size.width * size.height > 16000000) return false
          map = await source.createPixelMap()
          content[pasteboard.MIMETYPE_PIXELMAP] = map
        } finally {
          await source.release()
        }
      }
      if (!Object.keys(content).length || generation !== this.generation || this.revision() !== expected) return false
      const data = pasteboard.createData(content)
      const property = data.getProperty()
      const marker = util.generateRandomUUID()
      property.tag = marker
      property.shareOption = pasteboard.ShareOption.LOCALDEVICE
      data.setProperty(property)
      await this.board.setData(data)
      this.written = this.revision()
      this.owner = stamp.slice(8, 24)
      this.marker = marker
      this.cleared = false
      return generation === this.generation
    } finally {
      await map?.release()
    }
  }
}
