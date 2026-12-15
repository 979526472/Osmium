import { common } from '@kit.AbilityKit'
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { util } from '@kit.ArkTS'
import { MethodCall } from '@ohos/flutter_ohos'

function safeName(name: string): string {
  const leaf = name.replace(/[/\\\x00-\x1f]/g, '_')
  if (!leaf || leaf === '.' || leaf === '..') throw new Error('Invalid filename')
  return leaf
}

export class MobileFiles {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  async directory(call: MethodCall): Promise<string> {
    switch (call.method) {
      case 'getTemporaryDirectory':
      case 'getApplicationCacheDirectory': return this.context.cacheDir
      case 'getApplicationDocumentsDirectory': return this.context.filesDir
      case 'getApplicationSupportDirectory':
      case 'getLibraryDirectory': return this.context.filesDir
      default: throw new Error('Unavailable directory')
    }
  }

  async pick(call: MethodCall): Promise<string[]> {
    const limit = call.argument('multiple') === true ? 16 : 1
    let uris: string[] = []
    if (call.argument('images') === true) {
      const options = new photoAccessHelper.PhotoSelectOptions()
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE
      options.maxSelectNumber = limit
      uris = (await new photoAccessHelper.PhotoViewPicker().select(options)).photoUris
    } else {
      const options = new picker.DocumentSelectOptions()
      options.maxSelectNumber = limit
      const extensions = call.argument('extensions') as string[]
      if (extensions && extensions.length) {
        options.fileSuffixFilters = extensions.filter((ext: string) => /^[a-z0-9]+$/i.test(ext))
          .map((ext: string) => '.' + ext)
      }
      uris = await new picker.DocumentViewPicker(this.context).select(options)
    }
    const paths: string[] = []
    for (const uri of uris.slice(0, limit)) {
      const file = await fs.open(uri, fs.OpenMode.READ_ONLY)
      try {
        const name = safeName(new fileUri.FileUri(uri).name)
        const dir = this.context.cacheDir + '/pick-' + util.generateRandomUUID()
        await fs.mkdir(dir)
        const target = dir + '/' + name
        await fs.copyFile(file.fd, target)
        paths.push(target)
      } finally {
        await fs.close(file)
      }
    }
    return paths
  }

  async save(name: string, bytes: Uint8Array): Promise<string | null> {
    if (!bytes || !bytes.length) return null
    const options = new picker.DocumentSaveOptions()
    options.newFileNames = [safeName(name)]
    const output = await new picker.DocumentViewPicker(this.context).save(options)
    if (output.length === 0) return null
    const file = await fs.open(output[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      const count = await fs.write(file.fd, bytes.buffer)
      if (count !== bytes.byteLength) throw new Error('Incomplete file')
    } finally {
      await fs.close(file)
    }
    return output[0]
  }

  async exportLog(name: string): Promise<boolean> {
    if (!/^osmium-session-[0-9]{1,18}\.log$/.test(name)) return false
    return this.exportDocument(this.context.filesDir + '/session-logs/' + name, name)
  }

  async exportFile(path: string): Promise<boolean> {
    const root = this.context.filesDir + '/OsmiumReceived/'
    if (!path.startsWith(root)) return false
    const parts = path.substring(root.length).split('/')
    if (parts.length < 2 || !parts[0].startsWith('Transfer-')) return false
    let current = root
    for (const part of parts) {
      if (part !== safeName(part)) return false
      current += part
      if ((await fs.lstat(current)).isSymbolicLink()) return false
      current += '/'
    }
    if (!(await fs.stat(path)).isFile()) return false
    return this.exportDocument(path, parts[parts.length - 1])
  }

  private async exportDocument(source: string, name: string): Promise<boolean> {
    const options = new picker.DocumentSaveOptions()
    options.newFileNames = [name]
    const output = await new picker.DocumentViewPicker(this.context).save(options)
    if (!output.length) return false
    const dest = await fs.open(output[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      await fs.copyFile(source, dest.fd)
      return true
    } finally {
      await fs.close(dest)
    }
  }

  async avatar(bytes: Uint8Array): Promise<string | null> {
    if (!bytes || !bytes.length || bytes.length > 64 * 1024 * 1024) return null
    const source = image.createImageSource(bytes.buffer)
    const packer = image.createImagePacker()
    try {
      const size = (await source.getImageInfo(0)).size
      const side = Math.min(size.width, size.height)
      if (side <= 0 || size.width * size.height > 80000000) return null
      const pixel = await source.createPixelMap({
        desiredRegion: { x: Math.floor((size.width - side) / 2), y: Math.floor((size.height - side) / 2),
          size: { width: side, height: side } },
        desiredSize: { width: 128, height: 128 }
      })
      try {
        const data = await packer.packToData(pixel, { format: 'image/jpeg', quality: 86 })
        return 'data:image/jpeg;base64,' + new util.Base64Helper().encodeToStringSync(new Uint8Array(data))
      } finally {
        await pixel.release()
      }
    } finally {
      await source.release()
      await packer.release()
    }
  }
}
