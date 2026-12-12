import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { Device, HistoryEntry } from '../models/Models';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { GradientButton, SectionHeader, EmptyState } from '../components/Basics';
import { HistoryRow } from '../components/Cards';

@Component
export struct ConnectView {
  @Link isDark: boolean;
  @Link history: HistoryEntry[];
  @Link devices: Device[];
  @Prop vpWidth: number = 360;
  onConnect: (deviceId: string, accessCode: string, sameAccount: boolean) => void = () => {
  };
  onScan: () => void = () => {
  };
  onRemoveHistory: (entry: HistoryEntry) => void = () => {
  };

  onClearHistory: () => void = () => {
  };
  private scroller: Scroller = new Scroller();

  @State idInput: string = '';
  @State accessCode: string = '';
  @State sameAccount: boolean = true;
  @State showAccess: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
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

  private connectionLabel(): string {
    if (this.idInput.length !== 9) return this.tr('输入 9 位设备码');
    if (!this.ready()) return this.tr('请输入访问码');
    const hint = DeviceIdentity.findOnlineDevice(this.devices, this.idInput)?.connectionHint();
    return hint ? this.tr(hint) : this.trf('连接到 {0}', this.pretty(this.idInput));
  }

  private ready(): boolean {
    return this.idInput.length === 9 && (this.sameAccount || this.accessCode.trim().length > 0);
  }

  private connect(): void {
    if (!this.ready()) return;
    this.onConnect(this.idInput, this.accessCode, this.sameAccount);
    this.accessCode = '';
    this.showAccess = false;
  }

  private reconnect(entry: HistoryEntry): void {
    this.accessCode = '';
    this.showAccess = false;
    if (entry.sameAccount) {
      this.onConnect(entry.deviceId, '', true);
      return;
    }
    this.idInput = DeviceIdentity.normalize(entry.deviceId);
    this.sameAccount = false;
    this.scroller.scrollEdge(Edge.Top);
  }

