import { common } from '@kit.AbilityKit';
import { promptAction, router } from '@kit.ArkUI';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { PROTOCOL_VERSION } from '../common/ProtocolVersion';
import { T, Languages } from '../common/I18n';
import { IconButton, SectionHeader, SliderRow, ToggleRow, ValueRow } from '../components/Basics';
import { Store } from '../services/Store';
import { ThemeManager } from '../services/ThemeManager';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { OsmiumApi } from '../services/OsmiumApi';
import { Device, SessionParams } from '../models/Models';

@Entry
@Component
struct SettingsPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('themeMode') themeMode: string = 'system';
  @StorageLink('fps') fps: number = 60;
  @StorageLink('resolution') resolution: string = '1080p';
  @StorageLink('codec') codec: string = '自动';
  @StorageLink('bitrate') bitrate: string = '自动';
  @StorageLink('bitrateMbps') bitrateMbps: number = 0;
  @StorageLink('controlMode') controlMode: string = '屏幕点控';
  @StorageLink('hdr') hdr: boolean = false;
  @StorageLink('yuv444') yuv444: boolean = false;
  @StorageLink('relayOnly') relayOnly: boolean = false;
  @StorageLink('conservativeNat') conservativeNat: boolean = false;
  @StorageLink('autoKeyboard') autoKeyboard: boolean = true;
  @StorageLink('pinchZoom') pinchZoom: boolean = true;
  @StorageLink('magnifier') magnifier: boolean = true;
  @StorageLink('clipboard') clipboard: boolean = true;
  @StorageLink('haptics') haptics: boolean = true;
  @StorageLink('audio') audio: boolean = true;
  @StorageLink('remoteChat') remoteChat: boolean = true;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }
  @StorageLink('glassLevel') glassLevel: number = 2;
  @State pageWidth: number = 360;
  @State localName: string = '';
  @State showNameSheet: boolean = false;
  @State nameDraft: string = '';

  aboutToAppear(): void {
    this.localName = DeviceIdentity.getDeviceName();
  }

  private choose(options: string[], selected: number, apply: (value: string) => void): void {
    TextPickerDialog.show({
      range: options,
      selected: selected,
      onAccept: (result: TextPickerResult) => {
        if (typeof result.value === 'string') {
          apply(result.value);
        }
      }
    });
  }

  private indexOf(options: string[], value: string): number {
    for (let i = 0; i < options.length; i++) {
      if (options[i] === value) {
        return i;
      }
    }
    return 0;
  }

  private bitrateLabel(): string {
    if (this.bitrateMbps > 0.5) {
      return Math.round(this.bitrateMbps).toString() + ' Mbps';
    }
    return '自动';
  }

  private setTheme(mode: string): void {
    const context = getContext(this) as common.UIAbilityContext;
    ThemeManager.apply(mode, context);
  }

  private themeLabel(mode: string): string {
    if (mode === 'light') {
      return this.tr('浅色');
    }
    if (mode === 'dark') {
      return this.tr('深色');
    }
    return this.tr('跟随系统');
  }

  private languageLabel(): string {
    const option = Languages.all[Languages.indexOf(this.lang)];
    return option.native;
  }

  private setGlassLevel(level: number): void {
    this.glassLevel = level;
    Store.setNumber('glassLevel', level);
  }

  private openNameEditor(): void {
    this.nameDraft = this.localName;
    this.showNameSheet = true;
  }

  private async saveLocalName(): Promise<void> {
    const name = this.nameDraft.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: this.tr('设备名称不能为空') });
      return;
    }
    this.localName = name;
    DeviceIdentity.setDeviceName(name);
    this.showNameSheet = false;
    promptAction.showToast({ message: this.tr('本机名称已更新') });
    // Mark the device list dirty right away so returning to the home tab starts
    // a refresh even if the network rename is still in flight.
    Store.setBool('devices_dirty', true);

    const localId = DeviceIdentity.getDeviceId();
    // Update the cached list immediately so the new name is visible even if the
    // network rename is still in flight.
    const cached: Device[] = Store.loadDevices();
    let cachedChanged = false;
    for (let i = 0; i < cached.length; i++) {
      if (cached[i].deviceId === localId && cached[i].customName !== name) {
        cached[i].customName = name;
        cachedChanged = true;
      }
    }
    if (cachedChanged) {
      Store.saveDevices(cached);
    }

    const session = Store.loadSession();
    if (session !== null && !session.isDemo) {
      const result = await OsmiumApi.renameDevice(session, localId, name);
      if (result.ok) {
        const devices: Device[] = Store.loadDevices();
        for (let i = 0; i < devices.length; i++) {
          if (devices[i].deviceId === localId) {
            devices[i].customName = name;
          }
        }
        Store.saveDevices(devices);
      }
    }
    // Ask the device list to refresh from the server after the rename settles.
    Store.setBool('devices_dirty', true);
  }

  @Builder
  nameSheet() {
    Column({ space: 14 }) {
      Row() {
        Text(this.tr('本机名称'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(C.text(this.isDark))
          .layoutWeight(1)

        Text(this.tr('取消'))
          .fontSize(TextStyles.body2)
          .fontColor(C.text2(this.isDark))
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .onClick(() => {
            this.showNameSheet = false;
          })

        Text(this.tr('保存'))
          .fontSize(TextStyles.body2)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .padding({ left: 16, right: 16, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor(C.brand)
          .onClick(() => {
            this.saveLocalName();
          })
      }
      .width('100%')

      Text(this.tr('这台设备在账号设备列表和会话中显示的名称'))
        .fontSize(TextStyles.caption)
        .fontColor(C.text3(this.isDark))
        .lineHeight(18)
        .width('100%')

      TextInput({ placeholder: this.tr('请输入本机名称'), text: this.nameDraft })
        .placeholderColor(C.text3(this.isDark))
        .fontColor(C.text(this.isDark))
        .fontSize(TextStyles.body2)
        .height(48)
        .maxLength(32)
        .selectAll(true)
        .defaultFocus(true)
        .borderRadius(C.radiusSmall)
        .backgroundColor(C.fill(this.isDark))
        .onChange((value: string) => {
          this.nameDraft = value;
        })
        .onSubmit(() => {
          this.saveLocalName();
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 6, bottom: 16 })
  }

  @Builder
  glassRow(name: string, note: string, icon: string, level: number, last: boolean) {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(38)
          .height(38)
          .borderRadius(12)
          .backgroundColor(C.fill(this.isDark))
        AppIcon({
          name: icon,
          iconSize: 17,
          color: this.glassLevel === level ? C.brand : C.text2(this.isDark),
          strokeWidth: 1.9
        })
      }
      .width(38)
      .height(38)

      Column({ space: 2 }) {
        Text(this.tr(name))
          .fontSize(TextStyles.body)
          .fontWeight(this.glassLevel === level ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(C.text(this.isDark))
        Text(this.tr(note))
          .fontSize(TextStyles.tiny)
          .fontColor(C.text3(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(22)
          .height(22)
          .borderRadius(11)
          .backgroundColor(this.glassLevel === level ? C.brand : Color.Transparent)
          .border({
            width: this.glassLevel === level ? 0 : 1.4,
            color: this.isDark ? '#59616F' : '#C4CCD8'
          })
        if (this.glassLevel === level) {
          AppIcon({ name: 'check', iconSize: 12, color: Color.White, strokeWidth: 2.4 })
        }
      }
      .width(22)
      .height(22)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .backgroundColor(this.glassLevel === level
      ? (this.isDark ? '#2C2C2E' : '#F2F2F7')
      : Color.Transparent)
    .border({
      width: { bottom: last ? 0 : 0.5 },
      color: C.line(this.isDark)
    })
    .onClick(() => this.setGlassLevel(level))
  }

  @Builder
  themeSegment() {
    Row({ space: 4 }) {
      ForEach(['system', 'light', 'dark'], (mode: string) => {
        Row({ space: 5 }) {
          AppIcon({
            name: mode === 'system' ? 'phone' : (mode === 'light' ? 'sun' : 'moon'),
            iconSize: 15,
            color: this.themeMode === mode ? C.text(this.isDark) : C.text2(this.isDark),
            strokeWidth: 1.9
          })
          Text(this.themeLabel(mode))
            .fontSize(TextStyles.caption)
            .fontWeight(this.themeMode === mode ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.themeMode === mode ? C.text(this.isDark) : C.text2(this.isDark))
        }
        .layoutWeight(1)
        .height(38)
        .justifyContent(FlexAlign.Center)
        .borderRadius(9)
        .backgroundColor(this.themeMode === mode
          ? (this.isDark ? '#3A3A3C' : '#FFFFFF')
          : Color.Transparent)
        .shadow(this.themeMode === mode && !this.isDark
          ? { radius: 4, color: '#14000000', offsetX: 0, offsetY: 1 }
          : { radius: 0, color: Color.Transparent })
        .onClick(() => this.setTheme(mode))
      }, (mode: string) => mode)
    }
    .width('100%')
    .padding(3)
    .borderRadius(12)
    .backgroundColor(C.fill(this.isDark))
  }

  build() {
    Column() {
      Row() {
        IconButton({
          icon: 'arrowLeft',
          buttonSize: 40,
          fg: C.text(this.isDark),
          bg: C.fill(this.isDark),
          onTap: () => router.back()
        })
        Blank()
        Text(this.tr('设置'))
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(C.text(this.isDark))
        Blank()
        Column()
          .width(40)
          .height(40)
      }
      .width('100%')
      .padding({ left: C.pagePadding, right: C.pagePadding, top: Layout.topInset(this.pageWidth), bottom: 8 })

      Scroll() {
        Row() {
          Column() {
          Row() {
            SectionHeader({ title: '外观', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 8 })

          this.themeSegment()

          Column() {
            ValueRow({
              icon: 'globe',
              title: '语言',
              value: this.languageLabel(),
              isDark: this.isDark,
              showDivider: false,
              onTap: () => router.pushUrl({ url: 'pages/LanguagePage' })
            })
          }
          .width('100%')
          .margin({ top: 12 })
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Row() {
            SectionHeader({ title: '设备', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 24 })

          Column() {
            ValueRow({
              icon: 'phone',
              title: '本机名称',
              value: this.localName,
              isDark: this.isDark,
              showDivider: false,
              onTap: () => this.openNameEditor()
            })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Row() {
            SectionHeader({ title: '视觉效果', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 24 })

          Column() {
            this.glassRow('关闭', '最低功耗', 'power', 0, false)
            this.glassRow('流畅', '低功耗', 'bolt', 1, false)
            this.glassRow('均衡', '推荐', 'sparkles', 2, false)
            this.glassRow('精致', '最佳观感', 'star', 3, true)
            Row({ space: 6 }) {
              AppIcon({ name: 'info', iconSize: 12, color: C.text3(this.isDark), strokeWidth: 1.9 })
              Text(this.tr('特效等级与性能消耗') + ' · ' + this.tr('液态玻璃'))
                .fontSize(TextStyles.tiny)
                .fontColor(C.text3(this.isDark))
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 2, bottom: 14 })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Row() {
            SectionHeader({ title: '串流质量', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 24 })

          Column() {
            ValueRow({
              icon: 'video',
              title: '分辨率',
              value: this.resolution,
              isDark: this.isDark,
              onTap: () => this.choose(['720p', '1080p', '2K', '4K'], this.indexOf(['720p', '1080p', '2K', '4K'], this.resolution), (value: string) => {
                this.resolution = value;
                Store.setString('resolution', value);
              })
            })
            ValueRow({
              icon: 'timer',
              title: '帧率',
              value: Math.round(this.fps).toString() + ' FPS',
              isDark: this.isDark,
              onTap: () => {
                const options = ['30', '60', '90', '120', '144', '165', SessionParams.maxStreamFps.toString()];
                this.choose(options, this.indexOf(options, Math.round(this.fps).toString()), (value: string) => {
                  const parsed = Number(value);
                  this.fps = Number.isNaN(parsed) ? 60 : parsed;
                  Store.setNumber('fps', this.fps);
                });
              }
            })
            ValueRow({
              icon: 'cpu',
              title: '编解码器',
              value: this.codec,
              isDark: this.isDark,
              onTap: () => this.choose(['自动', 'H.264', 'H.265', 'AV1'], this.indexOf(['自动', 'H.264', 'H.265', 'AV1'], this.codec), (value: string) => {
                this.codec = value;
                Store.setString('codec', value);
              })
            })
            ValueRow({
              icon: 'signal',
              title: '码率上限',
              value: this.bitrateLabel(),
              isDark: this.isDark,
              onTap: () => {
                const options = ['自动', '10 Mbps', '20 Mbps', '50 Mbps', '80 Mbps'];
                this.choose(options, this.indexOf(options, this.bitrate), (value: string) => {
                  this.bitrate = value;
                  this.bitrateMbps = value === '自动' ? 0 : Number(value.replace(' Mbps', ''));
                  Store.setString('bitrate', value);
                  Store.setNumber('bitrateMbps', this.bitrateMbps);
                });
              }
            })
            ToggleRow({
              icon: 'sun',
              title: 'HDR 输出',
              subtitle: '需要主机与显示器支持 HDR',
              accent: C.orange,
              isOn: this.hdr,
              isDark: this.isDark,
              onToggle: (value: boolean) => {
                this.hdr = value;
                Store.setBool('hdr', value);
              }
            })
            ToggleRow({
              icon: 'palette',
              title: 'YUV 4:4:4',
              subtitle: '更清晰的文字，占用更高带宽',
              accent: C.purple,
              isOn: this.yuv444,
              isDark: this.isDark,
              showDivider: false,
              onToggle: (value: boolean) => {
                this.yuv444 = value;
                Store.setBool('yuv444', value);
              }
            })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Row() {
            SectionHeader({ title: '自定义帧率与画质', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 24 })

          Column() {
            SliderRow({
              icon: 'timer',
              title: '帧率上限',
              valueText: Math.round(this.fps).toString() + ' FPS',
              value: this.fps,
              minValue: 24,
              maxValue: SessionParams.maxStreamFps,
              step: 1,
              accent: C.brand,
              isDark: this.isDark,
              onValue: (next: number) => {
                const value = Math.round(next);
                this.fps = value;
                Store.setNumber('fps', value);
              }
            })
            SliderRow({
              icon: 'signal',
              title: '码率上限',
              valueText: this.bitrateMbps < 0.5 ? '自动' : Math.round(this.bitrateMbps).toString() + ' Mbps',
              value: this.bitrateMbps,
              minValue: 0,
              maxValue: 100,
              step: 1,
              accent: C.green,
              isDark: this.isDark,
              onValue: (next: number) => {
                const value = Math.round(next);
                this.bitrateMbps = value;
                Store.setNumber('bitrateMbps', value);
                Store.setString('bitrate', value === 0 ? '自动' : value.toString() + ' Mbps');
              }
            })
            Row({ space: 6 }) {
              AppIcon({ name: 'info', iconSize: 12, color: C.text3(this.isDark), strokeWidth: 1.9 })
              Text(this.tr('码率设为 0 时由主机按分辨率与帧率自动协商；数值越高画面越清晰，也越占带宽。'))
                .fontSize(TextStyles.tiny)
                .fontColor(C.text3(this.isDark))
                .layoutWeight(1)
                .lineHeight(17)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 2, bottom: 14 })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Row() {
            SectionHeader({ title: '网络', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 24 })

          Column() {
            ToggleRow({
              icon: 'route',
              title: '仅使用中继',
              subtitle: '此版本仅支持直连，无法使用中继',
              accent: C.brand,
              isOn: this.relayOnly,
              isDark: this.isDark,
              onToggle: (value: boolean) => {
                if (!value) Store.setBool('relayOnly', false);
              }
            })
            .enabled(this.relayOnly)
            ToggleRow({
              icon: 'shield',
              title: '保守 NAT 模式',
              subtitle: '提高复杂网络下的连接成功率',
              accent: C.green,
              isOn: this.conservativeNat,
              isDark: this.isDark,
              onToggle: (value: boolean) => {
                this.conservativeNat = value;
                Store.setBool('conservativeNat', value);
              }
            })
            ValueRow({
              icon: 'cloud',
              title: '信令服务器',
              value: 'api.osmiumremote.org',
              isDark: this.isDark,
              showDivider: false,
              onTap: () => promptAction.showToast({ message: this.tr('服务器地址由 Osmium 官方提供') })
            })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Row() {
            SectionHeader({ title: '控制与输入', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 24 })

          Column() {
            ValueRow({
              icon: 'mouse',
              title: '控制模式',
              value: this.controlMode,
              isDark: this.isDark,
              onTap: () => this.choose(['屏幕点控', '触控板', '虚拟手柄'], this.indexOf(['屏幕点控', '触控板', '虚拟手柄'], this.controlMode), (value: string) => {
                this.controlMode = value;
                Store.setString('controlMode', value);
              })
            })
            ToggleRow({
              icon: 'keyboard',
              title: '自动弹出键盘',
              subtitle: '聚焦输入框时自动显示虚拟键盘',
              accent: C.brand,
              isOn: this.autoKeyboard,
              isDark: this.isDark,
              onToggle: (value: boolean) => {
                this.autoKeyboard = value;
                Store.setBool('autoKeyboard', value);
              }
            })
            ToggleRow({
              icon: 'expand',
              title: '双指缩放',
              subtitle: '在串流画面中捏合缩放',
              accent: C.cyan,
              isOn: this.pinchZoom,
              isDark: this.isDark,
              onToggle: (value: boolean) => {
                this.pinchZoom = value;
                Store.setBool('pinchZoom', value);
              }
            })
            ToggleRow({
              icon: 'search',
              title: '放大镜',
              subtitle: '长按画面局部放大查看',
              accent: C.purple,
              isOn: this.magnifier,
              isDark: this.isDark,
              onToggle: (value: boolean) => {
                this.magnifier = value;
                Store.setBool('magnifier', value);
              }
            })
            ToggleRow({
              icon: 'copy',
              title: '剪贴板同步',
              subtitle: '设备之间双向同步文本',
              accent: C.orange,
              isOn: this.clipboard,
              isDark: this.isDark,
              onToggle: (value: boolean) => {
                this.clipboard = value;
                Store.setBool('clipboard', value);
              }
            })
            ToggleRow({
              icon: 'hand',
              title: '触觉反馈',
              subtitle: '操作时提供轻微振动',
              accent: C.green,
              isOn: this.haptics,
              isDark: this.isDark,
              showDivider: false,
              onToggle: (value: boolean) => {
                this.haptics = value;
                Store.setBool('haptics', value);
              }
            })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Row() {
            SectionHeader({ title: '音频', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 24 })

          Column() {
            ToggleRow({
              icon: 'volume',
              title: '音频转发',
              subtitle: '将远端系统声音播放到本机',
              accent: C.green,
              isOn: this.audio,
              isDark: this.isDark,
              onToggle: (value: boolean) => {
                this.audio = value;
                Store.setBool('audio', value);
              }
            })
            ToggleRow({
              icon: 'mic',
              title: '远程语音',
              subtitle: '允许主机端麦克风输入',
              accent: C.pink,
              isOn: this.remoteChat,
              isDark: this.isDark,
              showDivider: false,
              onToggle: (value: boolean) => {
                this.remoteChat = value;
                Store.setBool('remoteChat', value);
              }
            })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Row() {
            SectionHeader({ title: '数据', isDark: this.isDark })
          }
          .width('100%')
          .margin({ top: 24 })

          Column() {
            ValueRow({
              icon: 'trash',
              title: '清除连接历史',
              isDark: this.isDark,
              danger: true,
              onTap: () => {
                Store.clearHistory();
                promptAction.showToast({ message: this.tr('连接历史已清除') });
              }
            })
            ValueRow({
              icon: 'refresh',
              title: '恢复默认设置',
              isDark: this.isDark,
              danger: true,
              showDivider: false,
              onTap: () => {
                AlertDialog.show({
                  title: this.tr('恢复默认设置'),
                  message: this.tr('将重置所有串流、控制与外观偏好，账号与设备不会受影响。'),
                  autoCancel: true,
                  primaryButton: {
                    value: this.tr('取消'),
                    action: () => {
                    }
                  },
                  secondaryButton: {
                    value: this.tr('恢复'),
                    fontColor: C.red,
                    action: () => {
                      Store.resetSettings();
                      const context = getContext(this) as common.UIAbilityContext;
                      ThemeManager.apply('system', context);
                      promptAction.showToast({ message: this.tr('已恢复默认设置') });
                    }
                  }
                });
              }
            })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.7, color: C.line(this.isDark) })
          .clip(true)

          Column({ space: 4 }) {
            Text('Osmium HarmonyOS Client - v' + PROTOCOL_VERSION)
              .fontSize(10.5)
              .fontColor(C.text3(this.isDark))
            Text(this.tr('设置会即时保存到本机'))
              .fontSize(10)
              .fontColor(C.text3(this.isDark))
          }
          .width('100%')
          .margin({ top: 24, bottom: 40 })
          }
          .width('100%')
          .constraintSize({ maxWidth: Layout.formMax(this.pageWidth) })
          .padding({ left: C.pagePadding, right: C.pagePadding, top: 8 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
      }
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C.bg(this.isDark))
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.pageWidth = Number(newArea.width);
    })
    .bindSheet($$this.showNameSheet, this.nameSheet(), {
      height: 300,
      dragBar: true,
      showClose: false,
      keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_RESIZE,
      backgroundColor: C.card(this.isDark),
      onDisappear: () => {
        this.showNameSheet = false;
      }
    })
  }
}
