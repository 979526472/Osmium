import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { deviceAnnotationTags, deviceNoteLimit, deviceTagLabel, deviceTagTint } from '../common/DeviceAnnotations';
import {
  AccountSession,
  Device,
  HistoryEntry,
  QuickApp,
  SessionParams
} from '../models/Models';
import { Store } from '../services/Store';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { ThemeManager } from '../services/ThemeManager';
import { SystemBars } from '../common/SystemBars';
import { OsmiumApi } from '../services/OsmiumApi';
import { DevicesView } from '../views/DevicesView';
import { QuickLaunchView } from '../views/QuickLaunchView';
import { ConnectView } from '../views/ConnectView';
import { MeView } from '../views/MeView';
import { LoginView } from '../views/LoginView';
import { BottomDock } from '../components/Dock';
import { Pill } from '../components/Basics';
import { LaunchSplash } from '../components/Splash';

@Entry
@Component
struct Index {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('themeMode') themeMode: string = 'system';
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }
  @State tab: number = 0;
  @State session: AccountSession | null = null;
  @State devices: Device[] = [];
  @State apps: QuickApp[] = [];
  @State history: HistoryEntry[] = [];
  @State loadingDevices: boolean = false;
  @State loadingApps: boolean = false;
  @State deviceError: string = '';
  @State appError: string = '';
  @State showLogin: boolean = false;
  @State showActions: boolean = false;
  @State actionDevice: Device = new Device();
  @State renaming: boolean = false;
  @State requestingRemoteUpdate: boolean = false;
  @State renameText: string = '';
  @State editingAnnotations: boolean = false;
  @State savingAnnotations: boolean = false;
  @State annotationNote: string = '';
  @State annotationColor: string = '';
  @State showSplash: boolean = true;
  @State vpWidth: number = 360;

  private lastReload: number = 0;

  aboutToAppear(): void {
    this.bootstrap();
    this.syncSystemBars();
    this.bindWindowSize();
  }

  private bindWindowSize(): void {
    const context = getContext(this) as common.UIAbilityContext;
    window.getLastWindow(context).then((win: window.Window) => {
      const rect = win.getWindowProperties().windowRect;
      this.vpWidth = px2vp(rect.width);
      win.on('windowSizeChange', (size: window.Size) => {
        this.vpWidth = px2vp(size.width);
      });
    }).catch(() => {
    });
  }

  onPageShow(): void {
    const saved = Store.loadSession();
    if (this.session !== null) {
      if (saved === null) this.showSignedOut();
      else if (saved.ltoken !== this.session.ltoken) this.session = saved;
    }
    this.history = Store.loadHistory();
    if (Store.getBool('devices_dirty', false)) {
      Store.setBool('devices_dirty', false);
      // Paint the optimistic cache first (it may already contain a local rename)
      // and then reconcile with the server.
      this.devices = Store.loadDevices();
      if (this.session !== null) {
        this.reload(true);
      }
    }
    // Returning from the landscape session page must always land back in the
    // portrait shell, even if the session page was torn down mid-rotation.
    const context = getContext(this) as common.UIAbilityContext;
    window.getLastWindow(context).then((win: window.Window) => {
      if (Layout.isPhone()) {
        win.setPreferredOrientation(window.Orientation.PORTRAIT).catch(() => {
        });
      }
    }).catch(() => {
    });
    // Refresh on resume only when the cached list is a minute old; frequent
    // refetches otherwise trip the server's per-client rate limit.
    if (this.session !== null && Date.now() - this.lastReload > 60000) {
      this.reload();
    }
    this.syncSystemBars();
  }

  private syncSystemBars(): void {
    const context = getContext(this) as common.UIAbilityContext;
    SystemBars.apply(context, this.showLogin || this.isDark);
  }

  private bootstrap(): void {
    this.history = Store.loadHistory();
    const saved = Store.loadSession();
    if (saved !== null && !saved.isDemo && (saved.stoken.length === 0 || saved.ltoken.length === 0)) {
      // Older builds persisted an empty-token "session" after a captcha
      // challenge. Drop it so the user is asked to sign in again.
      Store.saveSession(null);
      Store.clearDevices();
      this.showSignedOut();
      return;
    }
    this.session = saved;
    if (this.session === null) {
      this.showLogin = true;
      return;
    }
    this.showLogin = false;
    // Paint the last known device list immediately. Skip the network when the
    // cache is only seconds old so rapid relaunches do not trip the server's
    // per-client rate limit.
    this.devices = Store.loadDevices();
    this.lastReload = Store.getNumber('devices_synced_at', 0);
    if (this.lastReload === 0 || Date.now() - this.lastReload > 30000) {
      this.reload();
    }
  }

  private async reload(force: boolean = false): Promise<void> {
    const current = this.session;
    if (current === null) {
      return;
    }
    this.lastReload = Date.now();
    // Automatic refreshes back off after a 429. Pull-to-refresh and the retry
    // buttons pass force=true so the user is never locked out.
    if (!force && Store.getNumber('devices_cooldown_until', 0) > Date.now()) {
      this.loadingDevices = false;
      this.loadingApps = false;
      // Keep showing the cached list without a noisy banner; only warn when we
      // have nothing to display.
      if (this.devices.length === 0) {
        this.deviceError = '请求过于频繁，请稍后再试';
        this.appError = '请求过于频繁，请稍后再试';
      }
      return;
    }
    this.loadingDevices = true;
    this.loadingApps = true;
    this.deviceError = '';
    this.appError = '';

    try {
      const deviceOutcome = await OsmiumApi.fetchDevices(current);
      if (this.session !== current) return;
      this.loadingDevices = false;
      if (deviceOutcome.ok) {
        this.devices = deviceOutcome.devices;
        if (this.showActions) {
          const updated = DeviceIdentity.findDevice(this.devices, this.actionDevice.deviceId);
          if (updated !== undefined) this.actionDevice = updated;
        }
        this.deviceError = '';
        Store.saveDevices(this.devices);
        Store.setNumber('devices_synced_at', Date.now());
        Store.setNumber('devices_cooldown_until', 0);
      } else {
        this.deviceError = deviceOutcome.message;
        if (deviceOutcome.rateLimited) {
          Store.setNumber('devices_cooldown_until', Date.now() + 300000);
          this.loadingApps = false;
          if (this.devices.length === 0) {
            this.appError = deviceOutcome.message;
          } else {
            // Cached devices are still perfectly usable; a background 429 is
            // not worth a warning banner.
            this.deviceError = '';
            this.appError = '';
          }
          return;
        }
      }

      const appOutcome = await OsmiumApi.fetchQuickApps(current);
      if (this.session !== current) return;
      this.loadingApps = false;
      if (appOutcome.ok) {
        this.apps = appOutcome.apps;
        this.appError = '';
      } else {
        this.appError = appOutcome.message;
      }
    } catch (e) {
      const err = e as Error;
      console.info('Osmium reload failed: ' + (err.message === undefined ? 'unknown' : err.message));
      this.loadingDevices = false;
      this.loadingApps = false;
      this.deviceError = '设备数据解析失败，请稍后重试';
      this.appError = '快捷启动数据解析失败，请稍后重试';
    }
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message, duration: 2200 });
  }

  private openExternal(url: string): void {
    const context = getContext(this) as common.UIAbilityContext;
    context.openLink(url).catch(() => {
      this.toast(this.tr('无法打开链接'));
    });
  }

  private openSession(deviceId: string, deviceName: string, accessCode: string, sameAccount: boolean,
    viewOnly: boolean = false, quickApp: QuickApp | null = null): void {
    const known = DeviceIdentity.findOnlineDevice(this.devices, deviceId);
    if (known?.allowRemote === false) return;
    const entry = new HistoryEntry();
    entry.deviceId = deviceId;
    entry.deviceName = deviceName;
    entry.sameAccount = sameAccount && (accessCode.trim().length === 0 ||
      DeviceIdentity.findDevice(this.devices, deviceId) !== undefined);
    entry.lastConnectedAt = Math.floor(Date.now() / 1000);
    Store.addHistory(entry);
    this.history = Store.loadHistory();

    const params = new SessionParams();
    params.deviceId = deviceId;
    params.deviceName = deviceName;
    params.accessCode = accessCode;
    params.sameAccount = sameAccount;
    params.viewOnly = viewOnly || known?.allowInput === false;
    params.quickApp = quickApp;
    router.pushUrl({ url: 'pages/SessionPage', params: params });
  }

  private launchApp(selected: QuickApp): void {
    // A tile can survive a refresh that changes its executable or permissions.
    const app = this.apps.find((item: QuickApp) =>
      item.id === selected.id && item.deviceId === selected.deviceId);
    const host = DeviceIdentity.findDevice(this.devices, selected.deviceId);
    if (!app || !host || !QuickApp.canLaunch(app, host, this.session?.userId ?? '')) {
      this.toast(this.tr('无法启动所选应用'));
      return;
    }
    this.openSession(app.deviceId, host.displayName(), '', true, !host.allowInput, app);
  }

  private connectDevice(device: Device): void {
    if (!device.isOnline || !device.allowRemote) return;
    this.openSession(device.deviceId, device.displayName(), '', true, !device.allowInput);
  }

  private openActions(device: Device): void {
    this.actionDevice = device;
    this.renaming = false;
    this.editingAnnotations = false;
    this.renameText = device.displayName();
    this.showActions = true;
  }

  private removeHistory(entry: HistoryEntry): void {
    const next: HistoryEntry[] = [];
    for (let i = 0; i < this.history.length; i++) {
      if (this.history[i].deviceId !== entry.deviceId) {
        next.push(this.history[i]);
      }
    }
    Store.saveHistory(next);
    this.history = next;
  }

  private themeLabel(): string {
    if (this.themeMode === 'light') {
      return this.tr('浅色');
    }
    if (this.themeMode === 'dark') {
      return this.tr('深色');
    }
    return this.tr('跟随系统');
  }

  private cycleTheme(): void {
    let next = 'system';
    if (this.themeMode === 'system') {
      next = 'light';
    } else if (this.themeMode === 'light') {
      next = 'dark';
    } else {
      next = 'system';
    }
    const context = getContext(this) as common.UIAbilityContext;
    ThemeManager.apply(next, context);
  }

  private showSignedOut(): void {
    this.session = null;
    this.loadingDevices = false;
    this.loadingApps = false;
    this.devices = [];
    this.apps = [];
    this.history = [];
    this.showActions = false;
    this.showLogin = true;
  }

  private logout(): void {
    AlertDialog.show({
      title: this.tr('退出登录'),
      message: this.tr('退出后本机将清除账号令牌，设备列表需要重新登录后同步。'),
      autoCancel: true,
      primaryButton: {
        value: this.tr('取消'),
        action: () => {
        }
      },
      secondaryButton: {
        value: this.tr('退出'),
        fontColor: C.red,
        action: () => {
          Store.saveSession(null);
          Store.clearDevices();
          this.showSignedOut();
          this.syncSystemBars();
          this.toast(this.tr('已退出登录'));
        }
      }
    });
  }

  private async saveDeviceAnnotations(): Promise<void> {
    const session = this.session;
    if (session === null || session.isDemo || this.savingAnnotations) return;
    const deviceId = this.actionDevice.deviceId;
    const note = this.annotationNote.replace(/\r\n?/g, '\n').trim();
    if (Array.from(note).length > deviceNoteLimit) {
      this.toast(this.trf('备注最多{0}个字符', deviceNoteLimit.toString()));
      return;
    }
    const color = this.annotationColor;
    this.savingAnnotations = true;
    try {
      const result = await OsmiumApi.updateDeviceAnnotations(session, deviceId, note, color);
      if (this.session?.userId !== session.userId) return;
      if (!result.ok) {
        this.toast(this.tr(result.message));
        return;
      }
      this.devices = this.devices.map((device: Device): Device => {
        if (device.deviceId === deviceId) {
          device.note = note;
          device.tagColor = color;
        }
        return device;
      });
      if (this.actionDevice.deviceId === deviceId) {
        this.actionDevice.note = note;
        this.actionDevice.tagColor = color;
        this.editingAnnotations = false;
      }
    } catch (_) {
      if (this.session?.userId === session.userId) this.toast(this.tr('保存失败，请稍后重试'));
    } finally {
      this.savingAnnotations = false;
    }
  }

  private async applyRename(): Promise<void> {
    const name = this.renameText.trim();
    if (name.length === 0) {
      this.toast(this.tr('设备名称不能为空'));
      return;
    }
    const current = this.session;
    if (current !== null) {
      const result = await OsmiumApi.renameDevice(current, this.actionDevice.deviceId, name);
      if (!result.ok) {
        this.toast(result.message);
        return;
      }
    }
    const next: Device[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      const device = this.devices[i];
      if (device.deviceId === this.actionDevice.deviceId) {
        device.customName = name;
        device.tags = device.buildTags();
      }
      next.push(device);
    }
    this.devices = next;
    this.actionDevice.customName = name;
    Store.saveDevices(this.devices);
    if (this.actionDevice.deviceId === DeviceIdentity.getDeviceId()) {
      // Keep the local identity in sync so the next signal registration and the
      // settings page both use the new name.
      DeviceIdentity.setDeviceName(name);
      Store.setBool('devices_dirty', true);
    }
    this.renaming = false;
    this.toast(this.tr('设备已重命名'));
  }

  private async powerDevice(): Promise<void> {
    const current = this.session;
    const action = this.actionDevice.isOnline ? 'shutdown' : 'wake';
    if (current !== null) {
      const result = await OsmiumApi.powerDevice(current, this.actionDevice.deviceId, action);
      if (!result.ok) {
        this.toast(result.message);
        return;
      }
    }
    this.toast(action === 'wake' ? this.tr('已发送开机指令') : this.tr('已发送关机指令'));
  }

  private confirmRemoteUpdate(): void {
    const session = this.session;
    const device = this.actionDevice;
    if (this.requestingRemoteUpdate || session === null || session.isDemo ||
      !device.isOnline || !device.supportsRemoteUpdate || device.deviceId === DeviceIdentity.getDeviceId()) return;
    this.showActions = false;
    AlertDialog.show({
      title: this.tr('远程更新'),
      message: this.trf('让{0}检查并安装最新可用版本？更新期间，该设备会暂时离线。', device.displayName()),
      autoCancel: true,
      primaryButton: { value: this.tr('取消'), action: () => {} },
      secondaryButton: {
        value: this.tr('远程更新'),
        action: () => { this.requestRemoteUpdate(session, device.deviceId); }
      }
    });
  }

  private async requestRemoteUpdate(session: AccountSession, deviceId: string): Promise<void> {
    if (this.requestingRemoteUpdate || this.session?.userId !== session.userId) return;
    this.requestingRemoteUpdate = true;
    try {
      const result = await OsmiumApi.requestDeviceUpdate(session, deviceId);
      if (this.session?.userId !== session.userId) return;
      switch (result) {
        case 'started': this.toast(this.tr('目标设备已启动更新。')); break;
        case 'current': this.toast(this.tr('目标设备已是最新可用版本。')); break;
        case 'busy': this.toast(this.tr('目标设备正在使用中，请等设备空闲后重试。')); break;
        case 'unavailable': this.toast(this.tr('目标设备已离线或暂不支持远程更新。')); break;
        case 'unconfirmed': this.toast(this.tr('未收到目标设备的确认，请稍后查看设备状态。')); break;
        default: this.toast(this.tr('未能启动远程更新，请稍后重试。'));
      }
    } finally {
      this.requestingRemoteUpdate = false;
    }
  }

  private removeDevice(): void {
    const device = this.actionDevice;
    AlertDialog.show({
      title: this.tr('移除设备'),
      message: this.trf('确定要从账号中移除「{0}」吗？此操作不会卸载主机端。', device.displayName()),
      autoCancel: true,
      primaryButton: {
        value: this.tr('取消'),
        action: () => {
        }
      },
      secondaryButton: {
        value: this.tr('移除'),
        fontColor: C.red,
        action: () => {
          this.performRemove(device);
        }
      }
    });
  }

  private async performRemove(device: Device): Promise<void> {
    const current = this.session;
    if (current !== null) {
      const result = await OsmiumApi.removeDevice(current, device.deviceId);
      if (!result.ok) {
        this.toast(result.message);
        return;
      }
    }
    const next: Device[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      if (this.devices[i].deviceId !== device.deviceId) {
        next.push(this.devices[i]);
      }
    }
    this.devices = next;
    Store.saveDevices(this.devices);
    this.showActions = false;
    this.toast(this.tr('设备已移除'));
  }

  private onLoginSuccess(session: AccountSession): void {
    this.session = session;
    this.history = Store.loadHistory();
    this.showLogin = false;
    this.syncSystemBars();
    this.toast(this.trf('欢迎回来，{0}', session.displayName()));
    this.reload(true);
  }

  @Builder
  sheetAction(icon: string, title: string, subtitle: string, accent: string, danger: boolean, action: () => void) {
    Row({ space: 12 }) {
      Stack() {
        AppIcon({
          name: icon,
          iconSize: 18,
          color: danger ? C.red : accent,
          strokeWidth: 1.9
        })
      }
      .width(40)
      .height(40)
      .borderRadius(13)
      .backgroundColor(danger ? C.redSoft(this.isDark) : C.brandSoft(this.isDark))

      Column({ space: 2 }) {
        Text(this.tr(title))
          .fontSize(15)
          .fontColor(danger ? C.red : C.text(this.isDark))
          .fontWeight(FontWeight.Medium)
        if (subtitle.length > 0) {
          Text(this.tr(subtitle))
            .fontSize(10.5)
            .fontColor(C.text3(this.isDark))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      AppIcon({ name: 'chevronRight', iconSize: 15, color: C.text3(this.isDark), strokeWidth: 2 })
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .onClick(action)
  }

  @Builder
  deviceSheet() {
    Column({ space: 6 }) {
      Row({ space: 12 }) {
        Stack() {
          AppIcon({
            name: this.actionDevice.isComputer() ? 'monitor' : 'phone',
            iconSize: 22,
            color: C.brand,
            strokeWidth: 1.7
          })
        }
        .width(48)
        .height(48)
        .borderRadius(12)
        .backgroundColor(C.brandSoft(this.isDark))

        Column({ space: 3 }) {
          Text(this.actionDevice.displayName())
            .fontSize(TextStyles.title)
            .fontWeight(FontWeight.Medium)
            .fontColor(C.text(this.isDark))
            .maxLines(1)
          Text(this.actionDevice.deviceId)
            .fontSize(TextStyles.tiny)
            .fontColor(C.text3(this.isDark))
            .letterSpacing(1)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Pill({
          text: this.actionDevice.isOnline ? '在线' : '离线',
          fg: this.actionDevice.isOnline ? C.green : C.text3(this.isDark),
          bg: this.actionDevice.isOnline ? C.greenSoft(this.isDark) : C.fill(this.isDark),
          dot: true
        })
      }
      .width('100%')
      .padding({ top: 8, bottom: 10 })

      Divider()
        .strokeWidth(0.7)
        .color(C.line(this.isDark))

      if (this.editingAnnotations) {
        Column({ space: 12 }) {
          TextArea({ text: this.annotationNote, placeholder: this.tr('设备备注') })
            .fontSize(TextStyles.body2)
            .fontColor(C.text(this.isDark))
            .backgroundColor(C.fill(this.isDark))
            .borderRadius(C.radiusSmall)
            .maxLength(deviceNoteLimit * 2)
            .height(90)
            .enabled(!this.savingAnnotations)
            .onChange((value: string) => { this.annotationNote = value; })
          Text(this.tr('标签颜色'))
            .fontColor(C.text(this.isDark))
            .fontSize(TextStyles.body2)
            .width('100%')
          Row({ space: 8 }) {
            ForEach(deviceAnnotationTags, (tag: string) => {
              Stack() {
                Circle()
                  .width(20)
                  .height(20)
                  .fill(deviceTagTint(tag, this.isDark, Color.Transparent))
              }
              .width(36)
              .height(36)
              .borderRadius(18)
              .border({ width: tag === this.annotationColor ? 2 : 1,
                color: tag === this.annotationColor ? C.brand : C.line(this.isDark) })
              .accessibilityText(this.tr(deviceTagLabel(tag)))
              .onClick(() => {
                if (!this.savingAnnotations) this.annotationColor = tag;
              })
            }, (tag: string) => tag + (this.annotationColor === tag ? ':selected' : ''))
          }
          .width('100%')
          Row({ space: 10 }) {
            Button(this.tr('取消'))
              .enabled(!this.savingAnnotations)
              .onClick(() => { this.editingAnnotations = false; })
            Button(this.tr('保存'))
              .enabled(!this.savingAnnotations)
              .onClick(() => { this.saveDeviceAnnotations(); })
          }
          .width('100%')
          .justifyContent(FlexAlign.End)
        }
        .width('100%')
        .padding({ top: 10, bottom: 6 })
      } else if (this.renaming) {
        Column({ space: 12 }) {
          Row() {
            Text(this.tr('重命名设备'))
              .fontSize(TextStyles.body2)
              .fontWeight(FontWeight.Medium)
              .fontColor(C.text(this.isDark))
              .layoutWeight(1)

            Text(this.tr('取消'))
              .fontSize(TextStyles.body2)
              .fontColor(C.text2(this.isDark))
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .onClick(() => {
                this.renaming = false;
              })

            Text(this.tr('保存'))
              .fontSize(TextStyles.body2)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .padding({ left: 16, right: 16, top: 7, bottom: 7 })
              .borderRadius(16)
              .backgroundColor(C.brand)
              .onClick(() => {
                this.applyRename();
              })
          }
          .width('100%')

          TextInput({ placeholder: this.tr('新的设备名称'), text: this.renameText })
            .placeholderColor(C.text3(this.isDark))
            .fontColor(C.text(this.isDark))
            .fontSize(TextStyles.body2)
            .height(48)
            .selectAll(true)
            .defaultFocus(true)
            .borderRadius(C.radiusSmall)
            .backgroundColor(C.fill(this.isDark))
            .onChange((value: string) => {
              this.renameText = value;
            })
            .onSubmit(() => {
              this.applyRename();
            })
        }
        .width('100%')
        .padding({ top: 10, bottom: 6 })
      } else {
        if (this.actionDevice.isOnline && this.actionDevice.allowRemote) {
          this.sheetAction('play', this.actionDevice.allowInput ? '连接到设备' : '开始观看',
            this.actionDevice.allowInput ? '开始远程桌面或游戏串流' : '仅观看', C.brand, false, () => {
              this.showActions = false;
              this.connectDevice(this.actionDevice);
            })
        }
        this.sheetAction('edit', '重命名设备', '仅修改本账号中的显示名称', C.brand, false, () => {
          this.renaming = true;
        })
        if (this.session !== null && !this.session.isDemo) {
          this.sheetAction('edit', '备注和颜色标签', '', C.brand, false, () => {
            this.annotationNote = this.actionDevice.note;
            this.annotationColor = this.actionDevice.tagColor;
            this.editingAnnotations = true;
          })
        }
        if (this.actionDevice.allowRemotePower) {
          this.sheetAction('power', this.actionDevice.isOnline ? '远程关机' : '远程开机',
            '通过主机端执行电源操作', C.brand, false, () => {
              this.powerDevice();
            })
        }
        if (this.actionDevice.isOnline && this.actionDevice.supportsRemoteUpdate &&
          this.actionDevice.deviceId !== DeviceIdentity.getDeviceId() && !this.requestingRemoteUpdate &&
          this.session !== null && !this.session.isDemo) {
          this.sheetAction('download', '远程更新', '检查并安装最新可用版本', C.brand, false, () => {
            this.confirmRemoteUpdate();
          })
        }
        this.sheetAction('trash', '移除设备', '从账号设备列表中删除', C.red, true, () => {
          this.removeDevice();
        })
      }

      Column()
        .width('100%')
        .height(10)
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 6, bottom: 16 })
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(C.bg(this.isDark))

      if (this.showLogin) {
        LoginView({
          isDark: this.isDark,
          onSuccess: (session: AccountSession) => this.onLoginSuccess(session)
        })
      } else {
        Stack({ alignContent: Alignment.Bottom }) {
          Column() {
            Swiper() {
              DevicesView({
                isDark: this.isDark,
                vpWidth: this.vpWidth,
                devices: this.devices,
                userName: this.session !== null ? this.session.displayName() : this.tr('访客'),
                avatarText: this.session !== null ? this.session.initial() : 'O',
                loading: this.loadingDevices,
                error: this.deviceError,
                onConnect: (device: Device) => this.connectDevice(device),
                onMore: (device: Device) => this.openActions(device),
                onAdd: () => router.pushUrl({ url: 'pages/AddDevicePage' }),
                onScan: () => router.pushUrl({ url: 'pages/QrScanPage' }),
                onHistory: () => {
                  this.tab = 2;
                },
                onRefresh: () => {
                  this.reload(true);
                },
                onLogin: () => {
                  this.showLogin = true;
                },
                onAccount: () => {
                  this.tab = 3;
                }
              })

              QuickLaunchView({
                userId: this.session?.userId ?? '',
                isDark: this.isDark,
                vpWidth: this.vpWidth,
                apps: this.apps,
                devices: this.devices,
                loading: this.loadingApps,
                error: this.appError,
                onLaunch: (app: QuickApp) => this.launchApp(app),
                onRefresh: () => {
                  this.reload(true);
                }
              })

              ConnectView({
                isDark: this.isDark,
                vpWidth: this.vpWidth,
                history: this.history,
                devices: this.devices,
                onConnect: (deviceId: string, accessCode: string, sameAccount: boolean) => {
                  this.openSession(deviceId, this.tr('远程设备'), accessCode, sameAccount);
                },
                onScan: () => router.pushUrl({ url: 'pages/QrScanPage' }),
                onRemoveHistory: (entry: HistoryEntry) => this.removeHistory(entry),
                onClearHistory: () => {
                  Store.clearHistory();
                  this.history = [];
                }
              })

              MeView({
                isDark: this.isDark,
                vpWidth: this.vpWidth,
                session: this.session,
                deviceCount: this.devices.length,
                appCount: this.apps.length,
                themeLabel: this.themeLabel(),
                onLogin: () => {
                  this.showLogin = true;
                },
                onLogout: () => this.logout(),
                onSettings: () => router.pushUrl({ url: 'pages/SettingsPage' }),
                onAbout: () => router.pushUrl({ url: 'pages/AboutPage' }),
                onTheme: () => this.cycleTheme(),
                onHelp: () => this.openExternal('https://github.com/OsmiumRemote/Osmium/issues')
              })
            }
            .index(this.tab)
            .loop(false)
            .indicator(false)
            .disableSwipe(true)
            .duration(300)
            .curve(Curve.EaseOut)
            .width('100%')
            .layoutWeight(1)
            .onChange((index: number) => {
              this.tab = index;
            })
          }
          .width('100%')
          .height('100%')
          .padding({ top: Layout.topInset(this.vpWidth) })

          BottomDock({
            active: this.tab,
            isDark: this.isDark,
            vpWidth: this.vpWidth,
            onSelect: (index: number) => {
              this.tab = index;
            }
          })
          .margin({ bottom: 14 })
        }
        .width('100%')
        .height('100%')
      }

      if (this.showSplash) {
        LaunchSplash({
          isDark: this.isDark,
          onDone: () => {
            this.showSplash = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showActions, this.deviceSheet(), {
      height: 430,
      dragBar: true,
      showClose: false,
      keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_RESIZE,
      backgroundColor: C.card(this.isDark),
      onDisappear: () => {
        this.showActions = false;
        this.renaming = false;
      }
    })
  }
}
