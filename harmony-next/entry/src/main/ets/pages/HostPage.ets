import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { display, promptAction, router } from '@kit.ArkUI';
import { accessibility } from '@kit.AccessibilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { NavHeader, SectionHeader, ToggleRow, ValueRow } from '../components/Basics';
import { Store } from '../services/Store';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { HostService } from '../services/HostService';
import { requestHostTap } from '../services/AccessibilityBridge';

/**
 * 鸿蒙被控: turns this phone or tablet into an Osmium host.
 *
 * Everything on this page talks to a real system API:
 *  - the switch rewrites the signaling registration so the account sees the
 *    device as remote-enabled;
 *  - video is delivered by the platform screen capture pipeline after the
 *    user grants ohos.permission.CUSTOM_SCREEN_CAPTURE;
 *  - pointer injection is replayed through the Osmium accessibility extension.
 */
@Entry
@Component
struct HostPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';
  @StorageLink('hostState') hostState: string = 'off';
  @StorageLink('hostDetail') hostDetail: string = '';
  @StorageLink('hostDeviceCode') hostDeviceCode: string = '';
  @StorageLink('hostLastClient') hostLastClient: string = '';
  @StorageLink('hostAccessCode') accessCode: string = '';
  @StorageLink('hostVideoSize') videoSize: string = '';
  @StorageLink('hostVideoFps') videoFps: number = 0;
  @StorageLink('hostVideoKbps') videoKbps: number = 0;
  @StorageLink('hostRoute') hostRoute: string = '';
  @StorageLink('a11yConnected') a11yConnected: boolean = false;

  @State allowed: boolean = false;
  @State pageWidth: number = 360;
  @State capturing: boolean = false;
  @State captureGranted: boolean = false;
  @State showTapLayer: boolean = false;
  @State tapCount: number = 0;
  @State a11ySystemOpen: boolean = false;
  @State a11yInstalled: boolean = false;
  @State a11yEnabled: boolean = false;

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  aboutToAppear(): void {
    this.allowed = Store.getBool('host_allowed', false);
    this.refreshA11y();
    HostService.shared().start();
    this.accessCode = HostService.shared().accessCode();
    this.readCapturePermission();
  }

  onPageShow(): void {
    this.refreshA11y();
    this.readCapturePermission();
  }

  private refreshA11y(): void {
    try {
      this.a11ySystemOpen = accessibility.isOpenAccessibilitySync();
    } catch (e) {
      this.a11ySystemOpen = false;
    }
    this.a11yEnabled = false;
    // The service only shows up once the system has indexed our
    // accessibility extension; logging the ids makes support reports clear.
    try {
      const list = accessibility.getAccessibilityExtensionListSync('all', 'install');
      let ids = '';
      for (let i = 0; i < list.length; i++) {
        if (list[i].bundleName === 'org.osmiumremote.harmony') {
          this.a11yInstalled = true;
        }
        ids = ids + list[i].id + ';';
      }
      hilog.info(0x0000, 'OsmiumA11y', 'installed=%{public}d list=%{public}s', list.length, ids);
    } catch (e) {
      this.a11yInstalled = false;
    }
    try {
      const enabled = accessibility.getAccessibilityExtensionListSync('all', 'enable');
      for (let i = 0; i < enabled.length; i++) {
        if (enabled[i].bundleName === 'org.osmiumremote.harmony') {
          this.a11yEnabled = true;
        }
      }
    } catch (e) {
      this.a11yEnabled = false;
    }
    this.a11yConnected = this.a11yEnabled;
  }

  private stateText(): string {
    if (this.hostState === 'streaming') {
      return this.tr('被控会话进行中');
    }
    if (this.hostState === 'online') {
      return this.tr('被控端已上线');
    }
    if (this.hostState === 'connecting') {
      return this.tr('正在连接信令服务器');
    }
    if (this.hostState === 'request') {
      return this.tr('收到连接请求');
    }
    if (this.hostState === 'unavailable') {
      return this.tr('请先登录 Osmium 账号');
    }
    if (this.hostState === 'error') {
      return this.hostDetail.length > 0 ? this.hostDetail : this.tr('被控服务异常');
    }
    return this.tr('远程控制未开启');
  }

  private stateColor(): ResourceColor {
    if (this.hostState === 'streaming' || this.hostState === 'online') {
      return C.green;
    }
    if (this.hostState === 'error') {
      return C.red;
    }
    if (this.hostState === 'request' || this.hostState === 'connecting') {
      return C.orange;
    }
    return C.text3(this.isDark);
  }

  private copyCode(): void {
    const code = this.hostDeviceCode.length > 0
      ? this.hostDeviceCode : DeviceIdentity.format(DeviceIdentity.getDeviceId());
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        promptAction.showToast({ message: this.tr('设备码已复制') });
      }).catch(() => {
        promptAction.showToast({ message: this.tr('无法写入剪贴板') });
      });
    } catch (e) {
      promptAction.showToast({ message: this.tr('无法写入剪贴板') });
    }
  }

  private copyAccessCode(): void {
    const code = this.accessCode.length > 0 ? this.accessCode : HostService.shared().accessCode();
    this.accessCode = code;
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        promptAction.showToast({ message: this.tr('访问码已复制') });
      }).catch(() => {
        promptAction.showToast({ message: this.tr('无法写入剪贴板') });
      });
    } catch (e) {
      promptAction.showToast({ message: this.tr('无法写入剪贴板') });
    }
  }

  private rotateAccessCode(): void {
    this.accessCode = HostService.shared().regenerateAccessCode();
  }

  private async readCapturePermission(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const manager = abilityAccessCtrl.createAtManager();
      const token = await manager.checkAccessToken(context.applicationInfo.accessTokenId,
        'ohos.permission.CUSTOM_SCREEN_CAPTURE' as Permissions);
      this.captureGranted = token === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      this.captureGranted = false;
    }
  }

  private async requestCapture(): Promise<void> {
    this.capturing = true;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const manager = abilityAccessCtrl.createAtManager();
      const result = await manager.requestPermissionsFromUser(context,
        ['ohos.permission.CUSTOM_SCREEN_CAPTURE' as Permissions]);
      const granted = result.authResults.length > 0 && result.authResults[0] === 0;
      this.captureGranted = granted;
      if (!granted) {
        promptAction.showToast({ message: this.tr('未获得屏幕采集权限') });
      }
    } catch (e) {
      promptAction.showToast({ message: this.tr('屏幕采集失败') });
    } finally {
      this.capturing = false;
    }
  }

  private openAccessibilitySettings(): void {
    const context = getContext(this) as common.UIAbilityContext;
    // The Settings app only exposes the Accessibility page through its
    // `accessibility_feature` deep link; the bare action lands on the home page.
    context.startAbility({
      bundleName: 'com.huawei.hmos.settings',
      abilityName: 'com.huawei.hmos.settings.MainAbility',
      uri: 'accessibility_feature'
    }).catch(() => {
      context.startAbility({ action: 'ohos.settings.accessibility' }).catch(() => {
        promptAction.showToast({ message: this.tr('请在系统设置中手动开启 Osmium 的辅助功能') });
      });
    });
  }

  private startTapTest(): void {
    if (!this.a11yEnabled) {
      promptAction.showToast({ message: this.tr('请先在系统设置中开启 Osmium 的辅助功能') });
      this.openAccessibilitySettings();
      return;
    }
    this.tapCount = 0;
    this.showTapLayer = true;
    setTimeout(() => {
      if (!this.showTapLayer) {
        return;
      }
      const info = display.getDefaultDisplaySync();
      const x = Math.floor(info.width / 2);
      const y = Math.floor(info.height / 2);
      requestHostTap(x, y).then((ok: boolean) => {
        if (!ok) {
          this.showTapLayer = false;
          promptAction.showToast({ message: this.tr('指针注入失败，请确认辅助功能已启用') });
        }
      });
      setTimeout(() => {
        this.showTapLayer = false;
      }, 6000);
    }, 700);
  }

  @Builder
  statusPill() {
    Row({ space: 6 }) {
      Circle()
        .width(6)
        .height(6)
        .fill(this.stateColor())
      Text(this.stateText())
        .fontSize(TextStyles.tiny)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.stateColor())
        .maxLines(2)
    }
    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
    .borderRadius(20)
    .backgroundColor(C.fill(this.isDark))
  }

  @Builder
  hudChip(icon: string, text: string) {
    Row({ space: 5 }) {
      AppIcon({ name: icon, iconSize: 13, color: C.text3(this.isDark), strokeWidth: 2 })
      Text(text)
        .fontSize(TextStyles.tiny)
        .fontColor(C.text2(this.isDark))
    }
    .padding({ left: 9, right: 9, top: 4, bottom: 4 })
    .borderRadius(12)
    .backgroundColor(C.fill(this.isDark))
  }

  @Builder
  accessCodeCard() {
    Column({ space: 10 }) {
      Row() {
        Column({ space: 3 }) {
          Text(this.tr('临时访问码'))
            .fontSize(TextStyles.body)
            .fontWeight(FontWeight.Medium)
            .fontColor(C.text(this.isDark))
          Text(this.tr('不同账号的设备可输入此访问码连接本机'))
            .fontSize(TextStyles.tiny)
            .fontColor(C.text3(this.isDark))
            .lineHeight(16)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 4 }) {
          AppIcon({ name: 'refresh', iconSize: 14, color: C.brandText(this.isDark), strokeWidth: 2 })
          Text(this.tr('换一个'))
            .fontSize(TextStyles.tiny)
            .fontColor(C.brandText(this.isDark))
        }
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(14)
        .backgroundColor(C.brandSoft(this.isDark))
        .onClick(() => this.rotateAccessCode())
      }
      .width('100%')

      Row({ space: 12 }) {
        Text(this.accessCode.length > 0 ? this.accessCode : '——————')
          .fontSize(30)
          .fontWeight(FontWeight.Bold)
          .fontColor(C.text(this.isDark))
          .letterSpacing(8)
          .layoutWeight(1)

        Row({ space: 6 }) {
          AppIcon({ name: 'copy', iconSize: 15, color: C.onBrand, strokeWidth: 2 })
          Text(this.tr('复制'))
            .fontSize(TextStyles.body2)
            .fontWeight(FontWeight.Medium)
            .fontColor(C.onBrand)
        }
        .height(36)
        .padding({ left: 14, right: 14 })
        .borderRadius(18)
        .backgroundColor(C.brand)
        .onClick(() => this.copyAccessCode())
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(C.radius)
    .backgroundColor(C.card(this.isDark))
  }

  @Builder
  heroCard() {
    Column({ space: 0 }) {
      Row() {
        Column({ space: 6 }) {
          Text(this.tr('鸿蒙被控'))
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(C.text(this.isDark))
          Text(this.tr('同一账号下的其他设备可以直接连接本机'))
            .fontSize(TextStyles.body2)
            .fontColor(C.text3(this.isDark))
            .lineHeight(20)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Stack() {
          AppIcon({ name: 'devices', iconSize: 24, color: C.text2(this.isDark), strokeWidth: 1.7 })
        }
        .width(50)
        .height(50)
        .borderRadius(16)
        .backgroundColor(C.fill(this.isDark))
      }
      .width('100%')

      Row() {
        this.statusPill()
        Blank()
        if (this.hostState === 'online' || this.hostState === 'request') {
          Row({ space: 5 }) {
            AppIcon({ name: 'key', iconSize: 13, color: C.text3(this.isDark), strokeWidth: 2 })
            Text(this.hostDeviceCode.length > 0
              ? this.hostDeviceCode : DeviceIdentity.format(DeviceIdentity.getDeviceId()))
              .fontSize(TextStyles.body2)
              .fontColor(C.text2(this.isDark))
            AppIcon({ name: 'copy', iconSize: 14, color: C.text3(this.isDark), strokeWidth: 1.9 })
          }
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(20)
          .backgroundColor(C.fill(this.isDark))
          .onClick(() => this.copyCode())
        }
      }
      .width('100%')
      .margin({ top: 14 })

      if (this.hostState === 'streaming') {
        Row({ space: 8 }) {
          if (this.videoSize.length > 0) {
            this.hudChip('video', this.videoSize)
          }
          if (this.videoFps > 0) {
            this.hudChip('signal', this.videoFps.toString() + ' fps')
          }
          if (this.videoKbps > 0) {
            this.hudChip('wifi', (this.videoKbps / 1000).toFixed(1) + ' Mbps')
          }
        }
        .width('100%')
        .margin({ top: 12 })
      }

      if (this.hostLastClient.length > 0) {
        Row({ space: 8 }) {
          AppIcon({ name: 'user', iconSize: 15, color: C.text3(this.isDark), strokeWidth: 1.9 })
          Text(this.tr('最近一次请求') + '：' + this.hostLastClient)
            .fontSize(TextStyles.tiny)
            .fontColor(C.text3(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .margin({ top: 10 })
      }
    }
    .width('100%')
    .padding(20)
    .borderRadius(C.radius)
    .backgroundColor(C.card(this.isDark))
  }

  @Builder
  permissionRow(icon: string, title: string, value: string, ok: boolean, action: () => void) {
    Row({ space: 14 }) {
      AppIcon({ name: icon, iconSize: 20, color: C.text2(this.isDark), strokeWidth: 1.8 })

      Text(this.tr(title))
        .fontSize(TextStyles.body)
        .fontColor(C.text(this.isDark))
        .layoutWeight(1)

      Text(this.tr(value))
        .fontSize(TextStyles.body2)
        .fontColor(ok ? C.green : C.orange)

      AppIcon({ name: 'chevronRight', iconSize: 16, color: C.text4(this.isDark), strokeWidth: 2 })
    }
    .width('100%')
    .height(56)
    .padding({ left: 16, right: 14 })
    .onClick(action)
  }

  /**
   * Status rows read the state directly instead of receiving it as builder
   * arguments: ArkUI only refreshes builders whose parameters are passed by
   * reference, so a value argument would stay frozen after a permission change.
   */
  @Builder
  captureRow() {
    Row({ space: 14 }) {
      AppIcon({ name: 'video', iconSize: 20, color: C.text2(this.isDark), strokeWidth: 1.8 })
      Text(this.tr('屏幕采集权限'))
        .fontSize(TextStyles.body)
        .fontColor(C.text(this.isDark))
        .layoutWeight(1)
      Text(this.tr(this.captureGranted ? '已授权' : '未授权'))
        .fontSize(TextStyles.body2)
        .fontColor(this.captureGranted ? C.green : C.orange)
      AppIcon({ name: 'chevronRight', iconSize: 16, color: C.text4(this.isDark), strokeWidth: 2 })
    }
    .width('100%')
    .height(56)
    .padding({ left: 16, right: 14 })
    .onClick(() => this.requestCapture())
  }

  @Builder
  a11yRow() {
    Row({ space: 14 }) {
      AppIcon({ name: 'mouse', iconSize: 20, color: C.text2(this.isDark), strokeWidth: 1.8 })
      Text(this.tr('辅助功能服务'))
        .fontSize(TextStyles.body)
        .fontColor(C.text(this.isDark))
        .layoutWeight(1)
      Text(this.tr(this.a11yConnected ? '已连接' : (this.a11ySystemOpen ? '未连接' : '未开启')))
        .fontSize(TextStyles.body2)
        .fontColor(this.a11yConnected ? C.green : C.orange)
      AppIcon({ name: 'chevronRight', iconSize: 16, color: C.text4(this.isDark), strokeWidth: 2 })
    }
    .width('100%')
    .height(56)
    .padding({ left: 16, right: 14 })
    .onClick(() => this.openAccessibilitySettings())
  }

  @Builder
  tapTestRow() {
    Row({ space: 14 }) {
      AppIcon({ name: 'cursor', iconSize: 20, color: C.text2(this.isDark), strokeWidth: 1.8 })
      Text(this.tr('测试指针注入'))
        .fontSize(TextStyles.body)
        .fontColor(C.text(this.isDark))
        .layoutWeight(1)
      Text(this.tapCount > 0 ? ('已注入 ' + this.tapCount.toString() + ' 次') : this.tr('未测试'))
        .fontSize(TextStyles.body2)
        .fontColor(this.tapCount > 0 ? C.green : C.text3(this.isDark))
      AppIcon({ name: 'chevronRight', iconSize: 16, color: C.text4(this.isDark), strokeWidth: 2 })
    }
    .width('100%')
    .height(56)
    .padding({ left: 16, right: 14 })
    .onClick(() => this.startTapTest())
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        Row() {
          NavHeader({
            title: '鸿蒙被控',
            isDark: this.isDark,
            onBack: () => router.back()
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: Layout.topInset(this.pageWidth) })

        Scroll() {
          Row() {
            Column() {
              this.heroCard()

              Column() {
                ToggleRow({
                  icon: 'shield',
                  title: '允许远程控制',
                  subtitle: '开启后本机会注册为可被控设备',
                  isOn: this.allowed,
                  isDark: this.isDark,
                  showDivider: false,
                  onToggle: (value: boolean) => {
                    this.allowed = value;
                    HostService.shared().setAllowed(value);
                  }
                })
              }
              .width('100%')
              .margin({ top: 16 })
              .borderRadius(C.radius)
              .backgroundColor(C.card(this.isDark))
              .clip(true)

              SectionHeader({ title: '临时访问码', isDark: this.isDark })
                .margin({ top: 24 })

              this.accessCodeCard()

              SectionHeader({ title: '系统权限', isDark: this.isDark })
                .margin({ top: 24 })

              Column() {
                this.captureRow()
                Divider()
                  .strokeWidth(0.5)
                  .color(C.line(this.isDark))
                  .margin({ left: 50, right: 16 })
                this.a11yRow()
                Divider()
                  .strokeWidth(0.5)
                  .color(C.line(this.isDark))
                  .margin({ left: 50, right: 16 })
                this.permissionRow('keyboard', '键盘注入', '系统限制', false, () => {
                  promptAction.showToast({ message: this.tr('键盘注入需要系统级权限，当前版本仅支持指针') });
                })
              }
              .width('100%')
              .borderRadius(C.radius)
              .backgroundColor(C.card(this.isDark))
              .clip(true)

              Text(this.tr('屏幕采集用于画面回传；辅助功能用于把控制端的点按与滑动还原为本机操作。系统不允许普通应用直接注入键盘事件。'))
                .fontSize(TextStyles.tiny)
                .fontColor(C.text3(this.isDark))
                .lineHeight(18)
                .margin({ top: 10, left: 4, right: 4 })

              SectionHeader({ title: '指针注入测试', isDark: this.isDark })
                .margin({ top: 24 })

              Column() {
                this.tapTestRow()
              }
              .width('100%')
              .borderRadius(C.radius)
              .backgroundColor(C.card(this.isDark))
              .clip(true)

              Text(this.tr('点击后会通过辅助功能在屏幕中央注入一次真实点按，用于验证被控链路。'))
                .fontSize(TextStyles.tiny)
                .fontColor(C.text3(this.isDark))
                .lineHeight(18)
                .margin({ top: 10, left: 4, right: 4 })

              Column({ space: 6 }) {
                Row({ space: 8 }) {
                  AppIcon({ name: 'info', iconSize: 16, color: C.text3(this.isDark), strokeWidth: 1.9 })
                  Text(this.tr('画面回传已开启'))
                    .fontSize(TextStyles.body2)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(C.text2(this.isDark))
                }
                Text(this.tr('控制端可以看到本机画面，并能用指针或触摸操作本机。键盘输入受系统限制，暂不支持。'))
                  .fontSize(TextStyles.tiny)
                  .fontColor(C.text3(this.isDark))
                  .lineHeight(18)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding(14)
              .margin({ top: 16, bottom: 40 })
              .borderRadius(14)
              .backgroundColor(C.fill(this.isDark))
            }
            .width('100%')
            .constraintSize({ maxWidth: Layout.formMax(this.pageWidth) })
            .padding({ left: C.pagePadding, right: C.pagePadding, top: 12 })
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

      if (this.showTapLayer) {
        Column({ space: 10 }) {
          Text(this.tr('指针注入测试'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
          Text('已收到 ' + this.tapCount.toString() + ' 次点按')
            .fontSize(TextStyles.body2)
            .fontColor('#C8FFFFFF')
          Text(this.tr('轻点任意位置继续验证，6 秒后自动关闭'))
            .fontSize(TextStyles.tiny)
            .fontColor('#8CFFFFFF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#CC000000')
        .onClick(() => {
          this.tapCount = this.tapCount + 1;
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C.bg(this.isDark))
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.pageWidth = Number(newArea.width);
    })
  }
}
