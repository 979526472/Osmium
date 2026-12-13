import { http } from '@kit.NetworkKit';
import { PROTOCOL_VERSION } from '../../common/ProtocolVersion';
import { Bytes } from './Bytes';

const SOURCES: string[] = [
  'https://myip4.ipip.net/s',
  'https://ip.3322.net/',
  'https://ddns.oray.com/checkip',
  'https://ipv4.ddnspod.com/',
  'https://ip9.com.cn/get',
  'https://ip.ustc.edu.cn/myip.php',
  'https://v4.ip.zxinc.org/getip',
  'https://whois.pconline.com.cn/ipJson.jsp?json=true'
];

interface AddressData {
  ip?: string;
}

interface AddressReply {
  ret?: number;
  data?: AddressData;
  myip?: string;
  ip?: string;
}

export function isPublicIpv4(value: string): boolean {
  if (typeof value !== 'string' || value.length > 15 || !/^\d{1,3}(\.\d{1,3}){3}$/.test(value)) return false;
  const parts = value.split('.').map((part: string): number => Number(part));
  if (parts.join('.') !== value || parts.some((part: number): boolean => part > 255)) return false;
  const a = parts[0];
  const b = parts[1];
  const c = parts[2];
  return a > 0 && a < 224 && a !== 10 && a !== 127 &&
    !(a === 100 && b >= 64 && b <= 127) && !(a === 169 && b === 254) &&
    !(a === 172 && b >= 16 && b <= 31) && !(a === 192 && (b === 168 || b === 0 && (c === 0 || c === 2))) &&
    !(a === 192 && b === 88 && c === 99) && !(a === 198 && (b === 18 || b === 19)) &&
    !(a === 198 && b === 51 && c === 100) && !(a === 203 && b === 0 && c === 113);
}

function parseAddress(url: string, body: string): string {
  let value = body.trim();
  if (url.startsWith('https://ddns.oray.com/')) {
    value = value.replace(/^Current IP Address:\s*/, '');
  } else if (value.startsWith('{')) {
    const response = JSON.parse(value) as AddressReply;
    if (url.startsWith('https://ip9.com.cn/') && response.ret === 200) {
      value = response.data?.ip ?? '';
    } else if (url.startsWith('https://ip.ustc.edu.cn/')) {
      value = response.myip ?? '';
    } else if (url.startsWith('https://whois.pconline.com.cn/')) {
      value = response.ip ?? '';
    }
  }
  return isPublicIpv4(value) ? value : '';
}

export class RouteIpv4Resolver {
  private cached: string = '';
  private updatedAt: number = 0;
  private querying: boolean = false;
  private refreshSoon: boolean = false;

  address(): string {
    const age = Date.now() - this.updatedAt;
    return age >= 0 && age < 1200000 ? this.cached : '';
  }

  refresh(reconnect: boolean = false): void {
    if (this.querying) return;
    const age = Date.now() - this.updatedAt;
    this.refreshSoon = this.refreshSoon || reconnect;
    const ttl = this.refreshSoon || !this.cached ? 60000 : 900000;
    if (age >= 0 && age < ttl) return;
    this.refreshSoon = false;
    this.querying = true;
    if (reconnect) this.cached = '';
    const requests: http.HttpRequest[] = [];
    const votes = new Map<string, number>();
    let remaining = SOURCES.length;
    let finished = false;
    let timer = -1;
    const finish = (): void => {
      if (finished) return;
      finished = true;
      clearTimeout(timer);
      let highest = 0;
      let winner = '';
      votes.forEach((count: number, ip: string) => {
        if (count > highest) {
          highest = count;
          winner = ip;
        } else if (count === highest) {
          winner = '';
        }
      });
      this.cached = winner;
      this.updatedAt = Date.now();
      this.querying = false;
      requests.forEach((request: http.HttpRequest) => {
        try {
          request.destroy();
        } catch (_) {}
      });
    };
    timer = setTimeout(finish, 2000);
    SOURCES.forEach((url: string) => {
      this.query(url, requests).then((ip: string) => {
        if (finished) return;
        remaining--;
        const count = ip.length > 0 ? (votes.get(ip) ?? 0) + 1 : 0;
        if (count > 0) votes.set(ip, count);
        if (remaining === 0 || count > SOURCES.length / 2) finish();
      });
    });
  }

  private async query(url: string, requests: http.HttpRequest[]): Promise<string> {
    try {
      const request = http.createHttp();
      requests.push(request);
      const headers: Record<string, string> = {
        'User-Agent': 'Osmium/' + PROTOCOL_VERSION,
        'Cache-Control': 'no-cache',
        'Accept-Encoding': 'identity'
      };
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        addressFamily: http.AddressFamily.ONLY_V4,
        usingProxy: false,
        usingCache: false,
        header: headers,
        connectTimeout: 1800,
        readTimeout: 2000,
        maxLimit: 4096,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      };
      const reply = await request.request(url, options);
      if (reply.responseCode !== 200 || !(reply.result instanceof ArrayBuffer) || reply.result.byteLength > 4096) return '';
      return parseAddress(url, Bytes.utf8Text(new Uint8Array(reply.result)));
    } catch (_) {
      return '';
    }
  }
}
