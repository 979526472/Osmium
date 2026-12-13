import { Device } from '../models/Models';
import { Store } from './Store';

/**
 * Stable identity for this HarmonyOS client.
 * Osmium uses a 9 digit device id plus a secret for account pairing.
 */
export class DeviceIdentity {
  static getDeviceId(): string {
    let id = Store.getString('device_id', '');
    if (!DeviceIdentity.isNineDigits(id)) {
      id = DeviceIdentity.generate();
      Store.setString('device_id', id);
    }
    return id;
  }

  static getDeviceSecret(): string {
    let secret = Store.getString('device_secret', '');
    if (secret.length < 16) {
      secret = DeviceIdentity.randomHex(32);
      Store.setString('device_secret', secret);
    }
    return secret;
  }

  static getDeviceName(): string {
    let name = Store.getString('device_name', '');
    if (name.length === 0) {
      name = 'HarmonyOS 设备';
      Store.setString('device_name', name);
    }
    return name;
  }

  static setDeviceName(name: string): void {
    Store.setString('device_name', name);
  }

  static osVersion(): string {
    return 'HarmonyOS 6.0.2';
  }

  static format(raw: string): string {
    const digits = DeviceIdentity.normalize(raw);
    if (digits.length !== 9) {
      return raw;
    }
    return digits.substring(0, 3) + ' ' + digits.substring(3, 6) + ' ' + digits.substring(6, 9);
  }

  static normalize(raw: string): string {
    let out = '';
    for (let i = 0; i < raw.length; i++) {
      const ch = raw.charAt(i);
      if (ch >= '0' && ch <= '9') {
        out += ch;
      }
    }
    return out;
  }

  static findDevice(devices: Device[], raw: string): Device | undefined {
    const id = DeviceIdentity.normalize(raw);
    return devices.find((device: Device) => DeviceIdentity.normalize(device.deviceId) === id);
  }

  // Offline snapshots contain false permission flags even when the host allows control.
  static findOnlineDevice(devices: Device[], raw: string): Device | undefined {
    const device = DeviceIdentity.findDevice(devices, raw);
    return device?.isOnline ? device : undefined;
  }

  static isNineDigits(raw: string): boolean {
    if (raw.length !== 9) {
      return false;
    }
    for (let i = 0; i < raw.length; i++) {
      const ch = raw.charAt(i);
      if (ch < '0' || ch > '9') {
        return false;
      }
    }
    return true;
  }

  static generate(): string {
    let out = '';
    for (let i = 0; i < 9; i++) {
      const digit = Math.floor(Math.random() * 10);
      if (i === 0 && digit === 0) {
        out += '1';
      } else {
        out += digit.toString();
      }
    }
    return out;
  }

  static randomHex(length: number): string {
    const chars = '0123456789abcdef';
    let out = '';
    for (let i = 0; i < length; i++) {
      out += chars.charAt(Math.floor(Math.random() * chars.length));
    }
    return out;
  }
}
