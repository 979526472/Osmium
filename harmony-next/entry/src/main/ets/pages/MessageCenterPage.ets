import { common } from '@kit.AbilityKit';
import { promptAction, router } from '@kit.ArkUI';
import { C } from '../common/Theme';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { IconButton } from '../components/Basics';
import { MessageBlock, MessageCenter, MessageDocument, MessageItem, MessagePage, MessageRun } from '../services/MessageCenter';

@Entry
@Component
struct MessageCenterPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';
  @State private items: MessageItem[] = [];
  @State private document: MessageDocument | null = null;
  @State private loading: boolean = true;
  @State private failed: boolean = false;
  @StorageLink('messageCenterOwner') @Watch('accountChanged') private owner: string = '';
  @State private before: string = '';
  @State private readRevision: number = 0;
  private requestId: number = 0;
  private confirming: boolean = false;
  @State private pageWidth: number = 360;

  aboutToAppear(): void {
    MessageCenter.onRefresh = (page: MessagePage) => this.reconcile(page);
    this.reload();
  }

  aboutToDisappear(): void {
    this.requestId++;
    MessageCenter.onRefresh = null;
  }

  private reconcile(page: MessagePage): void {
    if (this.loading || this.confirming || MessageCenter.owner() !== this.owner) return;
    const before = page.nextCursor ?? page.nextBefore?.toString() ?? '';
    const missing = this.items.filter((row: MessageItem) =>
      !page.items.some((item: MessageItem) => item.id === row.id) &&
      (!before || page.items.some((item: MessageItem) =>
        (item.id < 0) === (row.id < 0) && Math.abs(item.id) < Math.abs(row.id))));
    for (const item of missing) {
      if (this.document?.id === item.id) this.document = null;
      MessageCenter.dismiss(item.id);
    }
    if (missing.length > 0 || this.items[0]?.id !== page.items[0]?.id || this.failed) {
      this.items = page.items;
      this.before = before;
      this.failed = false;
    }
  }

  private accountChanged(): void {
    this.items = [];
    this.document = null;
    this.before = '';
    this.reload();
  }

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private canMarkAllRead(): boolean {
    return this.items.length > 0 && MessageCenter.canMarkAll() &&
      (this.before.length > 0 || this.items.some((item: MessageItem) => MessageCenter.isUnread(item.id)));
  }

  private async reload(): Promise<void> {
    const request = ++this.requestId;
    this.loading = true;
    this.failed = false;
    try {
      const page = await MessageCenter.enter();
      if (request !== this.requestId) return;
      this.items = page.items;
      this.before = page.nextCursor ?? page.nextBefore?.toString() ?? '';
    } catch (e) {
      if (request === this.requestId) this.failed = true;
    } finally {
      if (request === this.requestId) this.loading = false;
    }
  }

  private async more(): Promise<void> {
    if (this.loading || !this.before) return;
    const request = ++this.requestId;
    this.loading = true;
    try {
      const page = await MessageCenter.more(this.before);
      if (request !== this.requestId) return;
      this.items = this.items.concat(page.items);
      this.before = page.nextCursor ?? page.nextBefore?.toString() ?? '';
    } catch (e) {
      if (request === this.requestId) promptAction.showToast({ message: this.tr('消息加载失败，请重试。') });
    } finally {
      if (request === this.requestId) this.loading = false;
    }
  }

  private async open(item: MessageItem): Promise<void> {
    if (this.loading || this.confirming) return;
    const request = ++this.requestId;
    this.loading = true;
    try {
      const document = await MessageCenter.open(item.id);
      if (request !== this.requestId) return;
      this.document = document;
      this.readRevision++;
    } catch (e) {
      if (request === this.requestId) promptAction.showToast({ message: this.tr('消息加载失败，请重试。') });
    } finally {
      if (request === this.requestId) this.loading = false;
    }
  }

  private confirmRemove(item: MessageItem): void {
    if (this.loading || this.confirming) return;
    const account = this.owner;
    if (!account) {
      promptAction.showToast({ message: this.tr('请先登录再删除消息。') });
      return;
    }
    this.confirming = true;
    AlertDialog.show({
      title: this.tr('永久删除这条消息？'),
      message: this.tr('这条消息将从你的云端消息中心和所有已登录设备中移除，无法恢复。'),
      autoCancel: true,
      cancel: () => { this.confirming = false; },
      primaryButton: {
        value: this.tr('取消'),
        action: () => { this.confirming = false; }
      },
      secondaryButton: {
        value: this.tr('删除消息'),
        fontColor: C.red,
        action: () => {
          this.confirming = false;
          if (this.owner === account) this.remove(account, item.id);
        }
      }
    });
  }

  private async remove(account: string, id: number): Promise<void> {
    if (this.loading || !this.items.some((item: MessageItem) => item.id === id)) return;
    const request = ++this.requestId;
    this.loading = true;
    try {
      await MessageCenter.remove(account, id);
      if (request !== this.requestId) return;
      this.items = this.items.filter((item: MessageItem) => item.id !== id);
      if (!this.items.length && this.before) await this.reload();
    } catch (e) {
      if (request === this.requestId) promptAction.showToast({ message: this.tr('未能删除消息，请刷新后重试。') });
    } finally {
      if (request === this.requestId) this.loading = false;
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
      Column({ space: 5 }) {
        Text(item.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(C.text(this.isDark))
        Text(item.preview).fontSize(13).fontColor(C.text2(this.isDark))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(new Date(item.publishedAt).toLocaleString()).fontSize(11).fontColor(C.text3(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (MessageCenter.isUnread(item.id)) {
        Circle({ width: 7, height: 7 }).fill(C.red)
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(C.card(this.isDark))
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false }).onAction(() => this.confirmRemove(item)),
        TapGesture().onAction(() => this.open(item))
      )
    )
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
            .onClick(() => { MessageCenter.markAllRead(); this.readRevision++; })
          IconButton({
            icon: 'refresh', buttonSize: 40, bg: C.fill(this.isDark), fg: C.text(this.isDark),
            onTap: () => { if (!this.loading) this.reload(); }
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
          }, (item: MessageItem) => item.id.toString() + ':' + this.readRevision.toString())
          if (this.before.length > 0) {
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
