import { router } from '@kit.ArkUI';
import { AppIcon } from '../common/Icons';
import { C } from '../common/Theme';
import { T } from '../common/I18n';

@Component
export struct MessageCenterEntry {
  @Prop isDark: boolean = false;
  @StorageLink('messageCenterHasNew') hasNew: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Stack() {
        AppIcon({ name: 'bell', iconSize: 21, color: C.text(this.isDark), strokeWidth: 1.9 })
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(C.fill(this.isDark))
      if (this.hasNew) {
        Circle({ width: 8, height: 8 })
          .fill(C.red)
          .margin({ top: 5, right: 4 })
      }
    }
    .accessibilityText(T.tl(this.hasNew ? '消息中心，有新消息' : '消息中心', this.lang))
    .onClick(() => router.pushUrl({ url: 'pages/MessageCenterPage' }))
  }
}
