import { router } from '@kit.ArkUI';
import { C, TextStyles } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { NavHeader, SectionHeader, ToggleRow } from '../components/Basics';
import { Languages, LangOption, T } from '../common/I18n';
import { Store } from '../services/Store';

/**
 * Advanced language picker.
 *
 * Languages are shown natively (日本語, 한국어, …) with the English name and
 * region underneath, so the list stays readable no matter which language is
 * active. A selection applies immediately through AppStorage; the whole UI
 * re-renders without restarting the ability.
 */
@Entry
@Component
struct LanguagePage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';
  @StorageLink('langExplicit') langExplicit: boolean = false;
  @State pageWidth: number = 360;
  @State query: string = '';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private visible(): LangOption[] {
    const needle = this.query.trim().toLowerCase();
    if (needle.length === 0) {
      return Languages.all;
    }
    const result: LangOption[] = [];
    for (let i = 0; i < Languages.all.length; i++) {
      const option = Languages.all[i];
      if (option.native.toLowerCase().indexOf(needle) >= 0 ||
        option.english.toLowerCase().indexOf(needle) >= 0 ||
        option.code.toLowerCase().indexOf(needle) >= 0 ||
        option.region.toLowerCase().indexOf(needle) >= 0) {
        result.push(option);
      }
    }
    return result;
  }

  private badge(code: string): string {
    if (code === 'zh-Hans') {
      return '简';
    }
    if (code === 'zh-Hant') {
      return '繁';
    }
    const dash = code.indexOf('-');
    const base = dash > 0 ? code.substring(0, dash) : code;
    return base.toUpperCase();
  }

  private select(code: string): void {
    AppStorage.setOrCreate('lang', code);
    AppStorage.setOrCreate('langExplicit', true);
    Store.setString('lang', code);
    Store.setBool('langExplicit', true);
    this.lang = code;
    this.langExplicit = true;
  }

  private followSystem(on: boolean): void {
    if (on) {
      const code = Languages.detectSystem();
      AppStorage.setOrCreate('lang', code);
      AppStorage.setOrCreate('langExplicit', false);
      Store.setString('lang', code);
      Store.setBool('langExplicit', false);
      this.lang = code;
      this.langExplicit = false;
    } else {
      this.select(this.lang);
    }
  }

  @Builder
  languageRow(option: LangOption, index: number, last: boolean) {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(38)
          .height(38)
          .borderRadius(12)
          .backgroundColor(this.lang === option.code ? C.brandSoft(this.isDark) : C.fill(this.isDark))
        Text(this.badge(option.code))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.lang === option.code ? C.brandText(this.isDark) : C.text2(this.isDark))
      }
      .width(38)
      .height(38)

      Column({ space: 2 }) {
        Text(option.native)
          .fontSize(TextStyles.body)
          .fontWeight(this.lang === option.code ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(C.text(this.isDark))
        Text(option.english + ' · ' + option.region)
          .fontSize(TextStyles.tiny)
          .fontColor(C.text3(this.isDark))
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.lang === option.code) {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(22)
            .height(22)
            .borderRadius(11)
            .backgroundColor(C.brand)
          AppIcon({ name: 'check', iconSize: 12, color: C.onBrand, strokeWidth: 2.4 })
        }
        .width(22)
        .height(22)
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .backgroundColor(Color.Transparent)
    .border({
      width: { bottom: last ? 0 : 0.5 },
      color: C.line(this.isDark)
    })
    .onClick(() => this.select(option.code))
  }

  build() {
    Column() {
      Row() {
        NavHeader({
          title: '语言与地区',
          isDark: this.isDark,
          onBack: () => router.back()
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: Layout.topInset(this.pageWidth) })

      Scroll() {
        Row() {
          Column({ space: 0 }) {
            Row() {
              SectionHeader({ title: '跟随系统语言', isDark: this.isDark })
            }
            .width('100%')
            .margin({ top: 8 })

            Column() {
              ToggleRow({
                icon: 'phone',
                title: '跟随系统语言',
                subtitle: this.tr('系统语言') + ' · ' + Languages.systemLabel(),
                accent: C.brand,
                isOn: !this.langExplicit,
                isDark: this.isDark,
                showDivider: false,
                onToggle: (value: boolean) => this.followSystem(value)
              })
            }
            .width('100%')
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .clip(true)

            Row() {
              SectionHeader({ title: '所有语言', isDark: this.isDark })
            }
            .width('100%')
            .margin({ top: 20 })

            Search({ value: this.query, placeholder: this.tr('搜索语言') })
              .width('100%')
              .height(38)
              .borderRadius(10)
              .backgroundColor(this.isDark ? '#14FFFFFF' : '#0A182431')
              .placeholderColor(C.text3(this.isDark))
              .placeholderFont({ size: TextStyles.body2 })
              .fontColor(C.text(this.isDark))
              .textFont({ size: TextStyles.body2 })
              .onChange((value: string) => {
                this.query = value;
              })

            Column() {
              if (this.visible().length === 0) {
                Text(this.tr('没有匹配的语言'))
                  .fontSize(TextStyles.caption)
                  .fontColor(C.text3(this.isDark))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding({ top: 22, bottom: 22 })
              }
              ForEach(this.visible(), (option: LangOption, index: number) => {
                this.languageRow(option, index, index === this.visible().length - 1)
              }, (option: LangOption) => option.code)
            }
            .width('100%')
            .margin({ top: 10 })
            .borderRadius(14)
            .backgroundColor(C.card(this.isDark))
            .border({ width: 0.5, color: C.line(this.isDark) })
            .clip(true)

            Row({ space: 6 }) {
              AppIcon({ name: 'info', iconSize: 12, color: C.text3(this.isDark), strokeWidth: 1.9 })
              Text(this.tr('界面语言会立即切换，无需重启应用。'))
                .fontSize(TextStyles.tiny)
                .fontColor(C.text3(this.isDark))
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ top: 14, bottom: 40, left: 4, right: 4 })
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
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      this.pageWidth = Number(newArea.width);
    })
  }
}
