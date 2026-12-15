import { url } from '@kit.ArkTS'

const key = 'osmiumVerificationUrl'

export class Verification {
  private static pending?: (verified: boolean) => void
  private static origin = ''

  static show(address: string): Promise<boolean> {
    const parsed = url.URL.parseURL(address)
    if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') throw new Error('Invalid link')
    Verification.close(false)
    Verification.origin = parsed.origin
    return new Promise<boolean>((resolve) => {
      Verification.pending = resolve
      AppStorage.setOrCreate(key, address)
    })
  }

  static intercept(address: string): boolean {
    if (address === 'about:blank') return false
    try {
      const parsed = url.URL.parseURL(address)
      if (parsed.origin === Verification.origin) {
        if (parsed.pathname !== '/api/auth/result') return false
        Verification.close(true)
        return true
      }
      return parsed.protocol !== 'https:' || !/(^|\.)(geetest|geevisit|gsensebot)\.com$/i.test(parsed.hostname)
    } catch (_) {
      return true
    }
  }

  static close(verified: boolean): void {
    const callback = Verification.pending
    Verification.pending = undefined
    Verification.origin = ''
    AppStorage.setOrCreate(key, '')
    callback?.(verified)
  }
}
