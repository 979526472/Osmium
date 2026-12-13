import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { Device, QuickApp } from '../models/Models';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { EmptyState, PageHeader } from '../components/Basics';

/**
 * Quick launch. The empty state mirrors the Android client's single large
 * card; once hosts publish apps the page becomes a quiet grouped list with
 * category chips above it.
 */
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

  @Builder
  categoryChip(item: string) {
    Text(this.tr(item))
      .fontSize(TextStyles.body2)
      .fontWeight(this.category === item ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.category === item ? C.onBrand : C.text2(this.isDark))
      .height(34)
      .padding({ left: 14, right: 14 })
      .borderRadius(17)
      .backgroundColor(this.category === item ? C.brand : C.cardSoft(this.isDark))
      .onClick(() => {
        this.category = item;
      })
  }

  @Builder
  appRow(app: QuickApp) {
    Row({ space: 14 }) {
      Stack() {
        AppIcon({
          name: app.icon.length > 0 ? app.icon : 'grid',
          iconSize: 20,
          color: this.canLaunch(app) ? C.text2(this.isDark) : C.text4(this.isDark),
          strokeWidth: 1.7
        })
      }
      .width(44)
      .height(44)
      .borderRadius(12)
      .backgroundColor(C.fill(this.isDark))

      Column({ space: 4 }) {
        Text(app.name)
          .fontSize(TextStyles.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.canLaunch(app) ? C.text(this.isDark) : C.text3(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Text(app.deviceName)
          .fontSize(TextStyles.caption)
          .fontColor(C.text3(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.canLaunch(app)) {
        Stack() {
          AppIcon({ name: 'play', iconSize: 16, color: C.brandText(this.isDark), strokeWidth: 2 })
        }
        .width(32)
        .height(32)
      } else {
        Text(this.tr('离线'))
          .fontSize(TextStyles.tiny)
          .fontColor(C.text3(this.isDark))
      }
    }
    .width('100%')
    .height(68)
    .padding({ left: 16, right: 14 })
    .onClick(() => {
      if (this.canLaunch(app)) {
        this.onLaunch(app);
      }
    })
  }

  @Builder
  refreshAction() {
    Stack() {
      AppIcon({ name: 'refresh', iconSize: 21, color: C.text(this.isDark), strokeWidth: 1.9 })
    }
    .width(40)
    .height(40)
    .margin({ right: 2 })
    .onClick(() => this.onRefresh())
  }

  @Builder
  emptyCard() {
    Column() {
      Stack() {
        AppIcon({ name: 'grid', iconSize: 26, color: C.text3(this.isDark), strokeWidth: 1.7 })
      }
      .width(58)
      .height(58)
      .borderRadius(16)
      .backgroundColor(C.fill(this.isDark))

      Text(this.tr('暂无快速启动程序'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(C.text(this.isDark))
        .margin({ top: 22 })

      Text(this.tr('请在电脑端「快速启动」页面中选择已开启该功能的计算机并添加程序，添加后将自动同步到这里。'))
        .fontSize(TextStyles.body2)
        .fontColor(C.text3(this.isDark))
        .textAlign(TextAlign.Center)
        .lineHeight(23)
        .margin({ top: 12 })

      Text(this.tr('刷新列表'))
        .fontSize(TextStyles.body2)
        .fontWeight(FontWeight.Medium)
        .fontColor(C.onBrand)
        .height(44)
        .padding({ left: 28, right: 28 })
        .borderRadius(14)
        .backgroundColor(C.brand)
        .margin({ top: 24 })
        .onClick(() => this.onRefresh())
    }
    .width('100%')
    .padding({ left: 26, right: 26, top: 46, bottom: 46 })
    .borderRadius(20)
    .backgroundColor(C.card(this.isDark))
  }

  build() {
    Column() {
      PageHeader({
        title: '快速启动',
        isDark: this.isDark,
        vpWidth: this.vpWidth,
        topInset: Layout.topInset(this.vpWidth),
        trailing: (): void => {
          this.refreshAction()
        }
      })

      Scroll() {
        Row() {
          Column() {
            if (this.error.length > 0 && this.apps.length > 0) {
              Row({ space: 8 }) {
                AppIcon({ name: 'alert', iconSize: 14, color: C.orange, strokeWidth: 2 })
                Text(this.tr(this.error))
                  .fontSize(TextStyles.tiny)
                  .fontColor(C.orange)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .borderRadius(10)
              .backgroundColor(C.orangeSoft(this.isDark))
              .margin({ top: 10, bottom: 10 })
            }

            if (this.loading && this.apps.length === 0) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(26)
                  .height(26)
                  .color(C.brandText(this.isDark))
                Text(this.tr('正在同步快捷启动'))
                  .fontSize(TextStyles.caption)
                  .fontColor(C.text3(this.isDark))
              }
              .width('100%')
              .padding({ top: 80, bottom: 80 })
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
            } else if (this.apps.length === 0) {
              this.emptyCard()
            } else {
              Row({ space: 8 }) {
                AppIcon({ name: 'search', iconSize: 17, color: C.text3(this.isDark), strokeWidth: 1.9 })
                TextInput({ placeholder: this.tr('搜索应用或设备'), text: this.query })
                  .placeholderColor(C.text3(this.isDark))
                  .fontColor(C.text(this.isDark))
                  .fontSize(TextStyles.body2)
                  .backgroundColor(Color.Transparent)
                  .padding(0)
                  .height(44)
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
              .height(48)
              .padding({ left: 16, right: 14 })
              .borderRadius(14)
              .backgroundColor(C.cardSoft(this.isDark))
              .margin({ top: 4 })

              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.categories, (item: string) => {
                    this.categoryChip(item)
                  }, (item: string) => item)
                }
              }
              .width('100%')
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .edgeEffect(EdgeEffect.Spring)
              .margin({ top: 12 })

              if (this.filtered().length === 0) {
                EmptyState({
                  icon: 'search',
                  title: '没有匹配的应用',
                  subtitle: '试试其他关键词或分类。',
                  isDark: this.isDark
                })
                .margin({ top: 16 })
              } else {
                Column() {
                  ForEach(this.filtered(), (app: QuickApp, index: number) => {
                    this.appRow(app)
                    if (index < this.filtered().length - 1) {
                      Divider()
                        .strokeWidth(0.5)
                        .color(C.line(this.isDark))
                        .margin({ left: 68, right: 14 })
                    }
                  }, (app: QuickApp) => app.id + '|' + app.name + '|' + app.online + '|' + app.deviceName)
                }
                .width('100%')
                .borderRadius(18)
                .backgroundColor(C.card(this.isDark))
                .clip(true)
                .margin({ top: 14 })
              }
            }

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
