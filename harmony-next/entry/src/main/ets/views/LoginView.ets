import { common, Want } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { T } from '../common/I18n';
import { AccountSession, ChallengeInfo } from '../models/Models';
import { DeviceIdentity } from '../services/DeviceIdentity';
import { OsmiumApi } from '../services/OsmiumApi';
import { Store } from '../services/Store';

const POLL_INTERVAL: number = 5000;
const LONG_POLL_THRESHOLD: number = 11000;

@Component
export struct LoginView {
  @Prop isDark: boolean = false;
  onSuccess: (session: AccountSession) => void = () => {
  };

  @State pageWidth: number = 360;
  @State email: string = '';
  @State password: string = '';
  @State loading: boolean = false;
  @State error: string = '';
  @State showPassword: boolean = false;
  @State challenge: ChallengeInfo | null = null;
  @State challengeError: string = '';
  @State captchaLoading: boolean = true;
  @State waiting: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }

  private controller: webview.WebviewController = new webview.WebviewController();
  private pollTimer: number = -1;
  private pollingChallenge: ChallengeInfo | null = null;
  private resultNotificationReceived: boolean = false;

  aboutToDisappear(): void {
    this.stopPolling();
    this.challenge = null;
  }

  private async submit(): Promise<void> {
    if (this.loading) {
      return;
    }
    const email = this.email.trim().toLowerCase();
    if (email.indexOf('@') < 0 || email.length < 5) {
      this.error = '请输入有效的邮箱地址';
      return;
    }
    if (this.password.length < 4) {
      this.error = '密码至少需要 4 位字符';
      return;
    }
    this.loading = true;
    this.error = '';
    const outcome = await OsmiumApi.login(
      email,
      this.password,
      DeviceIdentity.getDeviceId(),
      DeviceIdentity.getDeviceName(),
      DeviceIdentity.osVersion(),
      DeviceIdentity.getDeviceSecret()
    );
    this.loading = false;
    if (outcome.ok && outcome.session !== null) {
      Store.saveSession(outcome.session);
      this.onSuccess(outcome.session);
      return;
    }
    if (outcome.challenge !== null) {
      this.challenge = outcome.challenge;
      this.challengeError = '';
      this.captchaLoading = true;
      this.waiting = true;
      this.resultNotificationReceived = false;
      this.pollOnce();
      return;
    }
    this.error = outcome.message;
  }

  private schedulePoll(delay: number): void {
    this.cancelPollTimer();
    this.pollTimer = setTimeout(() => {
      this.pollTimer = -1;
      this.pollOnce();
    }, delay);
  }

  private cancelPollTimer(): void {
    if (this.pollTimer >= 0) {
      clearTimeout(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private stopPolling(): void {
    this.cancelPollTimer();
    this.waiting = false;
  }

  private onResultNavigation(target: string): boolean {
    if (!target.startsWith(OsmiumApi.baseUrl() + '/api/auth/result?')) {
      return false;
    }
    if (!this.resultNotificationReceived && this.challenge !== null && this.waiting) {
      this.resultNotificationReceived = true;
      this.schedulePoll(0);
    }
    return true;
  }

  private async pollOnce(): Promise<void> {
    const challenge = this.challenge;
    if (challenge === null || this.pollingChallenge === challenge || !this.waiting) {
      return;
    }
    if (Math.floor(Date.now() / 1000) - challenge.receivedAt > challenge.expiresIn + 30) {
      this.stopPolling();
      this.challengeError = this.tr('安全验证已超时，请关闭后重新登录');
      return;
    }
    this.pollingChallenge = challenge;
    const started = Date.now();
    const notifiedBeforeRequest = this.resultNotificationReceived;
    const outcome = await OsmiumApi.pollChallenge(challenge, this.email.trim().toLowerCase());
    if (this.pollingChallenge === challenge) {
      this.pollingChallenge = null;
    }
    if (this.challenge !== challenge || !this.waiting) {
      return;
    }
    if (outcome.ok && outcome.session !== null) {
      const session = outcome.session;
      this.stopPolling();
      this.challenge = null;
      Store.saveSession(session);
      this.onSuccess(session);
      return;
    }
    if (outcome.pending) {
      this.challengeError = '';
      this.schedulePoll(
        (!notifiedBeforeRequest && this.resultNotificationReceived) ||
        Date.now() - started >= LONG_POLL_THRESHOLD ? 0 : POLL_INTERVAL);
      return;
    }
    if (outcome.networkError) {
      // Keep the challenge alive and retry on the next tick instead of
      // throwing away a captcha the user has already started.
      this.challengeError = this.tr(outcome.message) + this.tr('，正在重试');
      this.schedulePoll(POLL_INTERVAL);
      return;
    }
    // The server finished the challenge with a definitive answer (wrong
    // password, locked account, expired challenge...). The page shows the raw
    // JSON, so dismiss it and surface the mapped error on the login form.
    this.closeChallenge();
    this.error = outcome.message;
  }

  private closeChallenge(): void {
    this.stopPolling();
    this.challenge = null;
    this.challengeError = '';
    try {
      this.controller.stop();
    } catch (_) {
    }
  }

  private openInBrowser(): void {
    const challenge = this.challenge;
    if (challenge === null) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const want: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: challenge.captchaUrl
    };
    context.startAbility(want).catch(() => {
      this.challengeError = this.tr('无法打开浏览器，请在本页完成验证');
    });
  }

  build() {
    Stack() {
      if (this.challenge !== null) {
        this.challengePage();
      } else {
        this.loginPage();
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C.bg(this.isDark))
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.pageWidth = Number(newArea.width);
    })
  }

  @Builder
  loginPage() {
    Scroll() {
      Row() {
        Column() {
          // Compact brand row instead of a centred splash: the account form is
          // the content, so the logo only has to identify the app.
          Row({ space: 11 }) {
            Image($r('app.media.osmium_logo'))
              .width(44)
              .height(44)
              .objectFit(ImageFit.Contain)
              .borderRadius(11)

            Column({ space: 2 }) {
              Text('Osmium')
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor(C.text(this.isDark))
              Text(this.tr('远程桌面与游戏串流'))
                .fontSize(TextStyles.tiny)
                .fontColor(C.text3(this.isDark))
            }
            .alignItems(HorizontalAlign.Start)

            Blank()
          }
          .width('100%')
          .height(56)
          .padding({ top: 4 })

          Text(this.tr('登录账号'))
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(C.text(this.isDark))
            .width('100%')
            .margin({ top: 30 })

          Text(this.tr('登录后即可同步设备、连接记录与快捷启动'))
            .fontSize(TextStyles.body2)
            .fontColor(C.text2(this.isDark))
            .width('100%')
            .margin({ top: 6, bottom: 20 })

          Column() {
            Row({ space: 10 }) {
              AppIcon({ name: 'mail', iconSize: 17, color: C.text3(this.isDark), strokeWidth: 1.8 })
              TextInput({ placeholder: this.tr('邮箱'), text: this.email })
                .placeholderColor(C.text3(this.isDark))
                .fontColor(C.text(this.isDark))
                .fontSize(TextStyles.body2)
                .backgroundColor(Color.Transparent)
                .padding(0)
                .height(52)
                .layoutWeight(1)
                .type(InputType.Email)
                .enterKeyType(EnterKeyType.Next)
                .onChange((value: string) => {
                  this.email = value;
                  this.error = '';
                })
            }
            .width('100%')
            .padding({ left: 14, right: 14 })
            .height(52)

            Divider()
              .strokeWidth(0.5)
              .color(C.line(this.isDark))
              .margin({ left: 41, right: 14 })

            Row({ space: 10 }) {
              AppIcon({ name: 'lock', iconSize: 17, color: C.text3(this.isDark), strokeWidth: 1.8 })
              TextInput({ placeholder: this.tr('密码'), text: this.password })
                .placeholderColor(C.text3(this.isDark))
                .fontColor(C.text(this.isDark))
                .fontSize(TextStyles.body2)
                .backgroundColor(Color.Transparent)
                .padding(0)
                .height(52)
                .layoutWeight(1)
                .type(this.showPassword ? InputType.Normal : InputType.Password)
                .showPasswordIcon(false)
                .enterKeyType(EnterKeyType.Done)
                .onChange((value: string) => {
                  this.password = value;
                  this.error = '';
                })
                .onSubmit(() => {
                  this.submit();
                })
              Stack() {
                AppIcon({
                  name: this.showPassword ? 'eyeOff' : 'eye',
                  iconSize: 17,
                  color: C.text3(this.isDark),
                  strokeWidth: 1.8
                })
              }
              .width(30)
              .height(38)
              .onClick(() => {
                this.showPassword = !this.showPassword;
              })
            }
            .width('100%')
            .padding({ left: 14, right: 10 })
            .height(52)
          }
          .width('100%')
          .borderRadius(14)
          .backgroundColor(C.card(this.isDark))
          .border({ width: 0.5, color: C.line(this.isDark) })
          .clip(true)

          if (this.error.length > 0) {
            Row({ space: 6 }) {
              AppIcon({ name: 'alert', iconSize: 13, color: C.red, strokeWidth: 2 })
              Text(this.tr(this.error))
                .fontSize(TextStyles.caption)
                .fontColor(C.red)
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 2 })
            .margin({ top: 12 })
          }

          Row({ space: 8 }) {
            if (this.loading) {
              LoadingProgress()
                .width(18)
                .height(18)
                .color(C.onBrand)
            }
            Text(this.loading ? this.tr('正在登录') : this.tr('登录'))
              .fontSize(TextStyles.body2)
              .fontWeight(FontWeight.Medium)
              .fontColor(C.onBrand)
          }
          .justifyContent(FlexAlign.Center)
          .width('100%')
          .height(46)
          .borderRadius(12)
          .backgroundColor(C.brand)
          .opacity(this.loading ? 0.7 : 1)
          .margin({ top: 18 })
          .onClick(() => {
            this.submit();
          })

          Row({ space: 6 }) {
            Text(this.tr('还没有账号？'))
              .fontSize(TextStyles.tiny)
              .fontColor(C.text3(this.isDark))
            Text(this.tr('前往官网注册'))
              .fontSize(TextStyles.tiny)
              .fontColor(C.brandText(this.isDark))
              .onClick(() => this.openHomepage())
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ top: 20 })

          Text(this.tr('登录即表示同意《服务条款》与《隐私政策》'))
            .fontSize(TextStyles.tiny)
            .fontColor(C.text3(this.isDark))
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 14 })

          Row({ space: 5 }) {
            Circle()
              .width(5)
              .height(5)
              .fill(C.green)
            Text('api.osmiumremote.org')
              .fontSize(TextStyles.tiny)
              .fontColor(C.text4(this.isDark))
          }
          .justifyContent(FlexAlign.Center)
          .width('100%')
          .margin({ top: 26, bottom: 32 })
        }
        .width('100%')
        .constraintSize({ maxWidth: 480 })
        .padding({ left: C.pagePadding, right: C.pagePadding, top: 28, bottom: 24 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
    .backgroundColor(C.bg(this.isDark))
  }

  private openHomepage(): void {
    const context = getContext(this) as common.UIAbilityContext;
    context.openLink('https://osmiumremote.org').catch(() => {
      this.error = '无法打开官网，请稍后再试';
    });
  }

  @Builder
  challengePage() {
    Column() {
      Row({ space: 8 }) {
        Row() {
          AppIcon({ name: 'close', iconSize: 20, color: C.text(this.isDark), strokeWidth: 2 })
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .borderRadius(20)
        .onClick(() => this.closeChallenge())

        Column({ space: 1 }) {
          Text(this.tr('安全验证'))
            .fontSize(TextStyles.section)
            .fontWeight(FontWeight.Medium)
            .fontColor(C.text(this.isDark))
          Text(this.tr('完成验证后将自动登录'))
            .fontSize(TextStyles.tiny)
            .fontColor(C.text3(this.isDark))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.waiting) {
          Row({ space: 4 }) {
            LoadingProgress()
              .width(14)
              .height(14)
              .color(C.brandText(this.isDark))
            Text(this.tr('等待中'))
              .fontSize(TextStyles.tiny)
              .fontColor(C.brandText(this.isDark))
          }
          .padding({ left: 8, right: 10, top: 4, bottom: 4 })
          .borderRadius(C.radiusFull)
          .backgroundColor(C.brandSoft(this.isDark))
        }
      }
      .width('100%')
      .height(64)
      .padding({ left: 12, right: C.pagePadding })

      Stack({ alignContent: Alignment.Center }) {
        if (this.challenge !== null) {
          Web({ src: this.challenge.captchaUrl, controller: this.controller })
            .width('100%')
            .height('100%')
            .backgroundColor(Color.White)
            .javaScriptAccess(true)
            .domStorageAccess(true)
            .fileAccess(false)
            .onLoadIntercept((event) => {
              return event !== undefined && event.data.isMainFrame() &&
                this.onResultNavigation(event.data.getRequestUrl());
            })
            .onPageBegin((event) => {
              if (event !== undefined && this.onResultNavigation(event.url)) return;
              this.captchaLoading = true;
            })
            .onPageEnd(() => {
              this.captchaLoading = false;
            })
        }
        if (this.captchaLoading) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(28)
              .height(28)
              .color(C.brandText(this.isDark))
            Text(this.tr('正在加载验证'))
              .fontSize(TextStyles.body2)
              .fontColor(C.text2(this.isDark))
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor(C.bg(this.isDark))
        }
      }
      .width('100%')
      .layoutWeight(1)
      .borderRadius(C.radius)
      .clip(true)
      .backgroundColor(Color.White)

      if (this.challengeError.length > 0) {
        Row({ space: 6 }) {
          AppIcon({ name: 'alert', iconSize: 14, color: C.red, strokeWidth: 2 })
          Text(this.challengeError)
            .fontSize(TextStyles.caption)
            .fontColor(C.red)
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ top: 10, bottom: 2 })
      }

      Row({ space: 10 }) {
        Text(this.tr('在浏览器中打开'))
          .fontSize(TextStyles.body2)
          .fontColor(C.brandText(this.isDark))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .height(44)
          .borderRadius(22)
          .backgroundColor(C.brandSoft(this.isDark))
          .onClick(() => this.openInBrowser())

        Text(this.tr('取消'))
          .fontSize(TextStyles.body2)
          .fontColor(C.text2(this.isDark))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .height(44)
          .borderRadius(22)
          .backgroundColor(C.fill(this.isDark))
          .onClick(() => this.closeChallenge())
      }
      .width('100%')
      .margin({ top: 12, bottom: 8 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: C.pagePadding, right: C.pagePadding, top: 44 })
    .backgroundColor(C.bg(this.isDark))
  }
}
