import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { Device } from '../models/Models';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { MessageCenterEntry } from '../components/MessageCenterEntry';
import { EmptyState, IconButton, PageHeader } from '../components/Basics';

/**
 * Devices tab, laid out like the Android client: a wide app bar with the
 * account avatar, a quiet sort/filter line, collapsible host sections and
 * large cover cards for each machine.
 */
@Component
export struct DevicesView {
  @Link isDark: boolean;
  @Link devices: Device[];
  @Prop vpWidth: number = 360;
  @Prop userName: string = '访客';
  @Prop avatarText: string = 'O';
  @Prop loading: boolean = false;
  @Prop error: string = '';
  onConnect: (device: Device) => void = () => {
  };
  onMore: (device: Device) => void = () => {
  };
  onAdd: () => void = () => {
  };
  onScan: () => void = () => {
  };
  onHistory: () => void = () => {
  };
  onRefresh: () => void = () => {
  };
  onLogin: () => void = () => {
  };
  onAccount: () => void = () => {
  };

  @State query: string = '';
  @State filter: number = 0;
  @State searchOpen: boolean = false;
  @State onlineFirst: boolean = true;
  @State computersOpen: boolean = true;
  @State mobilesOpen: boolean = true;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private osLabel(device: Device): string {
    const os = device.osVersion;
    if (!device.isOnline) {
      return this.tr('离线');
    }
    if (os.length === 0) {
      return this.tr('在线');
    }
    return os;
  }

  private filtered(): Device[] {
    const result: Device[] = [];
    const q = this.query.trim().toLowerCase();
    for (let i = 0; i < this.devices.length; i++) {
      const device = this.devices[i];
      if (this.filter === 1 && !device.isOnline) {
        continue;
      }
      if (this.filter === 2 && device.isOnline) {
        continue;
      }
      if (q.length > 0) {
        const name = device.displayName().toLowerCase();
        const id = device.deviceId.toLowerCase();
        if (name.indexOf(q) < 0 && id.indexOf(q) < 0) {
          continue;
        }
      }
      result.push(device);
    }
    if (this.onlineFirst) {
      result.sort((a: Device, b: Device): number => {
        if (a.isOnline === b.isOnline) {
          return a.displayName().localeCompare(b.displayName());
        }
        return a.isOnline ? -1 : 1;
      });
    }
    return result;
  }

  private computers(): Device[] {
    const result: Device[] = [];
    const list = this.filtered();
    for (let i = 0; i < list.length; i++) {
      if (list[i].isComputer()) {
        result.push(list[i]);
      }
    }
    return result;
  }

  private mobiles(): Device[] {
    const result: Device[] = [];
    const list = this.filtered();
    for (let i = 0; i < list.length; i++) {
      if (!list[i].isComputer()) {
        result.push(list[i]);
      }
    }
    return result;
  }

  private filterLabel(): string {
    if (this.filter === 1) {
      return this.tr('在线设备');
    }
    if (this.filter === 2) {
      return this.tr('离线设备');
    }
    return this.tr('全部设备');
  }

  private cardHeight(): number {
    const width = Math.min(this.vpWidth - C.pagePadding * 2, Layout.contentMax(this.vpWidth));
    const height = width * 0.42;
    if (height < 150) {
      return 150;
    }
    if (height > 250) {
      return 250;
    }
    return height;
  }

  @Builder
  headerActions() {
    Row({ space: 2 }) {
      MessageCenterEntry({ isDark: this.isDark })
      IconButton({
        icon: 'grid',
        buttonSize: 38,
        iconSize: 21,
        fg: C.text2(this.isDark),
        bg: Color.Transparent,
        onTap: () => {
          this.onlineFirst = !this.onlineFirst;
        }
      })
      IconButton({
        icon: 'plus',
        buttonSize: 38,
        iconSize: 22,
        fg: C.text(this.isDark),
        bg: Color.Transparent,
        onTap: () => this.onAdd()
      })
      IconButton({
        icon: 'search',
        buttonSize: 38,
        iconSize: 21,
        fg: this.searchOpen ? C.brandText(this.isDark) : C.text2(this.isDark),
        bg: Color.Transparent,
        onTap: () => {
          this.searchOpen = !this.searchOpen;
          if (!this.searchOpen) {
            this.query = '';
          }
        }
      })
    }
    .margin({ right: 0 })
  }

