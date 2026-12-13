import { promptAction } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { HistoryEntry } from '../models/Models';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { Store } from '../services/Store';
import { PageHeader } from '../components/Basics';

/**
 * Manual connection page, matched to the Android client: two large rounded
 * fields, a view-only chip with a lock button, one primary action, then the
 * recent-connection list.
 */
@Component
export struct ConnectView {
  @Link isDark: boolean;
  @Link history: HistoryEntry[];
  @Prop vpWidth: number = 360;
  onConnect: (deviceId: string, accessCode: string, sameAccount: boolean, viewOnly: boolean) => void = () => {
  };
  onScan: () => void = () => {
  };
  onRemoveHistory: (entry: HistoryEntry) => void = () => {
  };

  onClearHistory: () => void = () => {
  };

  @State idInput: string = '';
  @State accessCode: string = '';
  @State showAccess: boolean = false;
  @State viewOnly: boolean = false;
  @State remember: boolean = true;
  @StorageLink('lang') lang: string = 'zh-Hans';

  aboutToAppear(): void {
    this.remember = Store.getBool('remember_access', true);
    if (this.remember) {
      const saved = Store.getString('saved_access_code', '');
      if (saved.length > 0 && this.accessCode.length === 0) {
        this.accessCode = saved;
      }
    }
  }

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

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
    return this.idInput.length === 9;
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message, duration: 1800 });
  }

  private pasteCode(): void {
    try {
      pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData) => {
        const text = data.getPrimaryText();
        const digits = DeviceIdentity.normalize(text);
        this.idInput = digits.length > 9 ? digits.substring(0, 9) : digits;
      }).catch(() => {
        this.toast(this.tr('无法读取剪贴板'));
      });
    } catch (e) {
      this.toast(this.tr('无法读取剪贴板'));
    }
  }

  private toggleRemember(): void {
    this.remember = !this.remember;
    Store.setBool('remember_access', this.remember);
    if (!this.remember) {
      Store.setString('saved_access_code', '');
      this.toast(this.tr('已关闭访问密码记忆'));
    } else {
      if (this.accessCode.length > 0) {
        Store.setString('saved_access_code', this.accessCode);
      }
      this.toast(this.tr('已记住访问密码'));
    }
  }

  private submit(): void {
    if (!this.ready()) {
      this.toast(this.tr('请输入 9 位设备码'));
      return;
    }
    if (this.remember && this.accessCode.length > 0) {
      Store.setString('saved_access_code', this.accessCode);
    }
    this.onConnect(this.idInput, this.accessCode, this.accessCode.length === 0, this.viewOnly);
  }

  @Builder
  historyRow(entry: HistoryEntry) {
    Row({ space: 12 }) {
      Stack() {
        AppIcon({ name: 'monitor', iconSize: 22, color: C.text2(this.isDark), strokeWidth: 1.7 })
      }
      .width(46)
      .height(46)
      .borderRadius(12)
      .backgroundColor(C.fill(this.isDark))
      .clip(true)

      Column({ space: 4 }) {
        Text(entry.deviceName.length > 0 ? entry.deviceName : this.tr('远程设备'))
          .fontSize(TextStyles.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(C.text(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 7 }) {
          Text(DeviceIdentity.format(entry.deviceId))
            .fontSize(TextStyles.body2)
            .fontColor(C.text3(this.isDark))

          if (entry.accessCode.length === 0) {
            Row({ space: 3 }) {
              AppIcon({ name: 'lock', iconSize: 9, color: C.brandText(this.isDark), strokeWidth: 2.2 })
              Text(this.tr('免密'))
                .fontSize(10)
                .fontColor(C.brandText(this.isDark))
            }
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor(C.brandSoft(this.isDark))
          }
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Stack() {
        AppIcon({ name: 'x', iconSize: 16, color: C.text3(this.isDark), strokeWidth: 2 })
      }
      .width(34)
      .height(34)
      .onClick(() => this.onRemoveHistory(entry))
    }
    .width('100%')
    .height(72)
    .padding({ left: 14, right: 8 })
    .onClick(() => {
      this.idInput = entry.deviceId;
      this.accessCode = entry.accessCode;
      this.onConnect(entry.deviceId, entry.accessCode, entry.accessCode.length === 0, false);
    })
  }

  build() {
    Column() {
      PageHeader({
        title: '连接',
        isDark: this.isDark,
        vpWidth: this.vpWidth,
        topInset: Layout.topInset(this.vpWidth),
        trailing: (): void => {
          this.scanAction()
        }
      })

      Scroll() {
        Row() {
          Column() {
            Column({ space: 12 }) {
              // ---- Device code -------------------------------------------------
              Row() {
                TextInput({ placeholder: this.tr('9位设备码'), text: this.pretty(this.idInput) })
                  .placeholderColor(C.text3(this.isDark))
                  .fontColor(C.text(this.isDark))
                  .fontSize(TextStyles.body)
                  .letterSpacing(1.6)
                  .backgroundColor(Color.Transparent)
                  .padding({ left: 16, right: 0 })
                  .height(56)
                  .layoutWeight(1)
                  .maxLength(11)
                  .onChange((value: string) => {
                    const digits = DeviceIdentity.normalize(value);
                    this.idInput = digits.length > 9 ? digits.substring(0, 9) : digits;
                  })

                Stack() {
                  AppIcon({ name: 'copy', iconSize: 19, color: C.text3(this.isDark), strokeWidth: 1.8 })
                }
                .width(48)
                .height(56)
                .onClick(() => this.pasteCode())
              }
              .width('100%')
              .height(56)
              .borderRadius(14)
              .backgroundColor(C.cardSoft(this.isDark))

              // ---- Access code -------------------------------------------------
              Row() {
                TextInput({ placeholder: this.tr('访问密码'), text: this.accessCode })
                  .placeholderColor(C.text3(this.isDark))
                  .fontColor(C.text(this.isDark))
                  .fontSize(TextStyles.body)
                  .backgroundColor(Color.Transparent)
                  .padding({ left: 16, right: 0 })
                  .height(56)
                  .layoutWeight(1)
                  .type(this.showAccess ? InputType.Normal : InputType.Password)
                  .showPasswordIcon(false)
                  .onChange((value: string) => {
                    this.accessCode = value;
                  })

                Stack() {
                  AppIcon({
                    name: this.showAccess ? 'eye' : 'eyeOff',
                    iconSize: 19,
                    color: C.text3(this.isDark),
                    strokeWidth: 1.8
                  })
                }
                .width(48)
                .height(56)
                .onClick(() => {
                  this.showAccess = !this.showAccess;
                })
              }
              .width('100%')
              .height(56)
              .borderRadius(14)
              .backgroundColor(C.cardSoft(this.isDark))

              // ---- View only + access-code lock --------------------------------
              Row() {
                Row({ space: 6 }) {
                  AppIcon({
                    name: 'eye',
                    iconSize: 15,
                    color: this.viewOnly ? C.brandText(this.isDark) : C.text3(this.isDark),
                    strokeWidth: 1.9
                  })
                  Text(this.tr('仅观看'))
                    .fontSize(TextStyles.body2)
                    .fontColor(this.viewOnly ? C.brandText(this.isDark) : C.text2(this.isDark))
                }
                .height(38)
                .padding({ left: 14, right: 14 })
                .borderRadius(19)
                .backgroundColor(this.viewOnly ? C.brandSoft(this.isDark) : C.cardSoft(this.isDark))
                .onClick(() => {
                  this.viewOnly = !this.viewOnly;
                })

                Blank()

                Stack() {
                  AppIcon({
                    name: this.remember ? 'lock' : 'unlock',
                    iconSize: 17,
                    color: this.remember ? C.brandText(this.isDark) : C.text3(this.isDark),
                    strokeWidth: 2
                  })
                }
                .width(42)
                .height(42)
                .borderRadius(12)
                .backgroundColor(this.remember
                  ? C.brandSoft(this.isDark)
                  : C.cardSoft(this.isDark))
                .onClick(() => this.toggleRemember())
              }
              .width('100%')

              // ---- Primary action ----------------------------------------------
              Row({ space: 8 }) {
                AppIcon({
                  name: 'bolt',
                  iconSize: 18,
                  color: C.onBrand,
                  strokeWidth: 2.2
                })
                Text(this.tr('立即连接'))
                  .fontSize(TextStyles.body)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(C.onBrand)
              }
              .width('100%')
              .height(58)
              .justifyContent(FlexAlign.Center)
              .borderRadius(16)
              .backgroundColor(C.brand)
              .onClick(() => this.submit())
            }
            .width('100%')
            .padding(18)
            .borderRadius(20)
            .backgroundColor(C.card(this.isDark))
            .margin({ top: 4 })

            // ---- Recent connections ----------------------------------------------
            Row() {
              Text(this.tr('最近连接'))
                .fontSize(TextStyles.section)
                .fontWeight(FontWeight.Bold)
                .fontColor(C.text(this.isDark))
              Blank()
            }
            .width('100%')
            .height(30)
            .margin({ top: 26, bottom: 10 })

            if (this.history.length === 0) {
              Column({ space: 6 }) {
                AppIcon({ name: 'history', iconSize: 22, color: C.text4(this.isDark), strokeWidth: 1.8 })
                Text(this.tr('暂无连接记录'))
                  .fontSize(TextStyles.body2)
                  .fontColor(C.text3(this.isDark))
              }
              .width('100%')
              .height(104)
              .justifyContent(FlexAlign.Center)
              .borderRadius(18)
              .backgroundColor(C.card(this.isDark))
            } else {
              Column() {
                ForEach(this.history, (entry: HistoryEntry, index: number) => {
                  this.historyRow(entry)
                  if (index < this.history.length - 1) {
                    Divider()
                      .strokeWidth(0.5)
                      .color(C.line(this.isDark))
                      .margin({ left: 72, right: 14 })
                  }
                }, (entry: HistoryEntry) => entry.deviceId + '|' + entry.accessCode + '|' + entry.sameAccount)
              }
              .width('100%')
              .borderRadius(18)
              .backgroundColor(C.card(this.isDark))
              .clip(true)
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
}
