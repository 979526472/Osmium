import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { Store } from './Store';

/**
 * Local application lock.
 *
 * The 4-digit password only guards this installation: it is never sent to the
 * signaling server or written to the account. Only a salted SHA-256 digest is
 * persisted, so the preferences file does not contain the password itself.
 */
export class AppLock {
  static readonly PIN_LENGTH: number = 4;

  private static asciiBytes(text: string): Uint8Array {
    const bytes = new Uint8Array(text.length);
    for (let i = 0; i < text.length; i++) {
      bytes[i] = text.charCodeAt(i) & 0xff;
    }
    return bytes;
  }

  private static toHex(data: Uint8Array): string {
    let out = '';
    for (let i = 0; i < data.length; i++) {
      const part = data[i].toString(16);
      out += part.length === 1 ? '0' + part : part;
    }
    return out;
  }

  private static async digest(text: string): Promise<string> {
    const md = cryptoFramework.createMd('SHA256');
    const blob: cryptoFramework.DataBlob = { data: AppLock.asciiBytes(text) };
    await md.update(blob);
    const result = await md.digest();
    return AppLock.toHex(result.data);
  }

  static isEnabled(): boolean {
    return Store.getBool('app_lock_enabled', false) && Store.getString('app_lock_hash', '').length > 0;
  }

  static async setPin(pin: string): Promise<void> {
    const random = cryptoFramework.createRandom();
    const salt = AppLock.toHex(random.generateRandomSync(16).data);
    const hash = await AppLock.digest(salt + ':' + pin);
    Store.setString('app_lock_salt', salt);
    Store.setString('app_lock_hash', hash);
    Store.setBool('app_lock_enabled', true);
  }

  static async verify(pin: string): Promise<boolean> {
    if (!AppLock.isEnabled()) {
      return true;
    }
    const salt = Store.getString('app_lock_salt', '');
    const hash = await AppLock.digest(salt + ':' + pin);
    return hash === Store.getString('app_lock_hash', '');
  }

  static disable(): void {
    Store.setBool('app_lock_enabled', false);
    Store.setString('app_lock_hash', '');
    Store.setString('app_lock_salt', '');
  }
}
