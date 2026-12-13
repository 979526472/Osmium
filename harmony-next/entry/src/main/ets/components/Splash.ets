import { C, TextStyles } from '../common/Theme';

/**
 * Brand launch screen.
 *
 * A single, calm composition: the Harmony NEXT infinity mark, the platform
 * motto and the project signature. It fades itself out so the app behind it
 * can finish loading without an extra navigation hop.
 */
@Component
export struct LaunchSplash {
  @Prop isDark: boolean = false;
  onDone: () => void = () => {
  };

  @State private logoScale: number = 0.92;
  @State private logoOpacity: number = 0;
  @State private textOpacity: number = 0;
  @State private sheetOpacity: number = 1;

  aboutToAppear(): void {
    animateTo({ duration: 620, curve: Curve.EaseOut }, () => {
      this.logoScale = 1;
      this.logoOpacity = 1;
    });
    setTimeout(() => {
      animateTo({ duration: 520, curve: Curve.EaseOut }, () => {
        this.textOpacity = 1;
      });
    }, 220);
    setTimeout(() => {
      animateTo({ duration: 320, curve: Curve.EaseIn }, () => {
        this.sheetOpacity = 0;
      });
      setTimeout(() => this.onDone(), 330);
    }, 1650);
  }
  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 180,
          colors: this.isDark
            ? [[C.bg(true), 0], [C.card(true), 55], [C.bg(true), 100]]
            : [[C.bg(false), 0], [C.card(false), 58], [C.brandSoft(false), 100]]
        })

      Column() {
        Column() {
          Image($r('app.media.osmium_logo'))
            .width(104)
            .height(104)
            .objectFit(ImageFit.Contain)
            .borderRadius(26)
            .shadow({
              radius: 30,
              color: this.isDark ? '#66000000' : '#2615645E',
              offsetX: 0,
              offsetY: 14
            })
            .scale({ x: this.logoScale, y: this.logoScale })
            .opacity(this.logoOpacity)
        }
        .margin({ bottom: 24 })

        Column({ space: 0 }) {
          Text('Osmium')
            .fontSize(32)
            .fontWeight(FontWeight.Bold)
            .fontColor(C.text(this.isDark))
            .letterSpacing(0.4)

          Text('For Harmony NEXT')
            .fontSize(TextStyles.caption)
            .fontWeight(FontWeight.Medium)
            .fontColor(C.brandText(this.isDark))
            .letterSpacing(1.6)
            .margin({ top: 6 })

          Row()
            .width(22)
            .height(2)
            .borderRadius(1)
            .backgroundColor(C.brand)
            .margin({ top: 26 })

          Text('一生万物，万物归一')
            .fontSize(20)
            .fontWeight(FontWeight.Medium)
            .fontColor(C.text(this.isDark))
            .letterSpacing(1.2)
            .margin({ top: 22 })

          Text('One As All, All As One')
            .fontSize(TextStyles.caption)
            .fontColor(C.text3(this.isDark))
            .letterSpacing(1.1)
            .margin({ top: 8 })
        }
        .opacity(this.textOpacity)

        Blank()

        Column({ space: 5 }) {
          Text('A project of Osmium Dev Team & Xiaobocm')
            .fontSize(10.5)
            .fontColor(C.text3(this.isDark))
            .letterSpacing(0.3)
          Text('All rights reserved.')
            .fontSize(10.5)
            .fontColor(C.text4(this.isDark))
        }
        .margin({ bottom: 34 })
        .opacity(this.textOpacity)
      }
      .width('100%')
      .height('100%')
      .padding({ top: 132, bottom: 20 })
    }
    .width('100%')
    .height('100%')
    .opacity(this.sheetOpacity)
  }
}
