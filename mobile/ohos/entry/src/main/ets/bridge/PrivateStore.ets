import { Any, MethodCall } from '@ohos/flutter_ohos'
import { asset } from '@kit.AssetStoreKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import { values } from './Channels'

const encoder = new util.TextEncoder()
const decoder = util.TextDecoder.create('utf-8')
const alias = encoder.encodeInto('org.osmiumremote.harmony.v1')

async function storageKey(): Promise<cryptoFramework.SymKey> {
  const query: asset.AssetMap = new Map()
  query.set(asset.Tag.ALIAS, alias)
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
  let found: asset.AssetMap[] = []
  try {
    found = await asset.query(query)
  } catch (e) {
    if ((e as BusinessError).code !== 24000002) throw new Error('Asset store unavailable')
  }
  let secret: Uint8Array
  if (found.length > 0) {
    secret = found[0].get(asset.Tag.SECRET) as Uint8Array
  } else {
    secret = cryptoFramework.createRandom().generateRandomSync(32).data
    const attributes: asset.AssetMap = new Map()
    attributes.set(asset.Tag.ALIAS, alias)
    attributes.set(asset.Tag.SECRET, secret)
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
    await asset.add(attributes)
  }
  try {
    return await cryptoFramework.createSymKeyGenerator('AES256').convertKey({ data: secret })
  } finally {
    secret.fill(0)
  }
}

async function transform(data: Uint8Array, encrypt: boolean): Promise<Uint8Array> {
  if (!encrypt && data.length < 28) throw new Error('Invalid local data')
  const iv = encrypt ? cryptoFramework.createRandom().generateRandomSync(12).data : data.slice(0, 12)
  const spec: cryptoFramework.GcmParamsSpec = {
    algName: 'GcmParamsSpec',
    iv: { data: iv },
    aad: { data: alias },
    authTag: { data: encrypt ? new Uint8Array(16) : data.slice(-16) }
  }
  const key = await storageKey()
  try {
    const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding')
    const mode = encrypt ? cryptoFramework.CryptoMode.ENCRYPT_MODE : cryptoFramework.CryptoMode.DECRYPT_MODE
    await cipher.init(mode, key, spec)
    const out = await cipher.doFinal({ data: encrypt ? data : data.slice(12, -16) })
    if (!encrypt) return out.data
    const output = new Uint8Array(iv.length + out.data.length)
    output.set(iv)
    output.set(out.data, iv.length)
    return output
  } finally {
    key.clearMem()
  }
}

export class PrivateStore {
  private file: string
  private records?: Record<string, Object>
  private pending: Promise<void> = Promise.resolve()

  constructor(directory: string) {
    this.file = directory + '/mobile-v1.bin'
  }

  call(call: MethodCall, secure: boolean): Promise<Any> {
    const task: Promise<Any> = this.pending.then((): Promise<Any> => this.process(call, secure))
    this.pending = task.then(() => {}).catch(() => {})
    return task
  }

  private async load(): Promise<Record<string, Object>> {
    if (this.records) return this.records
    if (!await fs.access(this.file)) return {}
    const file = await fs.open(this.file, fs.OpenMode.READ_ONLY)
    try {
      const length = (await fs.stat(file.fd)).size
      if (length > 32 * 1024 * 1024) throw new Error('Local data limit')
      const bytes = new ArrayBuffer(length)
      if (await fs.read(file.fd, bytes) !== length) throw new Error('Incomplete local data')
      const plain = await transform(new Uint8Array(bytes), false)
      this.records = JSON.parse(decoder.decodeToString(plain)) as Record<string, Object>
      plain.fill(0)
      return this.records
    } finally {
      await fs.close(file)
    }
  }

  private async save(records: Record<string, Object>): Promise<void> {
    const plain = encoder.encodeInto(JSON.stringify(records))
    const data = await transform(plain, true)
    plain.fill(0)
    if (data.length > 32 * 1024 * 1024) throw new Error('Local data limit')
    const tmp = this.file + '.new'
    const file = await fs.open(tmp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY)
    try {
      if (await fs.write(file.fd, data.buffer) !== data.length) throw new Error('Incomplete write')
      await fs.fsync(file.fd)
    } finally {
      await fs.close(file)
    }
    await fs.rename(tmp, this.file)
    this.records = records
  }

  private async process(call: MethodCall, secure: boolean): Promise<Any> {
    const records = await this.load()
    const prefix = secure ? 'secure:' : 'prefs:'
    const name = prefix + (call.argument('key') as string ?? '')
    switch (call.method) {
      case 'read': return records[name] ?? null
      case 'containsKey': return records[name] !== undefined
      case 'isProtectedDataAvailable': return true
      case 'readAll':
      case 'getAll':
      case 'getAllWithParameters': {
        const output: Record<string, Object> = {}
        Object.keys(records).forEach((key: string) => {
          if (key.startsWith(prefix)) output[key.substring(prefix.length)] = records[key]
        })
        return values(output)
      }
    }
    const next: Record<string, Object> = {}
    const clear = ['deleteAll', 'clear', 'clearWithParameters'].includes(call.method)
    Object.keys(records).forEach((key: string) => {
      if (key !== name && !(clear && key.startsWith(prefix))) next[key] = records[key]
    })
    switch (call.method) {
      case 'delete':
      case 'remove':
      case 'deleteAll':
      case 'clear':
      case 'clearWithParameters':
        break
      case 'write':
      case 'setBool':
      case 'setDouble':
      case 'setInt':
      case 'setString':
      case 'setStringList':
        next[name] = call.argument('value') as Object
        break
      default: throw new Error('Unsupported storage method')
    }
    await this.save(next)
    return secure ? null : true
  }
}
