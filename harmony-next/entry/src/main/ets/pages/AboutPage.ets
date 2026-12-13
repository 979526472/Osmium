import { common } from '@kit.AbilityKit';
import { promptAction, router } from '@kit.ArkUI';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { NavHeader, SectionHeader } from '../components/Basics';

@Entry
@Component
struct AboutPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }
  @State pageWidth: number = 360;

  private openUrl(url: string): void {
    const context = getContext(this) as common.UIAbilityContext;
    context.openLink(url).catch(() => {
      promptAction.showToast({ message: this.tr('无法打开链接') });
    });
  }

  @Builder
  versionRow(label: string, value: string) {
    Row() {
      Text(this.tr(label))
        .fontSize(TextStyles.body2)
        .fontColor(C.text(this.isDark))
        .layoutWeight(1)
      Text(value)
        .fontSize(TextStyles.body2)
        .fontColor(C.text2(this.isDark))
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 13, bottom: 13 })
  }

  @Builder
  linkRow(icon: string, title: string, subtitle: string, url: string) {
    Row({ space: 12 }) {
      Stack() {
        AppIcon({ name: icon, iconSize: 17, color: C.text2(this.isDark), strokeWidth: 1.9 })
      }
      .width(36)
      .height(36)
      .borderRadius(9)
      .backgroundColor(C.fill(this.isDark))

      Column({ space: 2 }) {
        Text(this.tr(title))
          .fontSize(TextStyles.body2)
          .fontColor(C.text(this.isDark))
        Text(subtitle)
          .fontSize(TextStyles.tiny)
          .fontColor(C.text3(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      AppIcon({ name: 'external', iconSize: 14, color: C.text4(this.isDark), strokeWidth: 2 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 11, bottom: 11 })
    .onClick(() => this.openUrl(url))
  }

  @Builder
  logLine(index: string, text: string) {
    Row({ space: 10 }) {
      Text(index + '.')
        .fontSize(TextStyles.body2)
        .fontWeight(FontWeight.Medium)
        .fontColor(C.brandText(this.isDark))
        .width(16)
      Text(this.tr(text))
        .fontSize(TextStyles.body2)
        .fontColor(C.text2(this.isDark))
        .lineHeight(21)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: 14, right: 14, top: 5, bottom: 5 })
  }

  @Builder
  personRow(icon: string, name: string, role: string, url: string, last: boolean) {
    Column() {
      Row({ space: 12 }) {
        Stack() {
          AppIcon({ name: icon, iconSize: 17, color: C.text2(this.isDark), strokeWidth: 1.9 })
        }
        .width(36)
        .height(36)
        .borderRadius(9)
        .backgroundColor(C.fill(this.isDark))

        Column({ space: 2 }) {
          Text(name)
            .fontSize(TextStyles.body2)
            .fontColor(C.text(this.isDark))
          Text(this.tr(role) + ' · ' + url.replace('https://', ''))
            .fontSize(TextStyles.tiny)
            .fontColor(C.text3(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        AppIcon({ name: 'external', iconSize: 14, color: C.text4(this.isDark), strokeWidth: 2 })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 11, bottom: 11 })
      .onClick(() => this.openUrl(url))

      if (!last) {
        Divider()
          .strokeWidth(0.5)
          .color(C.line(this.isDark))
          .margin({ left: 60, right: 12 })
      }
    }
    .width('100%')
  }

  build() {
    Column() {
      Row() {
        NavHeader({
          title: '关于',
          isDark: this.isDark,
          onBack: () => router.back()
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: Layout.topInset(this.pageWidth) })

      Scroll() {
        Row() {
          Column() {
            // ---- Identity ----------------------------------------------------
            Row({ space: 13 }) {
              Image($r('app.media.osmium_logo'))
                .width(52)
                .height(52)
                .objectFit(ImageFit.Contain)
                .borderRadius(13)

              Column({ space: 4 }) {
                Text('Osmium')
                  .fontSize(21)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(C.text(this.isDark))
                Text('For Harmony NEXT · v1.0.2')
                  .fontSize(TextStyles.tiny)
                  .fontColor(C.text3(this.isDark))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding({ top: 6, bottom: 4 })

            Text(this.tr('Osmium 是一个开源的远程桌面与游戏串流方案，专注于低延迟、高画质与端到端加密。这个 HarmonyOS 版本使用原生 ArkTS 与鸿蒙设计语言重新构建了移动端体验。'))
              .fontSize(13)
              .fontColor(C.text2(this.isDark))
              .lineHeight(21)
              .width('100%')
              .margin({ top: 16 })

            // ---- Tech stack ---------------------------------------------------
            Row() {
              SectionHeader({ title: '技术栈', isDark: this.isDark })
            }
            .width('100%')
            .margin({ top: 22 })

            Row({ space: 8 }) {
              ForEach(['ArkTS', 'ArkUI'],
                (item: string) => {
                  Text(item)
                    .fontSize(TextStyles.caption)
                    .fontColor(C.text2(this.isDark))
                    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                    .borderRadius(8)
                    .backgroundColor(C.fill(this.isDark))
                }, (item: string) => item)
              Blank()
            }
            .width('100%')

            // ---- Links --------------------------------------------------------
            Row() {
              SectionHeader({ title: '链接', isDark: this.isDark })
            }
            .width('100%')
            .margin({ top: 20 })

            Column() {
              this.linkRow('code', 'GitHub 仓库', 'github.com/OsmiumRemote/Osmium',
                'https://github.com/OsmiumRemote/Osmium')
              Divider()
                .strokeWidth(0.5)
                .color(C.line(this.isDark))
                .margin({ left: 60, right: 12 })
              this.linkRow('link', '官方网站', 'osmiumremote.org', 'https://osmiumremote.org')
            }
            .width('100%')
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .clip(true)

            // ---- Versions -----------------------------------------------------
            Row() {
              SectionHeader({ title: '版本信息', isDark: this.isDark })
            }
            .width('100%')
            .margin({ top: 20 })

            Column() {
              this.versionRow('Osmium 内核', '1.3.1.0')
              Divider()
                .strokeWidth(0.5)
                .color(C.line(this.isDark))
                .margin({ left: 14, right: 14 })
              this.versionRow('客户端版本', '1.0.2')
              Divider()
                .strokeWidth(0.5)
                .color(C.line(this.isDark))
                .margin({ left: 14, right: 14 })
              this.versionRow('构建日期', '2026年12月12日')
            }
            .width('100%')
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .clip(true)

            // ---- Changelog ----------------------------------------------------
            Row() {
              SectionHeader({ title: '更新日志', isDark: this.isDark })
            }
            .width('100%')
            .margin({ top: 20 })

            Column() {
              Row() {
                Text('1.0.2')
                  .fontSize(TextStyles.body2)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(C.text(this.isDark))
                Blank()
                Text('2026-12-12')
                  .fontSize(TextStyles.tiny)
                  .fontColor(C.text3(this.isDark))
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 13, bottom: 9 })

              this.logLine('1', '重构 UI')
              this.logLine('2', '更新内核')
              this.logLine('3', '新增应用锁（默认关闭，可在设置中开启）')
            }
            .width('100%')
            .padding({ bottom: 10 })
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .clip(true)

            // ---- License ------------------------------------------------------
            Row() {
              SectionHeader({ title: '开源许可', isDark: this.isDark })
            }
            .width('100%')
            .margin({ top: 20 })

            Row({ space: 12 }) {
              Stack() {
                AppIcon({ name: 'code', iconSize: 20, color: C.text2(this.isDark), strokeWidth: 1.8 })
              }
              .width(42)
              .height(42)
              .borderRadius(12)
              .backgroundColor(C.fill(this.isDark))

              Column({ space: 4 }) {
                Text('Apache License 2.0')
                  .fontSize(TextStyles.body)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C.text(this.isDark))
                Text(this.tr('点击查看完整许可条款。'))
                  .fontSize(TextStyles.tiny)
                  .fontColor(C.text3(this.isDark))
                  .lineHeight(18)
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding(14)
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .onClick(() => this.openUrl('https://www.apache.org/licenses/LICENSE-2.0'))

            // ---- Team ---------------------------------------------------------
            Row() {
              SectionHeader({ title: '开发团队', isDark: this.isDark })
            }
            .width('100%')
            .margin({ top: 20 })

            Column() {
              this.personRow('code', 'Xiaobocm', '核心开发', 'https://github.com/xiaobocm', false)
              this.personRow('chat', 'CodeCubist', '团队对接', 'https://github.com/CodeCubist', false)
              this.personRow('layers', 'Osmium Team', '项目维护', 'https://github.com/OsmiumRemote', true)
            }
            .width('100%')
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .clip(true)

            Column({ space: 5 }) {
              Text('Osmium For Harmony NEXT')
                .fontSize(TextStyles.tiny)
                .fontWeight(FontWeight.Medium)
                .fontColor(C.text3(this.isDark))
              Text('A project of Osmium Dev Team & Xiaobocm')
                .fontSize(10)
                .fontColor(C.text3(this.isDark))
              Text('All rights reserved.')
                .fontSize(10)
                .fontColor(C.text4(this.isDark))
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .margin({ top: 28, bottom: 40 })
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
    .backgroundColor(C.bg(this.isDark))
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.pageWidth = Number(newArea.width);
    })
  }
}
