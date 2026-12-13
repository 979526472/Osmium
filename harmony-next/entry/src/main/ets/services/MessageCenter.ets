import { common } from '@kit.AbilityKit';
import { url } from '@kit.ArkTS';
import { notificationManager } from '@kit.NotificationKit';
import { OsmiumApi } from './OsmiumApi';
import { Store } from './Store';

export interface MessageItem {
  id: number;
  title: string;
  preview: string;
  publishedAt: number;
}

export interface MessageRun {
  text: string;
  bold?: boolean;
  italic?: boolean;
  code?: boolean;
  image?: string;
  link?: string;
}

export interface MessageBlock {
  kind: string;
  level?: number;
  indent?: number;
  marker?: string;
  runs: MessageRun[];
}

export interface MessageDocument extends MessageItem {
  blocks: MessageBlock[];
}

export interface MessagePage {
  items: MessageItem[];
  latestId: number;
  nextBefore: number | null;
}

export class MessageCenter {
  private static timer: number = -1;
  private static latest: number = 0;
  private static current: Promise<MessagePage> | null = null;
  private static acknowledge: boolean = false;
  private static context: common.UIAbilityContext | null = null;

  static start(context: common.UIAbilityContext): void {
    MessageCenter.context = context;
    if (MessageCenter.timer >= 0) return;
    MessageCenter.poll();
    MessageCenter.timer = setInterval(() => MessageCenter.poll(), 30000);
  }

  static stop(): void {
    if (MessageCenter.timer >= 0) clearInterval(MessageCenter.timer);
    MessageCenter.timer = -1;
    MessageCenter.context = null;
  }

  private static poll(): void {
    MessageCenter.refresh().catch(() => {});
  }

  static enter(): Promise<MessagePage> {
    MessageCenter.acknowledge = true;
    MessageCenter.seeLatest();
    return MessageCenter.refresh();
  }

  static refresh(): Promise<MessagePage> {
    const active = MessageCenter.current;
    if (active !== null) return active;
    const next = MessageCenter.load().finally(() => {
      MessageCenter.current = null;
    });
    MessageCenter.current = next;
    return next;
  }

  private static async load(): Promise<MessagePage> {
    const page = await MessageCenter.more(0);
    MessageCenter.latest = page.latestId;
    if (MessageCenter.acknowledge) {
      MessageCenter.seeLatest();
      MessageCenter.acknowledge = false;
    } else {
      AppStorage.setOrCreate('messageCenterHasNew', MessageCenter.latest > Store.getNumber('message_center_seen', 0));
    }
    if (page.items.length > 0 && page.latestId > Store.getNumber('message_center_notified', 0)) {
      const context = MessageCenter.context;
      if (context !== null) {
        Store.setNumber('message_center_notified', page.latestId);
        MessageCenter.notify(context, page.items[0]);
      }
    }
    return page;
  }

  private static seeLatest(): void {
    const previous = Store.getNumber('message_center_seen', 0);
    if (MessageCenter.latest > previous) Store.setNumber('message_center_seen', MessageCenter.latest);
    AppStorage.setOrCreate('messageCenterHasNew', false);
  }

  static async more(before: number): Promise<MessagePage> {
    const page = await OsmiumApi.messageCenterData(0, before) as MessagePage;
    if (!Array.isArray(page.items) || !Number.isSafeInteger(page.latestId)) throw new Error('Invalid message page');
    return page;
  }

  private static readIds(): number[] {
    try {
      const ids = JSON.parse(Store.getString('message_center_read', '[]')) as number[];
      return Array.isArray(ids) ? ids : [];
    } catch (e) {
      return [];
    }
  }

  static readThrough(): number {
    return Store.getNumber('message_center_read_through', 0);
  }

  static isUnread(id: number): boolean {
    return id > MessageCenter.readThrough() && !MessageCenter.readIds().includes(id);
  }

  static markAllRead(): number {
    const latest = MessageCenter.latest;
    const previous = MessageCenter.readThrough();
    if (latest <= previous) return previous;
    Store.setNumber('message_center_read_through', latest);
    const remaining = MessageCenter.readIds().filter((id: number) => id > latest);
    Store.setString('message_center_read', JSON.stringify(remaining));
    MessageCenter.seeLatest();
    return latest;
  }

  static async open(id: number): Promise<MessageDocument> {
    const doc = await OsmiumApi.messageCenterData(id) as MessageDocument;
    if (doc.id !== id || !Array.isArray(doc.blocks)) throw new Error('Invalid message document');
    if (id > MessageCenter.readThrough()) {
      const ids = MessageCenter.readIds();
      if (!ids.includes(id)) Store.setString('message_center_read', JSON.stringify([...ids, id]));
    }
    return doc;
  }

  static https(value?: string): string {
    if (typeof value !== 'string' || value.length > 2048) return '';
    try {
      const parsed = url.URL.parseURL(value);
      return parsed.protocol === 'https:' && parsed.hostname.length > 0 && !parsed.username && !parsed.password
        ? parsed.toString() : '';
    } catch (e) {
      return '';
    }
  }

  private static async notify(context: common.UIAbilityContext, item: MessageItem): Promise<void> {
    try {
      if (!await notificationManager.isNotificationEnabled()) {
        if (Store.getBool('message_center_notification_requested', false)) return;
        Store.setBool('message_center_notification_requested', true);
        await notificationManager.requestEnableNotification(context);
      }
      await notificationManager.publish({
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: item.title, text: item.preview }
        },
        id: item.id % 2147483647
      });
    } catch (e) {
    }
  }
}
