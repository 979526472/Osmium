import { promptAction, router } from '@kit.ArkUI';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { SessionParams } from '../models/Models';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { NavHeader } from '../components/Basics';

@Entry
@Component
struct AddDevicePage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }
  @State code: string = '';
  @State name: string = '';
  @State pageWidth: number = 360;

  private pretty(raw: string): string {
    const digits = DeviceIdentity.normalize(raw);
    let out = '';
    for (let i = 0; i < digits.length; i++) {
      if (i === 3 || i === 6) {
        out += ' ';
      }
      out += digits.charAt(i);
    }
    return out;
  }

  private ready(): boolean {
    return this.code.length === 9;
  }

  private submit(): void {
    if (!this.ready()) {
      promptAction.showToast({ message: this.tr('请输入 9 位设备码') });
      return;
    }
    const params = new SessionParams();
    params.deviceId = this.code;
    params.deviceName = this.name.trim().length > 0 ? this.name.trim() : this.tr('远程设备');
    params.accessCode = '';
    params.sameAccount = true;
    router.replaceUrl({ url: 'pages/SessionPage', params: params });
  }

  @Builder
  step(index: string, title: string, subtitle: string, active: boolean) {
    Row({ space: 10 }) {
      Stack() {
        Text(index)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(active ? C.brandText(this.isDark) : C.text3(this.isDark))
      }
      .width(22)
      .height(22)
      .borderRadius(11)
      .backgroundColor(active ? C.brandSoft(this.isDark) : C.fill(this.isDark))

      Column({ space: 2 }) {
        Text(this.tr(title))
          .fontSize(TextStyles.body2)
          .fontColor(C.text(this.isDark))
        Text(this.tr(subtitle))
          .fontSize(TextStyles.tiny)
          .fontColor(C.text3(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
  }

  build() {
    Column() {
      Row() {
        NavHeader({
          title: '添加设备',
          isDark: this.isDark,
          onBack: () => router.back()
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: Layout.topInset(this.pageWidth) })

      Scroll() {
        Row() {
          Column() {
            Text(this.tr('输入 9 位设备码完成配对'))
              .fontSize(TextStyles.body2)
              .fontColor(C.text2(this.isDark))
              .width('100%')
              .margin({ top: 2, bottom: 20 })

            // ---- Device code ------------------------------------------------
            Column({ space: 0 }) {
              Row() {
                Text(this.tr('设备码'))
                  .fontSize(TextStyles.caption)
                  .fontColor(C.text2(this.isDark))
                Blank()
                Text(this.tr('9 位数字'))
                  .fontSize(TextStyles.tiny)
                  .fontColor(C.text3(this.isDark))
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 12, bottom: 2 })

              TextInput({ placeholder: '000 000 000', text: this.pretty(this.code) })
                .placeholderColor(C.text4(this.isDark))
                .fontColor(C.text(this.isDark))
                .fontSize(26)
                .fontWeight(FontWeight.Medium)
                .letterSpacing(3)
                .textAlign(TextAlign.Center)
                .backgroundColor(Color.Transparent)
                .padding(0)
                .height(62)
                .width('100%')
                .maxLength(11)
                .onChange((value: string) => {
                  const digits = DeviceIdentity.normalize(value);
                  this.code = digits.length > 9 ? digits.substring(0, 9) : digits;
                })
            }
            .width('100%')
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })

            // ---- Optional name ----------------------------------------------
            Column() {
              Row({ space: 12 }) {
                Text(this.tr('设备名称（可选）'))
                  .fontSize(TextStyles.body2)
                  .fontColor(C.text(this.isDark))
                  .layoutWeight(1)
                TextInput({ placeholder: this.tr('例如：书房主机'), text: this.name })
                  .placeholderColor(C.text3(this.isDark))
                  .fontColor(C.text2(this.isDark))
                  .fontSize(TextStyles.body2)
                  .textAlign(TextAlign.End)
                  .backgroundColor(Color.Transparent)
                  .padding(0)
                  .height(48)
                  .width(150)
                  .onChange((value: string) => {
                    this.name = value;
                  })
              }
              .width('100%')
              .padding({ left: 14, right: 14 })
              .height(48)
            }
            .width('100%')
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .margin({ top: 12 })

            // ---- Primary action ---------------------------------------------
            Row({ space: 6 }) {
              AppIcon({
                name: 'link',
                iconSize: 17,
                color: this.ready() ? C.onBrand : C.text3(this.isDark),
                strokeWidth: 2
              })
              Text(this.ready() ? this.tr('连接并添加') : this.tr('输入 9 位设备码'))
                .fontSize(TextStyles.body2)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.ready() ? C.onBrand : C.text3(this.isDark))
            }
            .justifyContent(FlexAlign.Center)
            .width('100%')
            .height(46)
            .borderRadius(12)
            .backgroundColor(this.ready() ? C.brand : (this.isDark ? '#2C2C2E' : '#E8EAED'))
            .margin({ top: 16 })
            .onClick(() => this.submit())

            // ---- Scan shortcut ----------------------------------------------
            Row({ space: 12 }) {
              Stack() {
                AppIcon({ name: 'qr', iconSize: 19, color: C.text2(this.isDark), strokeWidth: 1.9 })
              }
              .width(38)
              .height(38)
              .borderRadius(10)
              .backgroundColor(C.fill(this.isDark))

              Column({ space: 2 }) {
                Text(this.tr('扫码添加设备'))
                  .fontSize(TextStyles.body2)
                  .fontColor(C.text(this.isDark))
                Text(this.tr('扫描电脑端显示的二维码'))
                  .fontSize(TextStyles.tiny)
                  .fontColor(C.text3(this.isDark))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              AppIcon({ name: 'chevronRight', iconSize: 15, color: C.text4(this.isDark), strokeWidth: 2 })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .margin({ top: 12 })
            .onClick(() => router.pushUrl({ url: 'pages/QrScanPage' }))

            // ---- How it works -----------------------------------------------
            Text(this.tr('如何开始'))
              .fontSize(17)
              .fontWeight(FontWeight.Medium)
              .fontColor(C.text(this.isDark))
              .width('100%')
              .margin({ top: 26, bottom: 10 })

            Column({ space: 14 }) {
              this.step('1', '安装主机端', 'Windows / macOS / Linux', true)
              this.step('2', '登录账号', '使用同一 Osmium 账号', true)
              this.step('3', '输入设备码', '9 位数字完成配对', false)
            }
            .width('100%')
            .padding(14)
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })

            Row({ space: 8 }) {
              AppIcon({ name: 'info', iconSize: 13, color: C.text3(this.isDark), strokeWidth: 2 })
              Text(this.tr('设备码可在电脑端 Osmium 主界面的「远程访问」中找到。绑定后可在任何地方安全连接。'))
                .fontSize(TextStyles.tiny)
                .fontColor(C.text3(this.isDark))
                .lineHeight(17)
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .padding({ left: 2, right: 2 })
            .margin({ top: 14 })

            Column()
              .width('100%')
              .height(40)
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