  /** Classifies a host by its reported OS so every platform gets its own mark. */
  private platform(device: Device): string {
    const os = device.osVersion.toLowerCase();
    if (os.indexOf('windows') >= 0 || os.indexOf('microsoft') >= 0) {
      return 'windows';
    }
    if (os.indexOf('mac') >= 0 || os.indexOf('os x') >= 0) {
      return 'macos';
    }
    if (os.indexOf('linux') >= 0 || os.indexOf('ubuntu') >= 0 || os.indexOf('debian') >= 0 ||
      os.indexOf('fedora') >= 0 || os.indexOf('arch') >= 0) {
      return 'linux';
    }
    if (os.indexOf('android') >= 0) {
      return 'android';
    }
    if (os.indexOf('ios') >= 0 || os.indexOf('iphone') >= 0 || os.indexOf('ipad') >= 0) {
      return 'ios';
    }
    if (os.indexOf('harmony') >= 0 || os.indexOf('openharmony') >= 0) {
      return 'harmony';
    }
    return 'other';
  }

  private platformLabel(device: Device): string {
    const kind = this.platform(device);
    if (kind === 'windows') {
      return 'Windows';
    }
    if (kind === 'macos') {
      return 'macOS';
    }
    if (kind === 'linux') {
      return 'Linux';
    }
    if (kind === 'android') {
      return 'Android';
    }
    if (kind === 'ios') {
      return 'iOS';
    }
    if (kind === 'harmony') {
      return 'HarmonyOS';
    }
    return this.tr('桌面设备');
  }

  private platformIcon(device: Device): string {
    const kind = this.platform(device);
    if (kind === 'macos') {
      return 'laptop';
    }
    if (kind === 'linux') {
      return 'terminal';
    }
    if (kind === 'android' || kind === 'ios') {
      return 'phone';
    }
    if (kind === 'harmony') {
      return 'tablet';
    }
    return 'monitor';
  }

  /** A four-pane Windows mark, drawn with native shapes so it stays crisp. */
  @Builder
  windowsMark(size: number, color: ResourceColor) {
    Column({ space: size * 0.1 }) {
      Row({ space: size * 0.1 }) {
        Column()
          .width(size * 0.45)
          .height(size * 0.45)
          .borderRadius(size * 0.04)
          .backgroundColor(color)
        Column()
          .width(size * 0.45)
          .height(size * 0.45)
          .borderRadius(size * 0.04)
          .backgroundColor(color)
      }

      Row({ space: size * 0.1 }) {
        Column()
          .width(size * 0.45)
          .height(size * 0.45)
          .borderRadius(size * 0.04)
          .backgroundColor(color)
        Column()
          .width(size * 0.45)
          .height(size * 0.45)
          .borderRadius(size * 0.04)
          .backgroundColor(color)
      }
    }
    .width(size)
    .height(size)
  }

  @Builder
  platformGlyph(device: Device, size: number, color: ResourceColor) {
    if (this.platform(device) === 'windows') {
      this.windowsMark(size * 0.62, color)
    } else {
      AppIcon({ name: this.platformIcon(device), iconSize: size * 0.68, color: color, strokeWidth: 1.7 })
    }
  }

  @Builder
  platformBadge(device: Device) {
    Stack() {
      this.platformGlyph(device, 54, device.isOnline ? Color.White : '#B9B9C0')
    }
    .width(54)
    .height(54)
    .borderRadius(15)
    .backgroundColor(device.isOnline ? '#1FFFFFFF' : '#0FFFFFFF')
    .border({ width: 0.5, color: device.isOnline ? '#38FFFFFF' : '#1AFFFFFF' })
  }

  @Builder
  platformChip(device: Device) {
    Row({ space: 6 }) {
      this.platformGlyph(device, 14, device.isOnline ? '#E8FFFFFF' : '#9A9AA2')
      Text(this.platformLabel(device))
        .fontSize(11.5)
        .fontWeight(FontWeight.Medium)
        .fontColor(device.isOnline ? '#E8FFFFFF' : '#9A9AA2')
    }
    .padding({ left: 9, right: 10, top: 5, bottom: 5 })
    .borderRadius(20)
    .backgroundColor('#1F000000')
    .border({ width: 0.5, color: '#1FFFFFFF' })
  }

  private coverStops(device: Device): Array<[ResourceColor, number]> {
    if (!device.isOnline) {
      return [['#2B2B31', 0.0], ['#212126', 0.55], ['#151519', 1.0]];
    }
    const kind = this.platform(device);
    if (kind === 'macos') {
      return [['#D6D6DE', 0.0], ['#9B9BA8', 0.42], ['#5A5A66', 0.78], ['#2B2B33', 1.0]];
    }
    if (kind === 'linux') {
      return [['#CFEDE2', 0.0], ['#6FB99E', 0.42], ['#2E7259', 0.78], ['#123328', 1.0]];
    }
    if (kind === 'android') {
      return [['#CDEDD8', 0.0], ['#79C494', 0.42], ['#32855A', 0.78], ['#123823', 1.0]];
    }
    if (kind === 'ios') {
      return [['#E0DAF5', 0.0], ['#A28FD8', 0.42], ['#5F4C9E', 0.78], ['#241C45', 1.0]];
    }
    if (kind === 'harmony') {
      return [['#C9E1F5', 0.0], ['#79ABDF', 0.42], ['#31699F', 0.78], ['#102B47', 1.0]];
    }
    if (kind === 'other') {
      return [['#D5D5DC', 0.0], ['#8E8E99', 0.45], ['#44444D', 0.8], ['#1E1E23', 1.0]];
    }
    return [['#C9DCF5', 0.0], ['#8FB4EA', 0.38], ['#3F6CCB', 0.75], ['#17357F', 1.0]];
  }

