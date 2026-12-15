
import common from '@ohos.app.ability.common';
import { webview } from '@kit.ArkWeb'
import { SessionInput } from '../bridge/SessionInput'
import { Verification } from '../bridge/Verification'
import { FlutterPage } from '@ohos/flutter_ohos'

let storage = LocalStorage.getShared()
const EVENT_BACK_PRESS = 'EVENT_BACK_PRESS'

@Entry(storage)
@Component
struct Index {
  private context = getContext(this) as common.UIAbilityContext
  @LocalStorageLink('viewId') viewId: string = "";

  @StorageLink('osmiumVerificationUrl') challenge: string = ''
  private web = new webview.WebviewController()

  @Builder
  launchScreen() {
    Stack() {
      Image($r('app.media.icon')).width(128).height(128).objectFit(ImageFit.Contain)
    }
    .width('100%').height('100%')
    .backgroundColor($r('app.color.start_window_background'))
    .transition(TransitionEffect.OPACITY.animation({ duration: 220, curve: Curve.EaseOut }))
  }

  build() {
    Stack() {
      FlutterPage({ viewId: this.viewId, splashScreenView: this.launchScreen })
      if (this.challenge.length > 0) {
        Column() {
          Row() {
            Button('×', { type: ButtonType.Circle })
              .onClick(() => Verification.close(false))
            Text($r('app.string.captcha_title')).fontSize(18).margin({ left: 14 })
            Blank()
            Button('↻', { type: ButtonType.Circle }).onClick(() => this.web.refresh())
          }.width('100%').padding(12)
          Web({ src: this.challenge, controller: this.web })
            .width('100%').layoutWeight(1)
            .javaScriptAccess(true).domStorageAccess(true).fileAccess(false)
            .onLoadIntercept((event) => {
              return event !== undefined && event.data.isMainFrame() &&
                Verification.intercept(event.data.getRequestUrl())
            })
            .onPageBegin((event) => {
              if (event) Verification.intercept(event.url)
            })
        }
        .width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_background'))
        .padding({ top: 40, bottom: 24 })
      }
    }
    .height('100%').width('100%')
    .onMouse((event: MouseEvent) => SessionInput.current?.mouse(event))
    .onAxisEvent((event: AxisEvent) => SessionInput.current?.wheel(event))
    .onKeyPreIme((event: KeyEvent) => SessionInput.current?.key(event) ?? false)
    .onFocusAxisEvent((event: FocusAxisEvent) => SessionInput.current?.motion(event))
  }

  onBackPress(): boolean {
    if (this.challenge.length > 0) {
      Verification.close(false)
      return true
    }
    this.context.eventHub.emit(EVENT_BACK_PRESS)
    return true
  }
}