import { promptAction, router } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T, Languages } from '../common/I18n';
import { AccountSession } from '../models/Models';
import { MessageCenterEntry } from '../components/MessageCenterEntry';
import { PageHeader, SectionHeader, ToggleRow, ValueRow } from '../components/Basics';
import { Store } from '../services/Store';
import { DeviceIdentity } from '../services/DeviceIdentity';

/**
 * Profile hub, matched to the Android client: one account card, then the
 * device, control and streaming groups. Every switch and value row writes to
 * the same preference store the session page reads.
 */
@Component
export struct MeView {
  @Link isDark: boolean;
  @Link session: AccountSession | null;
  @Prop vpWidth: number = 360;
  @Prop deviceCount: number = 0;
  @Prop appCount: number = 0;
  @Prop themeLabel: string = '跟随系统';
  onLogin: () => void = () => {
  };
  onLogout: () => void = () => {
  };
  onSettings: () => void = () => {
  };
  onAbout: () => void = () => {
  };
  onTheme: () => void = () => {
  };
  onHelp: () => void = () => {
  };
  onScan: () => void = () => {
  };
  onHost: () => void = () => {
  };

  @StorageLink('haptics') haptics: boolean = true;
  @StorageLink('magnifier') magnifier: boolean = true;
  @StorageLink('mouseBar') mouseBar: boolean = true;
  @StorageLink('pinchZoom') pinchZoom: boolean = true;
  @StorageLink('autoKeyboard') autoIme: boolean = true;
  @StorageLink('controlMode') controlMode: string = '屏幕点控';
  @StorageLink('fps') fps: number = 60;
  @StorageLink('resolution') resolution: string = '1080p';
  @StorageLink('codec') codec: string = '自动';
  @StorageLink('lang') lang: string = 'zh-Hans';
  @StorageLink('host_allowed') hostAllowed: boolean = false;

  @State private accountOpen: boolean = false;

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private displayName(): string {
    if (this.session !== null) {
      return this.session.displayName();
    }
    return this.tr('未登录');
  }

  private maskEmail(raw: string): string {
    const at = raw.indexOf('@');
    if (at <= 0) {
      return raw;
    }
    const local = raw.substring(0, at);
    const domain = raw.substring(at + 1);
    const dot = domain.lastIndexOf('.');
    const host = dot > 0 ? domain.substring(0, dot) : domain;
    const suffix = dot > 0 ? domain.substring(dot) : '';
    const localHead = local.length <= 2 ? local.charAt(0) : local.substring(0, 2);
    const hostHead = host.length <= 2 ? host.charAt(0) : host.substring(0, 2);
    return localHead + '**@' + hostHead + '**' + suffix;
  }

  private emailText(): string {
    if (this.session !== null) {
      const email = this.session.email;
      if (email.length > 0) {
        return this.maskEmail(email);
      }
      return this.tr('已连接 Osmium 账号');
    }
    return this.tr('登录后同步设备与快捷启动');
  }

  private languageLabel(): string {
    return Languages.all[Languages.indexOf(this.lang)].native;
  }

  private initial(): string {
    if (this.session !== null) {
      return this.session.initial();
    }
    return 'O';
  }

  private cycleControlMode(): void {
    let next = '屏幕点控';
    if (this.controlMode === '屏幕点控') {
      next = '触控板';
    } else if (this.controlMode === '触控板') {
      next = '精细鼠标';
    }
    this.controlMode = next;
    Store.setString('controlMode', next);
  }