  /** Clean platform cover: one gradient, a platform chip and a crisp badge. */
  @Builder
  cardArt(device: Device) {
    Stack({ alignContent: Alignment.BottomStart }) {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 155,
          colors: this.coverStops(device)
        })

      Column()
        .width('100%')
        .height('100%')
        .radialGradient({
          center: ['82%', '12%'],
          radius: this.cardHeight() * 1.1,
          colors: device.isOnline
            ? [['#66FFFFFF', 0.0], ['#1FFFFFFF', 0.5], ['#00FFFFFF', 1.0]]
            : [['#12FFFFFF', 0.0], ['#08FFFFFF', 0.5], ['#00FFFFFF', 1.0]]
        })

      // Platform chrome sits on top: a small chip on the left and a frosted
      // badge on the right, so Windows, macOS, Linux and mobile hosts do not
      // all end up looking like the same generic monitor card.
      Column() {
        Row() {
          this.platformChip(device)
          Blank()
          this.platformBadge(device)
        }
        .width('100%')

        Blank()
      }
      .width('100%')
      .height('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 0 })

      Column()
        .width('100%')
        .height('62%')
        .linearGradient({
          angle: 180,
          colors: [['#00000000', 0.0], ['#66000000', 0.55], ['#D9000000', 1.0]]
        })

      Row() {
        Column({ space: 3 }) {
          Text(device.displayName())
            .fontSize(this.vpWidth >= 900 ? 21 : 19)
            .fontWeight(FontWeight.Bold)
            .fontColor(device.isOnline ? Color.White : '#C9C9CE')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Row({ space: 6 }) {
            Text(DeviceIdentity.format(device.deviceId))
              .fontSize(TextStyles.body2)
              .fontColor(device.isOnline ? '#C4FFFFFF' : '#8E8E93')

            Text('·')
              .fontSize(TextStyles.body2)
              .fontColor(device.isOnline ? '#80FFFFFF' : '#5A5A5F')

            Text(this.osLabel(device))
              .fontSize(TextStyles.body2)
              .fontColor(device.isOnline ? '#C4FFFFFF' : '#8E8E93')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Stack() {
          AppIcon({ name: 'more', iconSize: 20, color: Color.White, strokeWidth: 2.1 })
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .hitTestBehavior(HitTestMode.Block)
        .onClick(() => this.onMore(device))
      }
      .width('100%')
      .padding({ left: 16, right: 10, bottom: 12 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  deviceCard(device: Device) {
    Stack() {
      this.cardArt(device)
    }
    .width('100%')
    .height(this.cardHeight())
    .borderRadius(18)
    .clip(true)
    .margin({ bottom: 12 })
    .onClick(() => this.onConnect(device))
    .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onMore(device)))
  }

  @Builder
  sectionBar(title: string, open: boolean, toggle: () => void) {
    Row() {
      Text(this.tr(title))
        .fontSize(TextStyles.section)
        .fontWeight(FontWeight.Bold)
        .fontColor(C.text(this.isDark))
      Blank()
      Stack() {
        AppIcon({
          name: open ? 'chevronDown' : 'chevronUp',
          iconSize: 17,
          color: C.text3(this.isDark),
          strokeWidth: 2
        })
      }
      .width(32)
      .height(32)
      .onClick(toggle)
    }
    .width('100%')
    .height(36)
    .margin({ top: 12, bottom: 10 })
  }

  build() {
    Column() {
      PageHeader({
        title: '设备',
        isDark: this.isDark,
        vpWidth: this.vpWidth,
        topInset: Layout.topInset(this.vpWidth),
        showAvatar: true,
        trailing: (): void => {
          this.headerActions()
        },
        onAvatar: () => this.onAccount()
      })

      if (this.searchOpen) {
        Row({ space: 8 }) {
          AppIcon({ name: 'search', iconSize: 17, color: C.text3(this.isDark), strokeWidth: 1.9 })
          TextInput({ placeholder: this.tr('搜索设备名称或设备码'), text: this.query })
            .placeholderColor(C.text3(this.isDark))
            .fontColor(C.text(this.isDark))
            .fontSize(TextStyles.body2)
            .backgroundColor(Color.Transparent)
            .padding(0)
            .height(44)
            .layoutWeight(1)
            .defaultFocus(true)
            .onChange((value: string) => {
              this.query = value;
            })
          if (this.query.length > 0) {
            Stack() {
              AppIcon({ name: 'x', iconSize: 12, color: C.text3(this.isDark), strokeWidth: 2 })
            }
            .width(20)
            .height(20)
            .borderRadius(10)
            .backgroundColor(C.fillStrong(this.isDark))
            .onClick(() => {
              this.query = '';
            })
          }
        }
        .width('100%')
        .height(46)
        .padding({ left: 16, right: 14 })
        .borderRadius(13)
        .backgroundColor(C.cardSoft(this.isDark))
        .margin({ left: C.pagePadding, right: C.pagePadding, top: 10 })
      }

      Scroll() {
        Row() {
          Column() {
            // ---- Sort / filter line -----------------------------------------
            Row() {
              Row({ space: 5 }) {
                Text(this.filterLabel())
                  .fontSize(TextStyles.body2)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C.text(this.isDark))
                Text('·')
                  .fontSize(TextStyles.body2)
                  .fontColor(C.text3(this.isDark))
                Text(this.tr(this.onlineFirst ? '在线优先' : '名称排序'))
                  .fontSize(TextStyles.body2)
                  .fontColor(C.text2(this.isDark))
                AppIcon({ name: 'chevronDown', iconSize: 13, color: C.text3(this.isDark), strokeWidth: 2 })
              }
              .height(46)
              .layoutWeight(1)
              .onClick(() => {
                this.filter = (this.filter + 1) % 3;
              })

              Stack() {
                AppIcon({ name: 'menu', iconSize: 21, color: C.text2(this.isDark), strokeWidth: 1.9 })
              }
              .width(38)
              .height(38)
              .onClick(() => {
                this.onlineFirst = !this.onlineFirst;
              })
            }
            .width('100%')
            .padding({ right: 2 })

            if (this.error.length > 0 && this.devices.length > 0) {
              Row({ space: 8 }) {
                AppIcon({ name: 'alert', iconSize: 15, color: C.orange, strokeWidth: 2 })
                Text(this.tr(this.error))
                  .fontSize(TextStyles.caption)
                  .fontColor(C.orange)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .borderRadius(10)
              .backgroundColor(C.orangeSoft(this.isDark))
              .margin({ top: 4, bottom: 6 })
            }

            if (this.loading && this.devices.length === 0) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(28)
                  .height(28)
                  .color(C.brandText(this.isDark))
                Text(this.tr('正在同步设备'))
                  .fontSize(TextStyles.caption)
                  .fontColor(C.text3(this.isDark))
              }
              .width('100%')
              .padding({ top: 60, bottom: 60 })
            } else if (this.devices.length === 0 && this.error.length > 0) {
              EmptyState({
                icon: 'alert',
                title: '设备加载失败',
                subtitle: this.error,
                action: '重新加载',
                accent: C.orange,
                isDark: this.isDark,
                onAction: () => this.onRefresh()
              })
            } else if (this.filtered().length === 0) {
              EmptyState({
                icon: 'devices',
                title: this.devices.length === 0 ? '还没有绑定设备' : '没有匹配的设备',
                subtitle: this.devices.length === 0
                  ? '在电脑上安装 Osmium 主机端，然后使用设备码或扫码完成绑定。'
                  : '试试其他关键词或筛选条件。',
                action: this.devices.length === 0 ? '添加第一台设备' : '清除筛选',
                isDark: this.isDark,
                onAction: () => {
                  if (this.devices.length === 0) {
                    this.onAdd();
                  } else {
                    this.query = '';
                    this.filter = 0;
                  }
                }
              })
            } else {
              if (this.computers().length > 0) {
                this.sectionBar('电脑连接', this.computersOpen, () => {
                  this.computersOpen = !this.computersOpen;
                })
                if (this.computersOpen) {
                  ForEach(this.computers(), (device: Device) => {
                    this.deviceCard(device)
                  }, (device: Device) => device.deviceId + '|' + device.displayName() + '|' +
                    device.isOnline + '|' + device.isBeingControlled)
                }
              }

              if (this.mobiles().length > 0) {
                this.sectionBar('移动设备', this.mobilesOpen, () => {
                  this.mobilesOpen = !this.mobilesOpen;
                })
                if (this.mobilesOpen) {
                  ForEach(this.mobiles(), (device: Device) => {
                    this.deviceCard(device)
                  }, (device: Device) => device.deviceId + '|' + device.displayName() + '|' +
                    device.isOnline + '|' + device.isBeingControlled)
                }
              }
            }

            Column()
              .width('100%')
              .height(124)
          }
          .width('100%')
          .constraintSize({ maxWidth: Layout.contentMax(this.vpWidth) })
          .padding({ left: C.pagePadding, right: C.pagePadding, top: 6 })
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
