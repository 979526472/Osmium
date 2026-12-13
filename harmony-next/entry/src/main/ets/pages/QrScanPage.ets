import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { promptAction, router } from '@kit.ArkUI';
import { customScan, detectBarcode, scanBarcode, scanCore } from '@kit.ScanKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { C } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { T } from '../common/I18n';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { SessionParams } from '../models/Models';

interface ScanPayload {
  deviceId?: string;
  device_id?: string;
  device?: string;
  deviceCode?: string;
  device_code?: string;
  id?: string;
  code?: string;
  accessCode?: string;
  access_code?: string;
  password?: string;
  pwd?: string;
  name?: string;
  deviceName?: string;
  device_name?: string;
  data?: ScanPayload;
}

@Entry
@Component
struct QrScanPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }

  @State scanOffset: number = 0;
  @State torch: boolean = false;
  @State granted: boolean = false;
  @State starting: boolean = true;
  @State failed: boolean = false;

  private controller: XComponentController = new XComponentController();
  private surfaceId: string = '';
  private inited: boolean = false;
  private started: boolean = false;
  private handled: boolean = false;
  private beginning: boolean = false;
  private readonly frameSize: number = 250;

  onPageShow(): void {
    this.handled = false;
    this.begin();
  }

  onPageHide(): void {
    this.releaseAll();
  }

  aboutToDisappear(): void {
    this.releaseAll();
  }

  private async ensurePermission(): Promise<boolean> {
    const context = getContext(this) as common.UIAbilityContext;
    const manager = abilityAccessCtrl.createAtManager();
    const permissions: Array<Permissions> = ['ohos.permission.CAMERA'];
    try {
      const result = await manager.requestPermissionsFromUser(context, permissions);
      for (let i = 0; i < result.authResults.length; i++) {
        if (result.authResults[i] === 0) {
          return true;
        }
      }
    } catch (err) {
    }
    return false;
  }

  private async begin(): Promise<void> {
    if (this.beginning) {
      return;
    }
    this.beginning = true;
    this.starting = true;
    this.failed = false;
    try {
      const granted = await this.ensurePermission();
      this.granted = granted;
      if (!granted) {
        this.starting = false;
        this.failed = true;
        return;
      }
      if (!this.inited) {
        const options: scanBarcode.ScanOptions = {
          scanTypes: [scanCore.ScanType.QR_CODE],
          enableMultiMode: false,
          enableAlbum: false
        };
        customScan.init(options);
        this.inited = true;
      }
      this.starting = false;
      this.maybeStart();
    } catch (err) {
      this.starting = false;
      this.failed = true;
    } finally {
      this.beginning = false;
    }
  }

  private maybeStart(): void {
    if (this.surfaceId.length === 0) {
      try {
        const id = this.controller.getXComponentSurfaceId();
        if (id !== undefined && id !== null && id.length > 0) {
          this.surfaceId = id;
        }
      } catch (err) {
      }
    }
    if (!this.granted || !this.inited || this.started || this.handled || this.surfaceId.length === 0) {
      return;
    }
    this.started = true;
    this.starting = false;
    const control: customScan.ViewControl = {
      width: this.frameSize,
      height: this.frameSize,
      surfaceId: this.surfaceId
    };
    try {
      customScan.start(control).then((results: Array<scanBarcode.ScanResult>) => {
        this.started = false;
        if (results.length > 0) {
          this.handleScan(results[0].originalValue);
        }
      }).catch((err: BusinessError) => {
        this.started = false;
        this.failed = true;
      });
    } catch (err) {
      this.started = false;
      this.failed = true;
    }
  }

  private async releaseAll(): Promise<void> {
    this.started = false;
    if (this.torch) {
      this.torch = false;
      try {
        customScan.closeFlashLight();
      } catch (err) {
      }
    }
    if (!this.inited) {
      return;
    }
    this.inited = false;
    try {
      await customScan.stop();
    } catch (err) {
    }
    try {
      await customScan.release();
    } catch (err) {
    }
    this.surfaceId = '';
  }

  private handleScan(raw: string): void {
    if (this.handled) {
      return;
    }
    const params = this.parsePayload(raw);
    if (params === null) {
      promptAction.showToast({ message: this.tr('二维码不包含有效的设备码') });
      this.handled = false;
      this.started = false;
      this.maybeStart();
      return;
    }
    this.handled = true;
    this.releaseAll();
    router.replaceUrl({ url: 'pages/SessionPage', params: params });
  }

  private firstText(values: Array<string | undefined>): string {
    for (let i = 0; i < values.length; i++) {
      const value = values[i];
      if (value !== undefined && value !== null) {
        const text = String(value).trim();
        if (text.length > 0) {
          return text;
        }
      }
    }
    return '';
  }

  private queryParam(query: string, key: string): string {
    const target = key.toLowerCase();
    const parts = query.split('&');
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      const eq = part.indexOf('=');
      if (eq <= 0) {
        continue;
      }
      if (part.substring(0, eq).toLowerCase() !== target) {
        continue;
      }
      const value = part.substring(eq + 1);
      try {
        return decodeURIComponent(value);
      } catch (err) {
        return value;
      }
    }
    return '';
  }

  private buildParams(idRaw: string, accessRaw: string, name: string): SessionParams | null {
    const id = DeviceIdentity.normalize(idRaw);
    if (!DeviceIdentity.isNineDigits(id)) {
      return null;
    }
    const params = new SessionParams();
    params.deviceId = id;
    params.deviceName = name.length > 0 ? name : this.tr('远程设备');
    params.accessCode = accessRaw.trim();
    params.sameAccount = params.accessCode.length === 0;
    return params;
  }

  private fromJson(text: string): SessionParams | null {
    try {
      const payload = JSON.parse(text) as ScanPayload;
      let source = payload;
      const outerId = this.firstText([payload.deviceId, payload.device_id, payload.device,
        payload.deviceCode, payload.device_code, payload.id]);
      if (outerId.length === 0 && payload.data !== undefined) {
        source = payload.data;
      }
      let id = this.firstText([source.deviceId, source.device_id, source.device,
        source.deviceCode, source.device_code, source.id, source.code]);
      if (id.length === 0 && source.code !== undefined && source.code !== null) {
        const codeText = this.firstText([source.code]);
        id = DeviceIdentity.isNineDigits(DeviceIdentity.normalize(codeText)) ? codeText : '';
      }
      if (id.length === 0) {
        return null;
      }
      const access = this.firstText([source.accessCode, source.access_code, source.password, source.pwd]);
      const name = this.firstText([source.name, source.deviceName, source.device_name]);
      return this.buildParams(id, access, name);
    } catch (err) {
      return null;
    }
  }

  private fromQuery(text: string): SessionParams | null {
    const mark = text.indexOf('?');
    if (mark < 0 || mark >= text.length - 1) {
      return null;
    }
    const query = text.substring(mark + 1);
    const id = this.firstText([
      this.queryParam(query, 'deviceId'),
      this.queryParam(query, 'device_id'),
      this.queryParam(query, 'device'),
      this.queryParam(query, 'deviceCode'),
      this.queryParam(query, 'device_code'),
      this.queryParam(query, 'id')
    ]);
    if (id.length === 0) {
      return null;
    }
    const access = this.firstText([
      this.queryParam(query, 'accessCode'),
      this.queryParam(query, 'access_code'),
      this.queryParam(query, 'password'),
      this.queryParam(query, 'pwd')
    ]);
    const name = this.firstText([
      this.queryParam(query, 'deviceName'),
      this.queryParam(query, 'device_name'),
      this.queryParam(query, 'name')
    ]);
    return this.buildParams(id, access, name);
  }

  private parsePayload(raw: string): SessionParams | null {
    const text = raw.trim();
    if (text.length === 0) {
      return null;
    }
    if (text.startsWith('{')) {
      const json = this.fromJson(text);
      if (json !== null) {
        return json;
      }
    }
    const query = this.fromQuery(text);
    if (query !== null) {
      return query;
    }
    const digits = DeviceIdentity.normalize(text);
    if (DeviceIdentity.isNineDigits(digits)) {
      return this.buildParams(digits, '', '');
    }
    return null;
  }

  private toggleTorch(): void {
    if (!this.granted || this.failed) {
      promptAction.showToast({ message: this.tr('无法启动相机扫描，请使用系统扫码') });
      return;
    }
    try {
      if (this.torch) {
        customScan.closeFlashLight();
        this.torch = false;
      } else {
        customScan.openFlashLight();
        this.torch = true;
      }
    } catch (err) {
      promptAction.showToast({ message: this.tr('无法启动相机扫描，请使用系统扫码') });
    }
  }

  private async pickFromAlbum(): Promise<void> {
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const result = await new photoAccessHelper.PhotoViewPicker().select(options);
      if (result.photoUris.length === 0) {
        return;
      }
      const decoded = await detectBarcode.decode({ uri: result.photoUris[0] },
        { scanTypes: [scanCore.ScanType.QR_CODE] });
      if (decoded.length > 0) {
        this.handleScan(decoded[0].originalValue);
      } else {
        promptAction.showToast({ message: this.tr('未识别到二维码') });
      }
    } catch (err) {
      promptAction.showToast({ message: this.tr('无法读取所选图片') });
    }
  }

  private systemScan(): void {
    this.releaseAll();
    const context = getContext(this) as common.UIAbilityContext;
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: true
    };
    scanBarcode.startScanForResult(context, options).then((result: scanBarcode.ScanResult) => {
      this.handleScan(result.originalValue);
    }).catch((err: BusinessError) => {
      if (err.code !== 1000500002) {
        promptAction.showToast({ message: this.tr('无法启动相机扫描，请使用系统扫码') });
      }
    });
  }

  private manualInput(): void {
    router.replaceUrl({ url: 'pages/AddDevicePage' });
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Black)

      Column() {
        Row() {
          Row() {
            AppIcon({ name: 'x', iconSize: 18, color: Color.White, strokeWidth: 2.2 })
          }
          .width(40)
          .height(40)
          .justifyContent(FlexAlign.Center)
          .borderRadius(20)
          .backgroundColor('#1AFFFFFF')
          .onClick(() => router.back())

          Blank()

          Text(this.tr('扫描二维码'))
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)

          Blank()

          Row() {
            AppIcon({ name: 'scan', iconSize: 18, color: Color.White, strokeWidth: 1.9 })
          }
          .width(40)
          .height(40)
          .justifyContent(FlexAlign.Center)
          .borderRadius(20)
          .backgroundColor('#1AFFFFFF')
          .onClick(() => this.systemScan())
        }
        .width('100%')
        .padding({ top: 34 })

        Blank()

        Stack({ alignContent: Alignment.Center }) {
          // Real camera surface, or an honest fallback when the camera cannot start.
          Column()
            .width(this.frameSize)
            .height(this.frameSize)
            .borderRadius(30)
            .backgroundColor('#0AFFFFFF')
            .border({ width: 1, color: '#26FFFFFF' })

          if (this.granted && !this.failed) {
            XComponent({
              id: 'osmiumScanSurface',
              type: XComponentType.SURFACE,
              controller: this.controller
            })
              .width(this.frameSize)
              .height(this.frameSize)
              .borderRadius(30)
              .clip(true)
              .onLoad(() => {
                this.surfaceId = this.controller.getXComponentSurfaceId();
                this.maybeStart();
              })
          } else {
            Column({ space: 10 }) {
              Stack() {
                AppIcon({
                  name: this.starting ? 'camera' : 'alert',
                  iconSize: 30,
                  color: C.brand,
                  strokeWidth: 1.6
                })
              }
              .width(64)
              .height(64)
              .borderRadius(20)
              .backgroundColor('#12FFFFFF')

              Text(this.starting ? this.tr('正在启动相机') :
                (this.granted ? this.tr('无法启动相机扫描，请使用系统扫码') :
                  this.tr('相机权限被拒绝，请在系统设置中开启相机权限')))
                .fontSize(12)
                .fontColor('#9FB6D9')
                .textAlign(TextAlign.Center)
                .lineHeight(18)
                .maxLines(3)
                .width(190)
            }
            .width(this.frameSize)
            .height(this.frameSize)
            .justifyContent(FlexAlign.Center)
          }

          // Corner brackets.
          Stack({ alignContent: Alignment.TopStart }) {
            Column()
              .width(38)
              .height(38)
              .border({ width: { top: 3, left: 3 }, color: C.brand })
              .borderRadius({ topLeft: 14 })
            Column()
              .width(38)
              .height(38)
              .border({ width: { top: 3, right: 3 }, color: C.brand })
              .borderRadius({ topRight: 14 })
              .position({ x: 212, y: 0 })
            Column()
              .width(38)
              .height(38)
              .border({ width: { bottom: 3, left: 3 }, color: C.brand })
              .borderRadius({ bottomLeft: 14 })
              .position({ x: 0, y: 212 })
            Column()
              .width(38)
              .height(38)
              .border({ width: { bottom: 3, right: 3 }, color: C.brand })
              .borderRadius({ bottomRight: 14 })
              .position({ x: 212, y: 212 })
          }
          .width(this.frameSize)
          .height(this.frameSize)

          // Scan line is only a visual guide; detection is done by Scan Kit.
          if (this.granted && !this.failed) {
            Row()
              .width(200)
              .height(2.5)
              .borderRadius(2)
              .linearGradient({
                angle: 90,
                colors: [['#0081D8CF', 0.0], ['#CC81D8CF', 0.25], [C.brandLight, 0.5],
                  ['#CC81D8CF', 0.75], ['#0081D8CF', 1.0]]
              })
              .shadow({ radius: 8, color: '#6681D8CF', offsetX: 0, offsetY: 0 })
              .offset({ x: 0, y: this.scanOffset - 75 })
              .animation({ duration: 1900, curve: Curve.Linear, iterations: -1, playMode: PlayMode.Alternate })
              .onAppear(() => {
                this.scanOffset = 150;
              })
          }
        }
        .width(this.frameSize)
        .height(this.frameSize)

        Text(this.tr('扫描电脑端 Osmium 显示的设备二维码'))
          .fontSize(13)
          .fontColor(C.text(true))
          .margin({ top: 26 })

        Text(this.tr('自动完成设备发现与安全配对'))
          .fontSize(11)
          .fontColor('#6F86A8')
          .margin({ top: 6 })

        if (this.failed) {
          Button(this.tr('使用系统扫码'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(C.onBrand)
            .height(44)
            .padding({ left: 24, right: 24 })
            .borderRadius(22)
            .backgroundColor(C.brand)
            .margin({ top: 16 })
            .onClick(() => this.systemScan())
        }

        Row({ space: 14 }) {
          Column({ space: 7 }) {
            Stack() {
              AppIcon({
                name: this.torch ? 'sun' : 'bolt',
                iconSize: 19,
                color: this.torch ? C.orange : C.brandLight,
                strokeWidth: 1.9
              })
            }
            .width(46)
            .height(46)
            .borderRadius(15)
            .backgroundColor(this.torch ? '#33FF9F0A' : '#1AFFFFFF')

            Text(this.tr('手电筒'))
              .fontSize(10.5)
              .fontColor('#9FB6D9')
          }
          .onClick(() => this.toggleTorch())

          Column({ space: 7 }) {
            Stack() {
              AppIcon({ name: 'folder', iconSize: 19, color: C.brandLight, strokeWidth: 1.9 })
            }
            .width(46)
            .height(46)
            .borderRadius(15)
            .backgroundColor('#1AFFFFFF')

            Text(this.tr('相册'))
              .fontSize(10.5)
              .fontColor('#9FB6D9')
          }
          .onClick(() => this.pickFromAlbum())

          Column({ space: 7 }) {
            Stack() {
              AppIcon({ name: 'keyboard', iconSize: 19, color: C.brandLight, strokeWidth: 1.9 })
            }
            .width(46)
            .height(46)
            .borderRadius(15)
            .backgroundColor('#1AFFFFFF')

            Text(this.tr('手动输入'))
              .fontSize(10.5)
              .fontColor('#9FB6D9')
          }
          .onClick(() => this.manualInput())
        }
        .margin({ top: 30 })

        Blank()

        Row({ space: 6 }) {
          AppIcon({ name: 'qr', iconSize: 13, color: '#9FB6D9', strokeWidth: 1.8 })
          Text(this.tr('将主机端二维码放入取景框即可连接'))
            .fontSize(11)
            .fontColor('#9FB6D9')
        }
        .padding({ left: 12, right: 13, top: 8, bottom: 8 })
        .borderRadius(11)
        .backgroundColor('#14FFFFFF')
        .margin({ bottom: 20 })
      }
      .width('100%')
      .height('100%')
      .padding({ left: 24, right: 24 })
    }
    .width('100%')
    .height('100%')
  }
}
