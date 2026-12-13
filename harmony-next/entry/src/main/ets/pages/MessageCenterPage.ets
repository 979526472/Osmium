import { common } from '@kit.AbilityKit';
import { promptAction, router } from '@kit.ArkUI';
import { C } from '../common/Theme';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { IconButton } from '../components/Basics';
import { MessageBlock, MessageCenter, MessageDocument, MessageItem, MessageRun } from '../services/MessageCenter';

@Entry
@Component
struct MessageCenterPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';
  @State private items: MessageItem[] = [];
  @State private document: MessageDocument | null = null;
  @State private loading: boolean = true;
  @State private failed: boolean = false;
  @State private before: number = 0;
  @State private readThrough: number = 0;
  @State private pageWidth: number = 360;

  aboutToAppear(): void {
    this.readThrough = MessageCenter.readThrough();
    this.reload();
  }

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private canMarkAllRead(): boolean {
    return this.items.length > 0 && this.items[0].id > this.readThrough &&
      (this.before > 0 || this.items.some((item: MessageItem) => MessageCenter.isUnread(item.id)));
  }

  private async reload(): Promise<void> {
    this.loading = true;
    this.failed = false;
    try {
      const page = await MessageCenter.enter();
      this.items = page.items;
      this.before = page.nextBefore ?? 0;
    } catch (e) {
      this.failed = true;
    } finally {
      this.loading = false;
    }
  }

  private async more(): Promise<void> {
    if (this.loading || this.before === 0) return;
    this.loading = true;
    try {
      const page = await MessageCenter.more(this.before);
      this.items = this.items.concat(page.items);
      this.before = page.nextBefore ?? 0;
    } catch (e) {
      promptAction.showToast({ message: this.tr('消息加载失败，请重试。') });
    } finally {
      this.loading = false;
    }
  }

  private async open(item: MessageItem): Promise<void> {
    if (this.loading) return;
    this.loading = true;
    try {
      this.document = await MessageCenter.open(item.id);
      this.items = this.items.slice();
    } catch (e) {
      promptAction.showToast({ message: this.tr('消息加载失败，请重试。') });
    } finally {
      this.loading = false;
    }
  }

  onBackPress(): boolean {
    if (this.document === null) return false;
    this.document = null;
    return true;
  }

  private openLink(value?: string): void {
    const link = MessageCenter.https(value);
    if (!link) return;
    const context = getContext(this) as common.UIAbilityContext;
    context.openLink(link).catch(() => promptAction.showToast({ message: this.tr('无法打开链接') }));
  }

  @Builder
  private messageRow(item: MessageItem) {
    Row({ space: 10 }) {
      Circle({ width: 7, height: 7 })
        .fill(item.id > this.readThrough && MessageCenter.isUnread(item.id) ? C.red : Color.Transparent)
      Column({ space: 5 }) {
        Text(item.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.text(this.isDark))
        Text(item.preview).fontSize(13).fontColor(C.text2(this.isDark))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(new Date(item.publishedAt).toLocaleString()).fontSize(11).fontColor(C.text3(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(C.card(this.isDark))
    .onClick(() => this.open(item))
  }

  @Builder
  private renderBlock(block: MessageBlock) {
    if (block.kind === 'rule') {
      Divider().color(C.line(this.isDark)).margin({ bottom: 9 })
    } else {
      Column() {
        Text() {
          if (block.marker !== undefined) {
            Span(block.marker + '  ')
          }
          ForEach(block.runs, (run: MessageRun) => {
            if (!MessageCenter.https(run.image)) {
              Span(run.text)
                .fontWeight(run.bold ? FontWeight.Bold : FontWeight.Normal)
                .fontStyle(run.italic ? FontStyle.Italic : FontStyle.Normal)
                .fontFamily(run.code || block.kind === 'code' ? 'monospace' : 'sans-serif')
                .fontColor(MessageCenter.https(run.link) ? C.brandText(this.isDark) : C.text(this.isDark))
                .decoration({ type: MessageCenter.https(run.link) ? TextDecorationType.Underline : TextDecorationType.None })
                .onClick(() => this.openLink(run.link))
            }
          })
        }
        .width('100%')
        .fontSize(block.kind === 'heading' ? 22 : 15)
        .lineHeight(block.kind === 'heading' ? 30 : 22)
        .margin({ bottom: 7 })
        ForEach(block.runs, (run: MessageRun) => {
          if (MessageCenter.https(run.image)) {
            Image(MessageCenter.https(run.image))
              .accessibilityText(run.text)
              .width('100%')
              .constraintSize({ maxHeight: 540 })
              .objectFit(ImageFit.Contain)
              .margin({ bottom: 9 })
          }
        })
      }
      .width('100%')
      .padding({ left: Math.min(block.indent ?? 0, 8) * 14 + (block.kind === 'quote' ? 10 : 0) })
    }
  }

  build() {
    Column() {
      Row({ space: 12 }) {
        IconButton({
          icon: 'arrowLeft', buttonSize: 40, bg: C.fill(this.isDark), fg: C.text(this.isDark),
          onTap: () => { if (!this.onBackPress()) router.back(); }
        })
        Text(this.tr('消息中心')).fontSize(20).fontWeight(FontWeight.Bold).fontColor(C.text(this.isDark))
          .layoutWeight(1)
        if (this.document === null) {
          Button(this.tr('一键已读'))
            .fontSize(13)
            .fontColor(C.text(this.isDark))
            .backgroundColor(C.fill(this.isDark))
            .padding({ left: 10, right: 10 })
            .height(36)
            .enabled(!this.loading && this.canMarkAllRead())
            .onClick(() => { this.readThrough = MessageCenter.markAllRead(); })
          IconButton({
            icon: 'refresh', buttonSize: 40, bg: C.fill(this.isDark), fg: C.text(this.isDark),
            onTap: () => this.reload()
          })
        }
      }
      .width('100%')
      .padding({ top: Layout.topInset(this.pageWidth), left: C.pagePadding, right: C.pagePadding, bottom: 12 })
      List({ space: 8 }) {
        if (this.document !== null) {
          ListItem() {
            Column({ space: 5 }) {
              Text(this.document?.title ?? '').fontSize(25).fontWeight(FontWeight.Bold).fontColor(C.text(this.isDark))
              Text(new Date(this.document?.publishedAt ?? 0).toLocaleString()).fontSize(12).fontColor(C.text3(this.isDark))
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ bottom: 10 })
          }
          ForEach(this.document?.blocks ?? [], (block: MessageBlock) => {
            ListItem() { this.renderBlock(block) }
          })
        } else {
          if (this.loading && this.items.length === 0) {
            ListItem() { LoadingProgress().width(28).height(28) }
          } else if (this.items.length === 0) {
            ListItem() {
              Text(this.tr(this.failed ? '消息加载失败，请重试。' : '暂无消息'))
                .fontColor(C.text2(this.isDark))
            }
          }
          ForEach(this.items, (item: MessageItem) => {
            ListItem() { this.messageRow(item) }
          })
          if (this.before > 0) {
            ListItem() {
              Button(this.tr('加载更多')).enabled(!this.loading).onClick(() => this.more())
            }
          }
        }
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: C.pagePadding, right: C.pagePadding, bottom: 20 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C.bg(this.isDark))
    .onAreaChange((_, area: Area) => { this.pageWidth = Number(area.width); })
  }
}
