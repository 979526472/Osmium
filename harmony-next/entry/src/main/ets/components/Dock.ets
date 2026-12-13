import { curves } from '@kit.ArkUI';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { T } from '../common/I18n';

class DockEntry {
  label: string = '';
  icon: string = '';

  constructor(label: string, icon: string) {
    this.label = label;
    this.icon = icon;
  }
}

/**
 * Floating capsule tab bar, rebuilt from the Android client.
 *
 * A short, wide pill sits above the bottom edge with four evenly spaced items.
 * The active item is a blue-tinted capsule behind the icon + label; the other
 * items keep a quiet grey. A horizontal drag moves the capsule continuously
 * and settles on the nearest tab, so the bar still feels alive without the
 * heavy liquid-glass chrome it used to carry.
 */
@Component
export struct BottomDock {
  @Prop active: number = 0;
  @Prop isDark: boolean = false;
  @Prop vpWidth: number = 360;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  onSelect: (index: number) => void = () => {
  };

  @State private dockWidth: number = 0;
  @State private dragFraction: number = -1;

  private dragStart: number = 0;

  private entries: DockEntry[] = [
    new DockEntry('设备', 'devices'),
    new DockEntry('启动', 'grid'),
    new DockEntry('连接', 'bolt'),
    new DockEntry('我的', 'user')
  ];

  private targetWidth(): number {
    const limit = 404;
    const available = this.vpWidth - 40;
    return available < limit ? available : limit;
  }

  private measuredWidth(): number {
    return this.dockWidth > 0 ? this.dockWidth : this.targetWidth();
  }

  private itemWidth(): number {
    return this.measuredWidth() / 4;
  }

  private fraction(): number {
    return this.dragFraction >= 0 ? this.dragFraction : this.active;
  }

  private pillWidth(): number {
    const width = this.itemWidth();
    return Math.max(58, width - 6);
  }

  private pillOffset(): number {
    const width = this.itemWidth();
    return this.fraction() * width + (width - this.pillWidth()) / 2;
  }

  private indexAt(x: number): number {
    const width = this.itemWidth();
    if (width <= 0) {
      return this.active;
    }
    const raw = Math.floor(x / width);
    if (raw < 0) {
      return 0;
    }
    return raw > 3 ? 3 : raw;
  }

  private accent(): string {
    return this.isDark ? '#5B93FF' : C.brand;
  }

  private idle(): string {
    return this.isDark ? '#A9A9B0' : '#6E6E76';
  }

  private pillFill(): string {
    return this.isDark ? '#2B3566' : '#E4ECFF';
  }

  private dockFill(): string {
    return this.isDark ? '#252529' : '#FFFFFF';
  }

  private clampFraction(value: number): number {
    if (value < 0) {
      return 0;
    }
    return value > 3 ? 3 : value;
  }

  @Builder
  selectionPill() {
    Column()
      .width(this.pillWidth())
      .height(44)
      .borderRadius(22)
      .backgroundColor(this.pillFill())
      .offset({ x: this.pillOffset(), y: 6 })
      .animation({
        duration: this.dragFraction >= 0 ? 0 : 300,
        curve: curves.springMotion(0.36, 0.86)
      })
      .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  dockItem(entry: DockEntry, index: number) {
    Column({ space: 2 }) {
      AppIcon({
        name: entry.icon,
        iconSize: 22,
        color: this.active === index ? this.accent() : this.idle(),
        strokeWidth: this.active === index ? 2.1 : 1.7
      })

      Text(this.tr(entry.label))
        .fontSize(11)
        .fontWeight(this.active === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.active === index ? this.accent() : this.idle())
        .maxLines(1)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Row() {
      Stack({ alignContent: Alignment.TopStart }) {
        this.selectionPill()

        Row() {
          this.dockItem(this.entries[0], 0)
          this.dockItem(this.entries[1], 1)
          this.dockItem(this.entries[2], 2)
          this.dockItem(this.entries[3], 3)
        }
        .width('100%')
        .height('100%')
      }
      .width(this.measuredWidth())
      .height(56)
      .borderRadius(28)
      .backgroundColor(this.dockFill())
      .border({ width: 0.5, color: this.isDark ? '#33FFFFFF' : '#0F101828' })
      .clip(true)
      .shadow({
        radius: 24,
        color: this.isDark ? '#99000000' : '#1F101828',
        offsetX: 0,
        offsetY: 10
      })
      .onClick((event: ClickEvent) => {
        if (this.dragFraction < 0) {
          const target = this.indexAt(event.x);
          if (target !== this.active) {
            this.onSelect(target);
          }
        }
      })
      .gesture(
        PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 8 })
          .onActionStart(() => {
            this.dragStart = this.active;
            this.dragFraction = this.active;
          })
          .onActionUpdate((event: GestureEvent) => {
            const width = this.itemWidth();
            if (width > 0) {
              this.dragFraction = this.clampFraction(this.dragStart + event.offsetX / width);
            }
          })
          .onActionEnd(() => {
            const target = Math.round(this.fraction());
            this.dragFraction = -1;
            if (target !== this.active) {
              this.onSelect(target);
            }
          })
          .onActionCancel(() => {
            this.dragFraction = -1;
          })
      )
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        const measured = Number(newValue.width);
        if (!Number.isNaN(measured) && measured > 0) {
          this.dockWidth = measured;
        }
      })
    }
    .width('100%')
    .height(56)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 20, right: 20 })
  }
}