  private copyDeviceCode(): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, DeviceIdentity.getDeviceId());
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        promptAction.showToast({ message: this.tr('设备码已复制'), duration: 1600 });
      }).catch(() => {
        promptAction.showToast({ message: this.tr('无法写入剪贴板'), duration: 1600 });
      });
    } catch (e) {
      promptAction.showToast({ message: this.tr('无法写入剪贴板'), duration: 1600 });
    }
  }

  @Builder
  accountCard() {
    Column() {
      Row({ space: 12 }) {
        Column({ space: 5 }) {
          Text(this.displayName())
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(C.text(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Text(this.emailText())
            .fontSize(TextStyles.body2)
            .fontColor(C.text3(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        AppIcon({
          name: this.accountOpen ? 'chevronUp' : 'chevronDown',
          iconSize: 18,
          color: C.text3(this.isDark),
          strokeWidth: 2
        })
      }
      .width('100%')
      .padding({ left: 18, right: 16, top: 18, bottom: 18 })
      .onClick(() => {
        if (this.session === null) {
          this.onLogin();
        } else {
          this.accountOpen = !this.accountOpen;
        }
      })

      if (this.accountOpen) {
        Divider()
          .strokeWidth(0.5)
          .color(C.line(this.isDark))
          .margin({ left: 16, right: 16 })

        Row({ space: 12 }) {
          AppIcon({ name: 'settings', iconSize: 19, color: C.text2(this.isDark), strokeWidth: 1.8 })
          Text(this.tr('账户与安全'))
            .fontSize(TextStyles.body)
            .fontColor(C.text(this.isDark))
            .layoutWeight(1)
          AppIcon({ name: 'chevronRight', iconSize: 16, color: C.text4(this.isDark), strokeWidth: 2 })
        }
        .width('100%')
        .height(52)
        .padding({ left: 18, right: 16 })
        .onClick(() => this.onSettings())

        Divider()
          .strokeWidth(0.5)
          .color(C.line(this.isDark))
          .margin({ left: 50, right: 16 })

        Row({ space: 12 }) {
          AppIcon({ name: 'logout', iconSize: 19, color: C.red, strokeWidth: 1.8 })
          Text(this.tr('退出登录'))
            .fontSize(TextStyles.body)
            .fontColor(C.red)
            .layoutWeight(1)
        }
        .width('100%')
        .height(52)
        .padding({ left: 18, right: 16 })
        .onClick(() => this.onLogout())
      }
    }
    .width('100%')
    .borderRadius(C.radius)
    .backgroundColor(C.card(this.isDark))
    .clip(true)
  }

  @Builder
  codeRow() {
    Column() {
      Row({ space: 14 }) {
        AppIcon({ name: 'key', iconSize: 20, color: C.text2(this.isDark), strokeWidth: 1.8 })

        Text(this.tr('本机设备码'))
          .fontSize(TextStyles.body)
          .fontColor(C.text(this.isDark))
          .layoutWeight(1)

        Text(DeviceIdentity.format(DeviceIdentity.getDeviceId()))
          .fontSize(TextStyles.body2)
          .fontColor(C.text3(this.isDark))

        Stack() {
          AppIcon({ name: 'copy', iconSize: 17, color: C.text3(this.isDark), strokeWidth: 1.8 })
        }
        .width(32)
        .height(32)
        .onClick(() => this.copyDeviceCode())

        AppIcon({ name: 'chevronRight', iconSize: 17, color: C.text4(this.isDark), strokeWidth: 2 })
      }
      .width('100%')
      .height(56)
      .padding({ left: 16, right: 14 })
      .onClick(() => this.copyDeviceCode())

      Divider()
        .strokeWidth(0.5)
        .color(C.line(this.isDark))
        .margin({ left: 50, right: 16 })
    }
    .width('100%')
  }

  @Builder
  controlModeRow() {
    Column() {
      Row({ space: 14 }) {
        AppIcon({ name: 'mouse', iconSize: 20, color: C.text2(this.isDark), strokeWidth: 1.8 })

        Text(this.tr('默认操控方式'))
          .fontSize(TextStyles.body)
          .fontColor(C.text(this.isDark))
          .layoutWeight(1)

        Text(this.tr(this.controlMode))
          .fontSize(TextStyles.body2)
          .fontColor(C.text3(this.isDark))

        Column({ space: 2 }) {
          AppIcon({ name: 'chevronUp', iconSize: 11, color: C.text4(this.isDark), strokeWidth: 2.2 })
          AppIcon({ name: 'chevronDown', iconSize: 11, color: C.text4(this.isDark), strokeWidth: 2.2 })
        }
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .height(56)
      .padding({ left: 16, right: 14 })
      .onClick(() => this.cycleControlMode())

      Divider()
        .strokeWidth(0.5)
        .color(C.line(this.isDark))
        .margin({ left: 50, right: 16 })
    }
    .width('100%')
  }

  @Builder
  scanAction() {
    Stack() {
      AppIcon({ name: 'qr', iconSize: 21, color: C.text(this.isDark), strokeWidth: 1.8 })
    }
    .width(40)
    .height(40)
    .margin({ right: 2 })
    .onClick(() => this.onScan())
  }

  build() {
    Column() {
      PageHeader({
        title: '我的',
        isDark: this.isDark,
        vpWidth: this.vpWidth,
        topInset: Layout.topInset(this.vpWidth),
        trailing: (): void => {
          Row({ space: 6 }) {
            MessageCenterEntry({ isDark: this.isDark })
            this.scanAction()
          }
        }
      })

      Scroll() {
        Row() {
          Column() {
            this.accountCard()

            // ---- This device -------------------------------------------------
            SectionHeader({ title: '本机', isDark: this.isDark })
              .margin({ top: 24 })

            Column() {
              this.codeRow()
              ValueRow({
                icon: 'devices',
                title: '鸿蒙被控',
                value: this.tr(this.hostAllowed ? '已开启' : '未开启'),
                isDark: this.isDark,
                onTap: () => this.onHost()
              })
              ValueRow({
                icon: 'monitor',
                title: '本机名称',
                value: DeviceIdentity.getDeviceName(),
                isDark: this.isDark,
                showDivider: false,
                onTap: () => this.onSettings()
              })
            }
            .width('100%')
            .borderRadius(C.radius)
            .backgroundColor(C.card(this.isDark))
            .clip(true)

            // ---- Controls ----------------------------------------------------
            SectionHeader({ title: '操控', isDark: this.isDark })
              .margin({ top: 24 })

            Column() {
              this.controlModeRow()
              ToggleRow({
                icon: 'search',
                title: '精细放大镜',
                isOn: this.magnifier,
                isDark: this.isDark,
                onToggle: (value: boolean) => {
                  this.magnifier = value;
                  Store.setBool('magnifier', value);
                }
              })
              ToggleRow({
                icon: 'mouse',
                title: '精细鼠标底部栏',
                isOn: this.mouseBar,
                isDark: this.isDark,
                onToggle: (value: boolean) => {
                  this.mouseBar = value;
                  Store.setBool('mouseBar', value);
                }
              })
              ToggleRow({
                icon: 'expand',
                title: '双指缩放',
                isOn: this.pinchZoom,
                isDark: this.isDark,
                onToggle: (value: boolean) => {
                  this.pinchZoom = value;
                  Store.setBool('pinchZoom', value);
                }
              })
              ToggleRow({
                icon: 'keyboard',
                title: '自动唤起输入法',
                isOn: this.autoIme,
                isDark: this.isDark,
                onToggle: (value: boolean) => {
                  this.autoIme = value;
                  Store.setBool('autoKeyboard', value);
                }
              })
              ToggleRow({
                icon: 'volume',
                title: '触觉反馈',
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
            .borderRadius(C.radius)
            .backgroundColor(C.card(this.isDark))
            .clip(true)

            // ---- Picture & performance ----------------------------------------
            SectionHeader({ title: '画面与性能', isDark: this.isDark })
              .margin({ top: 24 })

            Column() {
              ValueRow({
                icon: 'video',
                title: '串流分辨率上限',
                value: this.resolution,
                isDark: this.isDark,
                onTap: () => this.onSettings()
              })
              ValueRow({
                icon: 'timer',
                title: '帧率上限',
                value: Math.round(this.fps).toString() + ' FPS',
                isDark: this.isDark,
                onTap: () => this.onSettings()
              })
              ValueRow({
                icon: 'code',
                title: '视频编码',
                value: this.codec,
                isDark: this.isDark,
                onTap: () => this.onSettings()
              })
              ValueRow({
                icon: 'palette',
                title: '外观与主题',
                value: this.themeLabel,
                isDark: this.isDark,
                onTap: () => this.onTheme()
              })
              ValueRow({
                icon: 'translate',
                title: '语言',
                value: this.languageLabel(),
                isDark: this.isDark,
                showDivider: false,
                onTap: () => router.pushUrl({ url: 'pages/LanguagePage' })
              })
            }
            .width('100%')
            .borderRadius(C.radius)
            .backgroundColor(C.card(this.isDark))
            .clip(true)

            // ---- More ----------------------------------------------------------
            SectionHeader({ title: '更多', isDark: this.isDark })
              .margin({ top: 24 })

            Column() {
              ValueRow({
                icon: 'info',
                title: '关于 Osmium',
                value: 'v1.0.2',
                isDark: this.isDark,
                onTap: () => this.onAbout()
              })
              ValueRow({
                icon: 'help',
                title: '帮助与反馈',
                isDark: this.isDark,
                onTap: () => this.onHelp()
              })
              ValueRow({
                icon: 'code',
                title: '开源许可',
                value: 'Apache-2.0',
                isDark: this.isDark,
                showDivider: false,
                onTap: () => this.onAbout()
              })
            }
            .width('100%')
            .borderRadius(C.radius)
            .backgroundColor(C.card(this.isDark))
            .clip(true)

            Text('Osmium for HarmonyOS · v1.0.2')
              .fontSize(TextStyles.tiny)
              .fontColor(C.text4(this.isDark))
              .width('100%')
              .textAlign(TextAlign.Center)
              .margin({ top: 26 })

            Column()
              .width('100%')
              .height(124)
          }
          .width('100%')
          .constraintSize({ maxWidth: Layout.formMax(this.vpWidth) })
          .padding({ left: C.pagePadding, right: C.pagePadding, top: 12 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
      }
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C.bg(this.isDark))
  }
}
