import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { Device, QuickApp } from '../models/Models';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { QuickAppTile } from '../components/Cards';
import { EmptyState, IconButton } from '../components/Basics';

@Component
export struct QuickLaunchView {
  @Link isDark: boolean;
  @Link apps: QuickApp[];
  @Prop userId: string = '';
  @Link devices: Device[];
  @Prop vpWidth: number = 360;
  @Prop loading: boolean = false;
  @Prop error: string = '';
  onLaunch: (app: QuickApp) => void = () => {
  };
  onRefresh: () => void = () => {
  };

  @State category: string = '全部';
  @State query: string = '';
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }

  private categories: string[] = ['全部', '办公', '游戏', '设计', '娱乐', '工具'];

  private canLaunch(app: QuickApp): boolean {
    return QuickApp.canLaunch(app, DeviceIdentity.findDevice(this.devices, app.deviceId), this.userId);
  }

  private launchLabel(app: QuickApp): string {
    if (!app.online) return app.deviceName;
    const hint = DeviceIdentity.findOnlineDevice(this.devices, app.deviceId)?.connectionHint();
    return hint ? this.tr(hint) + ' · ' + app.deviceName : app.deviceName;
  }

  private filtered(): QuickApp[] {
    const result: QuickApp[] = [];
    const q = this.query.trim().toLowerCase();
    for (let i = 0; i < this.apps.length; i++) {
      const app = this.apps[i];
      if (this.category !== '全部' && app.category !== this.category) {
        continue;
      }
      if (q.length > 0) {
        const name = app.name.toLowerCase();
        const device = app.deviceName.toLowerCase();
        if (name.indexOf(q) < 0 && device.indexOf(q) < 0) {
          continue;
        }
      }
      result.push(app);
    }
    return result;
  }

  build() {
    Column() {
      Scroll() {
        Row() {
          Column() {
          Row({ space: 4 }) {
            Column({ space: 2 }) {
              Text(this.tr('快捷启动'))
                .fontSize(30)
                .fontWeight(FontWeight.Bold)
                .fontColor(C.text(this.isDark))
              Text(this.apps.length === 0 && this.error.length > 0
                ? this.tr('暂时无法获取应用列表')
                : this.trf('{0} 个应用可直接打开', this.apps.length.toString()))
                .fontSize(TextStyles.body2)
                .fontColor(C.text2(this.isDark))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            IconButton({
              icon: 'refresh',
              buttonSize: 40,
              fg: C.text2(this.isDark),
              bg: C.fill(this.isDark),
              onTap: () => this.onRefresh()
            })
          }
          .width('100%')
          .padding({ top: 6, bottom: 16 })

          Row({ space: 8 }) {
            AppIcon({ name: 'search', iconSize: 17, color: C.text3(this.isDark), strokeWidth: 1.9 })
            TextInput({ placeholder: this.tr('搜索应用或设备'), text: this.query })
              .placeholderColor(C.text3(this.isDark))
              .fontColor(C.text(this.isDark))
              .fontSize(TextStyles.body2)
              .backgroundColor(Color.Transparent)
              .padding(0)
              .height(40)
              .layoutWeight(1)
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
          .height(42)
          .padding({ left: 14, right: 6 })
          .borderRadius(21)
          .backgroundColor(C.fill(this.isDark))

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.categories, (item: string) => {
                Text(this.tr(item))
                  .fontSize(TextStyles.body2)
                  .fontWeight(this.category === item ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.category === item ? C.text(this.isDark) : C.text2(this.isDark))
                  .padding({ left: 13, right: 13, top: 7, bottom: 7 })
                  .borderRadius(C.radiusFull)
                  .backgroundColor(this.category === item
                    ? (this.isDark ? '#3A3A3C' : C.card(this.isDark))
                    : Color.Transparent)
                  .shadow(this.category === item && !this.isDark
                    ? { radius: 6, color: C.shadowColor(this.isDark), offsetX: 0, offsetY: 1 }
                    : { radius: 0, color: Color.Transparent })
                  .onClick(() => {
                    this.category = item;
                  })
              }, (item: string) => item)
            }
            .padding({ right: 4 })
          }
          .width('100%')
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .margin({ top: 12 })

          if (this.error.length > 0 && this.apps.length > 0) {
            Row({ space: 8 }) {
              AppIcon({ name: 'alert', iconSize: 15, color: C.orange, strokeWidth: 2 })
              Text(this.tr(this.error))
                .fontSize(TextStyles.caption)
                .fontColor(C.orange)
                .layoutWeight(1)
            }
            .width('100%')
            .padding(12)
            .borderRadius(C.radiusSmall)
            .backgroundColor(C.orangeSoft(this.isDark))
            .margin({ top: 12 })
          }

          if (this.loading && this.apps.length === 0) {
            Column({ space: 10 }) {
              LoadingProgress()
                .width(30)
                .height(30)
                .color(C.brand)
              Text(this.tr('正在同步快捷启动'))
                .fontSize(TextStyles.caption)
                .fontColor(C.text3(this.isDark))
            }
            .width('100%')
            .padding({ top: 52, bottom: 52 })
          } else if (this.apps.length === 0 && this.error.length > 0) {
            EmptyState({
              icon: 'alert',
              title: '快捷启动加载失败',
              subtitle: this.error,
              accent: C.orange,
              isDark: this.isDark,
              action: '重新加载',
              onAction: () => this.onRefresh()
            })
          } else if (this.filtered().length === 0) {
            EmptyState({
              icon: 'bolt',
              title: '暂无快捷启动应用',
              subtitle: '在已绑定的电脑上配置快捷启动项后，它们会自动出现在这里。',
              isDark: this.isDark,
              action: '刷新列表',
              onAction: () => this.onRefresh()
            })
          } else {
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Start }) {
              ForEach(this.filtered(), (app: QuickApp) => {
                Column() {
                  QuickAppTile({
                    name: app.name,
                    icon: app.icon,
                    colorA: app.colorA,
                    colorB: app.colorB,
                    deviceName: this.launchLabel(app),
                    online: app.online,
                    allowRemote: this.canLaunch(app),
                    isDark: this.isDark,
                    onLaunch: () => this.onLaunch(app)
                  })
                }
                .width(Layout.quickTileWidth(this.vpWidth))
                .margin({ bottom: 8 })
              }, (app: QuickApp) => app.deviceId + '|' + app.id + '|' + app.name + '|' + app.online +
                '|' + this.canLaunch(app) + '|' + this.launchLabel(app))
            }
            .width('100%')
            .margin({ top: 12 })
          }

          Column()
            .width('100%')
            .height(118)
          }
          .width('100%')
          .constraintSize({ maxWidth: Layout.contentMax(this.vpWidth) })
          .padding({ left: C.pagePadding, right: C.pagePadding })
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
