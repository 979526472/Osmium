import { C } from '../common/Theme';

/**
 * iOS-style numeric keypad shared by the launch lock and the app-lock settings
 * page. Round translucent keys with the classic letter groups keep the flow
 * close to the familiar iOS passcode screen, while the size follows the
 * available width so the pad stays comfortable on phones, foldables and
 * tablets alike.
 */
@Component
export struct PinPad {
  @Prop isDark: boolean = false;
  @Prop inputEnabled: boolean = true;
  onDigit: (digit: string) => void = () => {
  };
  onDelete: () => void = () => {
  };

  @State private padWidth: number = 0;

  private keySize(): number {
    if (this.padWidth <= 0) {
      return 76;
    }
    const size = Math.floor((this.padWidth - 40) / 3);
    return Math.max(58, Math.min(80, size));
  }

  private keyFill(): string {
    return this.isDark ? '#22FFFFFF' : '#FFFFFF';
  }

  private letterGroup(digit: string): string {
    switch (digit) {
      case '2':
        return 'ABC';
      case '3':
        return 'DEF';
      case '4':
        return 'GHI';
      case '5':
        return 'JKL';
      case '6':
        return 'MNO';
      case '7':
        return 'PQRS';
      case '8':
        return 'TUV';
      case '9':
        return 'WXYZ';
      default:
        return '';
    }
  }

  @Builder
  digitKey(digit: string) {
    Column({ space: 0 }) {
      Text(digit)
        .fontSize(27)
        .fontWeight(FontWeight.Regular)
        .fontColor(C.text(this.isDark))
      if (this.letterGroup(digit).length > 0) {
        Text(this.letterGroup(digit))
          .fontSize(9)
          .fontWeight(FontWeight.Medium)
          .letterSpacing(1.6)
          .fontColor(C.text3(this.isDark))
          .margin({ top: 1 })
      }
    }
    .width(this.keySize())
    .height(this.keySize())
    .borderRadius(this.keySize() / 2)
    .backgroundColor(this.keyFill())
    .justifyContent(FlexAlign.Center)
    .opacity(this.inputEnabled ? 1 : 0.45)
    .onClick(() => {
      if (this.inputEnabled) {
        this.onDigit(digit);
      }
    })
  }

  @Builder
  deleteKey() {
    Stack() {
      Text('⌫')
        .fontSize(22)
        .fontWeight(FontWeight.Regular)
        .fontColor(C.text2(this.isDark))
    }
    .width(this.keySize())
    .height(this.keySize())
    .opacity(this.inputEnabled ? 0.9 : 0.3)
    .onClick(() => {
      if (this.inputEnabled) {
        this.onDelete();
      }
    })
  }

  build() {
    Column({ space: 15 }) {
      Row({ space: 18 }) {
        this.digitKey('1')
        this.digitKey('2')
        this.digitKey('3')
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row({ space: 18 }) {
        this.digitKey('4')
        this.digitKey('5')
        this.digitKey('6')
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row({ space: 18 }) {
        this.digitKey('7')
        this.digitKey('8')
        this.digitKey('9')
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row({ space: 18 }) {
        Row()
          .width(this.keySize())
          .height(this.keySize())
        this.digitKey('0')
        this.deleteKey()
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.padWidth = Number(newArea.width);
    })
  }
}
