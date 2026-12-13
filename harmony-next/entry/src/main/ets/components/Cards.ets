import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { T } from '../common/I18n';
import { DeviceIdentity } from '../services/DeviceIdentity';

@Component
export struct DeviceCard {
  @Prop name: string = '';
  @Prop os: string = '';
  @Prop deviceId: string = '';
  @Prop online: boolean = false;
  @Prop beingControlled: boolean = false;
  @Prop isComputer: boolean = true;
  @Prop lastActive: string = '';
  @Prop tags: string[] = [];
  @Prop canWake: boolean = true;
  @Prop isDark: boolean = false;
  // When the parent renders a grouped HarmonyOS list, the row drops its own
  // surface so the container owns the single rounded card and dividers.
  @Prop grouped: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }
  onConnect: () => void = () => {
  };
  onMore: () => void = () => {
  };

  private iconName(): string {
    return this.isComputer ? 'monitor' : 'phone';
  }

  private statusText(): string {
    if (this.beingControlled) {
      return this.tr('正在被控制');
    }
    return this.online ? this.tr('在线') : this.lastActive;
  }

  private statusColor(): ResourceColor {
    if (this.beingControlled) {
      return C.orange;
    }
    return this.online ? C.green : C.text3(this.isDark);
  }

  build() {
    Row({ space: 12 }) {
      Stack() {
        AppIcon({
          name: this.iconName(),
          iconSize: 21,
          color: this.online ? C.text(this.isDark) : C.text3(this.isDark),
          strokeWidth: 1.7
        })
      }
      .width(44)
      .height(44)
      .borderRadius(12)
      .backgroundColor(C.fill(this.isDark))

      Column({ space: 3 }) {
        Text(this.name)
          .fontSize(TextStyles.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(C.text(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Text(this.os.length > 0
          ? this.os + ' · ' + DeviceIdentity.format(this.deviceId)
          : DeviceIdentity.format(this.deviceId))
          .fontSize(TextStyles.caption)
          .fontColor(C.text3(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Row({ space: 4 }) {
        Circle()
          .width(5)
          .height(5)
          .fill(this.statusColor())
        Text(this.statusText())
          .fontSize(TextStyles.tiny)
          .fontColor(this.statusColor())
          .maxLines(1)
      }

      Stack() {
        AppIcon({ name: 'chevronRight', iconSize: 15, color: C.text4(this.isDark), strokeWidth: 2 })
      }
      .width(24)
      .height(40)
      .hitTestBehavior(HitTestMode.Block)
      .onClick(() => this.onMore())
    }
    .width('100%')
    .padding({
      left: this.grouped ? 14 : 12,
      right: this.grouped ? 8 : 8,
      top: 10,
      bottom: 10
    })
    .borderRadius(this.grouped ? 0 : 14)
    .backgroundColor(this.grouped ? Color.Transparent : C.card(this.isDark))
    .border({
      width: this.grouped ? 0 : 0.5,
      color: this.grouped ? Color.Transparent : C.line(this.isDark)
    })
    .onClick(() => this.onConnect())
    .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onMore()))
  }
}

@Component
export struct QuickAppTile {
  @Prop name: string = '';
  @Prop icon: string = 'grid';
  @Prop colorA: string = C.brand;
  @Prop colorB: string = C.brandLight;
  @Prop deviceName: string = '';
  @Prop online: boolean = true;
  @Prop isDark: boolean = false;
  onLaunch: () => void = () => {
  };

  build() {
    Column({ space: 7 }) {
      Stack() {
        AppIcon({
          name: this.icon,
          iconSize: 26,
          color: this.online ? C.brandText(this.isDark) : C.text3(this.isDark),
          strokeWidth: 1.7
        })
      }
      .width(56)
      .height(56)
      .borderRadius(16)
      .backgroundColor(this.online ? C.brandSoft(this.isDark) : C.fill(this.isDark))

      Text(this.name)
        .fontSize(TextStyles.body2)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.online ? C.text(this.isDark) : C.text3(this.isDark))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Center)

      Row({ space: 4 }) {
        Circle()
          .width(5)
          .height(5)
          .fill(this.online ? C.green : C.text4(this.isDark))
        Text(this.deviceName)
          .fontSize(TextStyles.tiny)
          .fontColor(C.text3(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .padding({ top: 6, bottom: 8, left: 4, right: 4 })
    .onClick(() => {
      if (this.online) {
        this.onLaunch();
      }
    })
  }
}

@Component
export struct HistoryRow {
  @Prop name: string = '';
  @Prop deviceId: string = '';
  @Prop isDark: boolean = false;
  @Prop grouped: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }
  onTap: () => void = () => {
  };
  onRemove: () => void = () => {
  };

  build() {
    Row({ space: 12 }) {
      Stack() {
        AppIcon({ name: 'history', iconSize: 18, color: C.text2(this.isDark), strokeWidth: 1.7 })
      }
      .width(40)
      .height(40)
      .borderRadius(12)
      .backgroundColor(C.fill(this.isDark))

      Column({ space: 2 }) {
        Text(this.name.length > 0 ? this.name : this.tr('远程设备'))
          .fontSize(TextStyles.body2)
          .fontWeight(FontWeight.Medium)
          .fontColor(C.text(this.isDark))
          .maxLines(1)
        Text(DeviceIdentity.format(this.deviceId))
          .fontSize(TextStyles.tiny)
          .fontColor(C.text3(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Stack() {
        AppIcon({ name: 'x', iconSize: 14, color: C.text3(this.isDark), strokeWidth: 2 })
      }
      .width(28)
      .height(28)
      .borderRadius(14)
      .backgroundColor(C.fillStrong(this.isDark))
      .hitTestBehavior(HitTestMode.Block)
      .onClick(() => this.onRemove())
    }
    .width('100%')
    .padding({
      left: this.grouped ? 16 : 14,
      right: this.grouped ? 12 : 10,
      top: 12,
      bottom: 12
    })
    .borderRadius(this.grouped ? 0 : 16)
    .backgroundColor(this.grouped ? Color.Transparent : C.card(this.isDark))
    .border({
      width: this.grouped ? 0 : 0.5,
      color: this.grouped ? Color.Transparent : C.line(this.isDark)
    })
    .onClick(() => this.onTap())
  }
}
