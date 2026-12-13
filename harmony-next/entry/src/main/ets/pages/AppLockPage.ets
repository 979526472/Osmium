import { promptAction, router } from '@kit.ArkUI';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { NavHeader, ValueRow } from '../components/Basics';
import { PinPad } from '../components/PinPad';
import { AppLock } from '../services/AppLock';

/**
 * Settings page for the local application lock. Setting, changing and turning
 * off the password all use the same numeric keypad as the launch lock so the
 * flow feels like one HarmonyOS system surface.
 */
@Entry
@Component
struct AppLockPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';
  @State pageWidth: number = 360;
  @State lockOn: boolean = false;
  @State mode: string = 'intro';
  @State pin: string = '';
  @State firstPin: string = '';
  @State error: string = '';
  @State busy: boolean = false;

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  aboutToAppear(): void {
    this.lockOn = AppLock.isEnabled();
  }

  private start(mode: string): void {
    this.mode = mode;
    this.pin = '';
    this.firstPin = '';
    this.error = '';
    this.busy = false;
  }

  private goBack(): void {
    if (this.mode !== 'intro') {
      this.start('intro');
      return;
    }
    router.back();
  }

  private addDigit(digit: string): void {
    if (this.busy || this.pin.length >= AppLock.PIN_LENGTH) {
      return;
    }
    this.pin = this.pin + digit;
    this.error = '';
    if (this.pin.length === AppLock.PIN_LENGTH) {
      this.complete();
    }
  }

  private removeDigit(): void {
    if (this.busy) {
      return;
    }
    this.pin = this.pin.slice(0, Math.max(0, this.pin.length - 1));
  }

  private async complete(): Promise<void> {
    this.busy = true;
    const pin = this.pin;
    try {
      if (this.mode === 'setupNew') {
        this.firstPin = pin;
        this.pin = '';
        this.mode = 'setupConfirm';
      } else if (this.mode === 'setupConfirm') {
        if (pin === this.firstPin) {
          await AppLock.setPin(pin);
          this.lockOn = true;
          this.start('intro');
          promptAction.showToast({ message: this.tr('应用锁已开启') });
        } else {
          this.firstPin = '';
          this.pin = '';
          this.mode = 'setupNew';
          this.error = this.tr('两次输入不一致，请重新设置');
        }
      } else if (this.mode === 'verifyChange') {
        if (await AppLock.verify(pin)) {
          this.firstPin = '';
          this.pin = '';
          this.mode = 'setupNew';
          this.error = '';
        } else {
          this.pin = '';
          this.error = this.tr('密码错误，请重试');
        }
      } else if (this.mode === 'verifyOff') {
        if (await AppLock.verify(pin)) {
          AppLock.disable();
          this.lockOn = false;
          this.start('intro');
          promptAction.showToast({ message: this.tr('应用锁已关闭') });
        } else {
          this.pin = '';
          this.error = this.tr('密码错误，请重试');
        }
      }
    } catch (e) {
      this.pin = '';
      this.error = this.tr('密码错误，请重试');
    } finally {
      this.busy = false;
    }
  }

  private flowTitle(): string {
    if (this.mode === 'setupNew') {
      return this.tr('设置密码');
    }
    if (this.mode === 'setupConfirm') {
      return this.tr('确认密码');
    }
    if (this.mode === 'verifyChange') {
      return this.tr('验证当前密码');
    }
    return this.tr('关闭应用锁');
  }

  private flowHint(): string {
    if (this.mode === 'setupNew') {
      return this.tr('输入 4 位数字密码');
    }
    if (this.mode === 'setupConfirm') {
      return this.tr('再次输入以确认');
    }
    if (this.mode === 'verifyChange') {
      return this.tr('输入当前密码以继续');
    }
    return this.tr('输入当前密码以确认关闭');
  }

  @Builder
  pinDots() {
    Row({ space: 18 }) {
      ForEach([0, 1, 2, 3], (index: number) => {
        Stack()
          .width(13)
          .height(13)
          .borderRadius(7)
          .backgroundColor(index < this.pin.length ? C.text(this.isDark) : Color.Transparent)
          .border({
            width: index < this.pin.length ? 0 : 1.5,
            color: C.text4(this.isDark)
          })
      }, (index: number) => index.toString())
    }
    .justifyContent(FlexAlign.Center)
    .margin({ top: 30 })
  }

  @Builder
  heroCard() {
    Column({ space: 12 }) {
      Stack() {
        AppIcon({ name: 'lock', iconSize: 30, color: C.text2(this.isDark), strokeWidth: 1.8 })
      }
      .width(66)
      .height(66)
      .borderRadius(19)
      .backgroundColor(C.fill(this.isDark))

      Text(this.tr('应用锁'))
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(C.text(this.isDark))

      Text(this.tr(this.lockOn ? '已开启：启动 Osmium 时需要输入密码' : '未开启：启动时直接进入'))
        .fontSize(TextStyles.body2)
        .fontColor(C.text3(this.isDark))
        .textAlign(TextAlign.Center)
        .lineHeight(21)
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 28, bottom: 28 })
    .borderRadius(C.radius)
    .backgroundColor(C.card(this.isDark))
  }

  @Builder
  introContent() {
    this.heroCard()

    Row({ space: 10 }) {
      AppIcon({ name: 'shield', iconSize: 18, color: C.text3(this.isDark), strokeWidth: 1.8 })
      Text(this.tr('开启后，每次启动 Osmium 都需要输入 4 位密码。密码只保存在本机，不会上传到服务器。'))
        .fontSize(TextStyles.caption)
        .fontColor(C.text3(this.isDark))
        .lineHeight(19)
        .layoutWeight(1)
    }
    .width('100%')
    .padding(16)
    .borderRadius(14)
    .backgroundColor(C.cardSoft(this.isDark))
    .margin({ top: 14 })

    if (this.lockOn) {
      Column() {
        ValueRow({
          icon: 'key',
          title: '修改密码',
          isDark: this.isDark,
          onTap: () => this.start('verifyChange')
        })
        ValueRow({
          icon: 'unlock',
          title: '关闭应用锁',
          isDark: this.isDark,
          showDivider: false,
          onTap: () => this.start('verifyOff')
        })
      }
      .width('100%')
      .margin({ top: 20 })
      .borderRadius(14)
      .backgroundColor(C.card(this.isDark))
      .border({ width: 0.5, color: C.line(this.isDark) })
      .clip(true)
    } else {
      Text(this.tr('设置密码'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .textAlign(TextAlign.Center)
        .width('100%')
        .height(50)
        .borderRadius(25)
        .backgroundColor(C.brand)
        .margin({ top: 20 })
        .onClick(() => this.start('setupNew'))
    }

    Text(this.tr('密码仅保存在本机'))
      .fontSize(TextStyles.tiny)
      .fontColor(C.text4(this.isDark))
      .margin({ top: 18 })
  }

  @Builder
  flowContent() {
    Stack() {
      AppIcon({ name: 'lock', iconSize: 20, color: C.text2(this.isDark), strokeWidth: 2 })
    }
    .width(46)
    .height(46)
    .borderRadius(23)
    .backgroundColor(C.fill(this.isDark))
    .margin({ top: 6 })

    Text(this.flowTitle())
      .fontSize(21)
      .fontWeight(FontWeight.Bold)
      .fontColor(C.text(this.isDark))
      .letterSpacing(-0.2)
      .margin({ top: 14 })

    Text(this.flowHint())
      .fontSize(TextStyles.body2)
      .fontColor(C.text3(this.isDark))
      .margin({ top: 6 })

    this.pinDots()

    Text(this.error)
      .fontSize(TextStyles.caption)
      .fontColor(C.red)
      .height(18)
      .margin({ top: 14 })
      .opacity(this.error.length > 0 ? 1 : 0)

    PinPad({
      isDark: this.isDark,
      inputEnabled: !this.busy,
      onDigit: (digit: string) => this.addDigit(digit),
      onDelete: () => this.removeDigit()
    })
      .margin({ top: 6 })

    Text(this.tr('取消'))
      .fontSize(TextStyles.body2)
      .fontColor(C.text2(this.isDark))
      .padding({ left: 20, right: 20, top: 10, bottom: 10 })
      .margin({ top: 12 })
      .onClick(() => this.start('intro'))
  }

  build() {
    Column() {
      Row() {
        NavHeader({
          title: '应用锁',
          isDark: this.isDark,
          onBack: () => this.goBack()
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: Layout.topInset(this.pageWidth) })

      Scroll() {
        Column() {
          Row() {
            Column() {
              if (this.mode === 'intro') {
                this.introContent()
              } else {
                this.flowContent()
              }
            }
            .width('100%')
            .constraintSize({ maxWidth: Layout.formMax(this.pageWidth) })
            .padding({
              left: C.pagePadding,
              right: C.pagePadding,
              top: this.mode === 'intro' ? 12 : 0,
              bottom: this.mode === 'intro' ? 0 : 28
            })
            .alignItems(HorizontalAlign.Center)
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .constraintSize({ minHeight: '100%' })
        .justifyContent(this.mode === 'intro' ? FlexAlign.Start : FlexAlign.Center)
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