  build() {
    Column() {
      Scroll(this.scroller) {
        Row() {
          Column() {
          Row() {
            Column({ space: 2 }) {
              Text(this.tr('连接'))
                .fontSize(30)
                .fontWeight(FontWeight.Bold)
                .fontColor(C.text(this.isDark))
              Text(this.tr('输入设备码，或扫描主机端二维码'))
                .fontSize(TextStyles.body2)
                .fontColor(C.text2(this.isDark))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ top: 6, bottom: 16 })

          Column({ space: 8 }) {
            Row() {
              Text(this.tr('设备码'))
                .fontSize(TextStyles.caption)
                .fontColor(C.text2(this.isDark))
              Blank()
              Row({ space: 4 }) {
                AppIcon({ name: 'qr', iconSize: 13, color: C.brand, strokeWidth: 1.9 })
                Text(this.tr('扫码'))
                  .fontSize(TextStyles.caption)
                  .fontColor(C.brand)
              }
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(C.radiusFull)
              .backgroundColor(C.fill(this.isDark))
              .onClick(() => this.onScan())
            }
            .width('100%')

            TextInput({ placeholder: '000 000 000', text: this.pretty(this.idInput) })
              .placeholderColor(C.text3(this.isDark))
              .fontColor(C.text(this.isDark))
              .fontSize(24)
              .fontWeight(FontWeight.Medium)
              .letterSpacing(4)
              .textAlign(TextAlign.Center)
              .backgroundColor(C.fill(this.isDark))
              .borderRadius(C.radiusSmall)
              .height(56)
              .width('100%')
              .maxLength(11)
              .onChange((value: string) => {
                const digits = DeviceIdentity.normalize(value);
                this.idInput = digits.length > 9 ? digits.substring(0, 9) : digits;
              })

            Text(this.tr(this.sameAccount ? '访问码（可选）' : '请输入访问码'))
              .fontSize(TextStyles.caption)
              .fontColor(C.text2(this.isDark))
              .margin({ top: 8 })

            Row() {
              TextInput({ placeholder: this.tr(this.sameAccount ? '同账号连接可留空' : '请输入访问码'), text: this.accessCode })
                .placeholderColor(C.text3(this.isDark))
                .fontColor(C.text(this.isDark))
                .fontSize(TextStyles.body2)
                .backgroundColor(Color.Transparent)
                .padding(0)
                .height(46)
                .layoutWeight(1)
                .type(this.showAccess ? InputType.Normal : InputType.Password)
                .showPasswordIcon(false)
                .onChange((value: string) => {
                  this.accessCode = value;
                })

              Stack() {
                AppIcon({
                  name: this.showAccess ? 'eyeOff' : 'eye',
                  iconSize: 17,
                  color: C.text3(this.isDark),
                  strokeWidth: 1.8
                })
              }
              .width(36)
              .height(36)
              .borderRadius(18)
              .onClick(() => {
                this.showAccess = !this.showAccess;
              })
            }
            .width('100%')
            .height(48)
            .padding({ left: 12, right: 6 })
            .borderRadius(C.radiusSmall)
            .backgroundColor(C.fill(this.isDark))

            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text(this.tr('同账号免密码连接'))
                  .fontSize(TextStyles.body2)
                  .fontColor(C.text(this.isDark))
                Text(this.tr('设备与当前账号绑定时可跳过访问码'))
                  .fontSize(TextStyles.tiny)
                  .fontColor(C.text3(this.isDark))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.sameAccount })
                .selectedColor(C.brand)
                .onChange((value: boolean) => {
                  this.sameAccount = value;
                })
            }
            .width('100%')
            .padding({ top: 12, bottom: 4 })

            GradientButton({
              label: this.connectionLabel(),
              isEnabled: this.ready() && DeviceIdentity.findOnlineDevice(this.devices, this.idInput)?.allowRemote !== false,
              isDark: this.isDark,
              onTap: () => this.connect()
            })

            Row({ space: 6 }) {
              AppIcon({ name: 'info', iconSize: 13, color: C.text3(this.isDark), strokeWidth: 1.9 })
              Text(this.tr('在电脑上安装 Osmium 主机端并登录同一账号，即可获取设备码'))
                .fontSize(TextStyles.tiny)
                .fontColor(C.text3(this.isDark))
                .layoutWeight(1)
            }
            .width('100%')
            .margin({ top: 4 })
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.5, color: C.line(this.isDark) })
          .margin({ top: 4 })

          Row() {
            SectionHeader({
              title: '最近连接',
              action: this.history.length > 0 ? '清除' : '',
              isDark: this.isDark,
              onAction: () => this.onClearHistory()
            })
          }
          .width('100%')
          .margin({ top: 24 })

          if (this.history.length === 0) {
            EmptyState({
              icon: 'history',
              title: '暂无连接记录',
              subtitle: '这里只保存设备信息，不保存访问码。',
              isDark: this.isDark
            })
          } else {
            Column() {
              ForEach(this.history, (entry: HistoryEntry, index: number) => {
                HistoryRow({
                  name: entry.deviceName,
                  deviceId: entry.deviceId,
                  allowRemote: DeviceIdentity.findOnlineDevice(this.devices, entry.deviceId)?.allowRemote !== false,
                  connectionHint: DeviceIdentity.findOnlineDevice(this.devices, entry.deviceId)?.connectionHint() ?? '',
                  isDark: this.isDark,
                  grouped: true,
                  onTap: () => this.reconnect(entry),
                  onRemove: () => this.onRemoveHistory(entry)
                })
                if (index < this.history.length - 1) {
                  Divider()
                    .strokeWidth(0.5)
                    .color(C.line(this.isDark))
                    .margin({ left: 68, right: 16 })
                }
              }, (entry: HistoryEntry) => entry.deviceId + '|' + entry.sameAccount +
                '|' + (DeviceIdentity.findOnlineDevice(this.devices, entry.deviceId)?.connectionHint() ?? ''))
            }
            .width('100%')
            .borderRadius(16)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .clip(true)
          }

          Column()
            .width('100%')
            .height(118)
          }
          .width('100%')
          .constraintSize({ maxWidth: Layout.formMax(this.vpWidth) })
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
